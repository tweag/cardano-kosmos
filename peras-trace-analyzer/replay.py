"""Check the decisions of the nodes about votes and certificates again (S3 and S5).

A node traces each decision with the inputs of the rules. This module checks

- the decision: that the rules, evaluated again on these inputs, give the same;
- the inputs: that they agree with what the nodes traced before, i.e. the blocks
  they forged, the chains they selected and the certificates they added;
- blocks: that a certificate in a block is new on its chain and has not expired;
- votes after a restart: that the rules also allow them with the certificates that
  the node had seen before it. The node itself forgets these.

An event is traced a little after what it reports, so inputs only have to agree with
some state within TOLERANCE_S of the decision.

Not every adopted block is traced: the node limits AddedToCurrentChain to 1.25 per
second, so a node that has just caught up skips some. Switches to a fork are not
limited. If the next traced tip extends the last one, the blocks between them may
thus have been adopted at any time since they were forged.
"""
from __future__ import annotations

import bisect
import collections
import dataclasses
from typing import Dict, Iterable, List, Optional, Set, Tuple

import peras_tracer as pt
import rules

TOLERANCE_S = 1.0
GENESIS = "genesis"


def slot_of(block: str) -> int:
    return 0 if block == GENESIS else int(block.rsplit("@", 1)[1])


@dataclasses.dataclass
class Block:
    name: str  # "hash@slot"
    prev: str  # hash
    forged_at: float
    # The decision to include a certificate, if the block has one
    included: Optional[pt.CertInclusionDecision] = None

    @property
    def cert_round(self) -> Optional[int]:
        return self.included and self.included.view["latestCertSeen"]["round"]


class Blocks:
    """All blocks that some node traced to have forged."""

    def __init__(self) -> None:
        self.by_hash: Dict[str, Block] = {}

    def chain(self, tip: str) -> Optional[List[Block]]:
        """The chain up to a block, newest first, or None if a block is unknown."""
        out, h = [], tip.split("@")[0]
        while h in self.by_hash:
            out.append(self.by_hash[h])
            h = out[-1].prev
        # The parent of the first block is no hash.
        return None if len(h) == 64 and set(h) != {"0"} else out


def latest_cert(chain: List[Block]) -> Optional[int]:
    return max((b.cert_round for b in chain if b.cert_round is not None), default=None)


class History:
    """Values of a node over time."""

    def __init__(self) -> None:
        self.times: List[float] = []
        self.values: list = []

    def set(self, t: float, value) -> None:
        self.times.append(t)
        self.values.append(value)

    def around(self, t: float) -> list:
        """The values at some time within the tolerance."""
        first = max(0, bisect.bisect_right(self.times, t - TOLERANCE_S) - 1)
        return self.values[first:bisect.bisect_right(self.times, t + TOLERANCE_S)]

    def last(self, t: float):
        """The value at a time, if any."""
        i = bisect.bisect_right(self.times, t)
        return self.values[i - 1] if i else None

    def next(self, t: float):
        """The first value after those of `around`, if any."""
        i = bisect.bisect_right(self.times, t + TOLERANCE_S)
        return self.values[i] if i < len(self.values) else None


@dataclasses.dataclass
class Problem:
    node: int
    round: int
    what: str

    def __str__(self) -> str:
        return f"node{self.node} r{self.round}: {self.what}"


def params_of(view: dict) -> rules.Params:
    p = view["params"]
    return rules.Params(
        ignorance_rounds=p["ignoranceRounds"], cooldown_rounds=p["cooldownRounds"],
        cert_max_rounds=p["certMaxRounds"], block_min_slots=p["blockMinSlots"],
        block_max_slots=view.get("blockMaxSlots", 0), cert_arrival_threshold=p["certArrivalThreshold"],
        bootstrap_round=p["bootstrapRound"])


class Replay:
    def __init__(self, events: Iterable[pt.NodeEvent]) -> None:
        self.decisions: List[Problem] = []
        self.inputs: List[Problem] = []
        self.certs_in_blocks: List[str] = []
        self.after_restart: List[Problem] = []
        self.checked = collections.Counter()
        self.without_view = 0
        self.params: Set[str] = set()

        events = list(events)
        self.blocks = Blocks()
        self._collect_blocks(events)
        self.tips: Dict[int, History] = collections.defaultdict(History)
        # The rounds of the certificates that a node has added since it started
        self.certs: Dict[int, History] = collections.defaultdict(History)
        # The latest certificate that it had added before that
        self.before_restart: Dict[int, History] = collections.defaultdict(History)
        self._collect_states(events)
        voted = {(ne.node, ne.event.round): ne.event.boosted_block
                 for ne in events if isinstance(ne.event, pt.ForgedVote)}
        for ne in events:
            ev = ne.event
            if isinstance(ev, (pt.VoteRulesDecision, pt.CertInclusionDecision)):
                if ev.view is None:
                    self.without_view += 1
                    continue
                # Nodes only work together if they agree on these.
                self.params.add(repr(sorted(ev.view["params"].items())))
                if isinstance(ev, pt.VoteRulesDecision):
                    self._voting(ne, ev, voted.get((ne.node, ev.round)))
                else:
                    self._inclusion(ne, ev)
        self._check_blocks()

    def _collect_blocks(self, events: List[pt.NodeEvent]) -> None:
        included: Dict[Tuple[int, int], pt.CertInclusionDecision] = {}
        for ne in events:
            ev = ne.event
            if isinstance(ev, pt.CertInclusionDecision) and ev.included and ev.view:
                included[ne.node, ev.slot] = ev
            elif isinstance(ev, pt.ForgedBlock):
                self.blocks.by_hash[ev.block] = Block(
                    f"{ev.block}@{ev.slot}", ev.prev, ne.t, included.get((ne.node, ev.slot)))

    def _collect_states(self, events: List[pt.NodeEvent]) -> None:
        certs: Dict[int, Set[int]] = collections.defaultdict(set)
        latest: Dict[int, pt.CertDbAddCert] = {}
        for ne in events:
            ev = ne.event
            if isinstance(ev, pt.NodeStarted):
                certs[ne.node] = set()
                self.certs[ne.node].set(ne.t, frozenset())
                if ne.node in latest:
                    self.before_restart[ne.node].set(ne.t, latest[ne.node])
            elif isinstance(ev, pt.CertDbAddCert):
                certs[ne.node].add(ev.round)
                self.certs[ne.node].set(ne.t, frozenset(certs[ne.node]))
                if ne.node not in latest or ev.round > latest[ne.node].round:
                    latest[ne.node] = ev
            elif isinstance(ev, pt.ChainTip):
                self.tips[ne.node].set(ne.t, ev.tip)

    def _chains(self, ne: pt.NodeEvent) -> List[List[Block]]:
        """The chains that the node may have had selected at the time of an event."""
        tips = self.tips[ne.node]
        traced = [self.blocks.chain(tip) for tip in tips.around(ne.t)]
        chains = [c for c in traced if c is not None]
        # Adopted without a trace, see the top of this module
        following = tips.next(ne.t)
        after = self.blocks.chain(following) if following else None
        for old, new in zip(traced, traced[1:] + [after]):
            if old and new and old[0] in new:
                chains += [new[i:] for i in range(1, new.index(old[0]))
                           if new[i].forged_at <= ne.t + TOLERANCE_S]
        return chains

    def _input(self, ne: pt.NodeEvent, name: str, got, possible: list) -> None:
        """Compare an input with those that the other traces allow, if they are known."""
        if not possible:
            self.checked["inputs that could not be checked"] += 1
            return
        self.checked["inputs"] += 1
        if got not in possible:
            self.inputs.append(Problem(ne.node, ne.event.round, f"{name} is {got}, expected {' or '.join(map(str, possible[:3]))}"))

    def _voting(self, ne: pt.NodeEvent, ev: pt.VoteRulesDecision, voted: Optional[str]) -> None:
        view, p = ev.view, params_of(ev.view)
        start, cand, seen = view["roundStartSlot"], view["candidate"], view["latestCertSeen"]
        result = rules.voting(
            p, ev.round, start, slot_of(cand),
            seen and rules.SeenCert(seen["round"], seen["arrivalSlot"], seen["roundStartSlot"]),
            bool(seen) and seen["extendedByCandidate"], view["latestCertOnChainRound"])
        self.checked["voting decisions"] += 1
        if result["vote"] != ev.is_vote:
            failing = ", ".join(k for k, ok in result.items() if not ok) or "none"
            self.decisions.append(Problem(ne.node, ev.round, f"decided {ev.decision[:60]}, but these rules fail: {failing}"))
        if voted is not None and voted != cand:
            self.decisions.append(Problem(ne.node, ev.round, f"voted for {voted}, but decided on {cand}"))

        if ev.is_vote:
            self._vote_after_restart(ne, view, p)

        chains = self._chains(ne)
        prefixes = [[b for b in c if slot_of(b.name) + p.block_min_slots < start] for c in chains]
        if start >= p.block_min_slots:  # otherwise there is no candidate
            self._input(ne, "the candidate", cand, [c[0].name if c else GENESIS for c in prefixes])
        self._seen_and_on_chain(ne, view, chains)
        if seen:
            self._input(ne, "whether the candidate extends the certified block", seen["extendedByCandidate"],
                        [seen["block"] in [GENESIS] + [b.name for b in c] for c in prefixes])

    def _vote_after_restart(self, ne: pt.NodeEvent, view: dict, p: rules.Params) -> None:
        """A restart must not allow a vote that the rules forbade before it."""
        old = self.before_restart[ne.node].last(ne.t)
        if old is None:
            return
        self.checked["votes after a restart"] += 1
        rnd, seen = ne.event.round, view["latestCertSeen"]
        if seen and seen["round"] >= old.round:
            return  # the node knows it, or a later one, again
        # VR-1, given the benefit of the doubt: when the certificate arrived is not
        # checked, nor what the candidate extends if some block is unknown.
        chain = self.blocks.chain(view["candidate"])
        extends = (chain is None or old.boosted_block is None
                   or old.boosted_block in [GENESIS] + [b.name for b in chain])
        if (rnd == old.round + 1 and extends) or rnd >= old.round + p.ignorance_rounds:
            return
        self.after_restart.append(Problem(ne.node, rnd,
            f"voted, knowing {'the certificate of round %d' % seen['round'] if seen else 'no certificate'}, but had "
            f"seen that of round {old.round} before it restarted, and R = {p.ignorance_rounds}"))

    def _inclusion(self, ne: pt.NodeEvent, ev: pt.CertInclusionDecision) -> None:
        view, p = ev.view, params_of(ev.view)
        cert, on_chain = view["latestCertSeen"]["round"], view["latestCertOnChainRound"]
        self.checked["inclusion decisions"] += 1
        if rules.include_cert(p, ev.round, cert, on_chain, view["certFromTwoRoundsAgo"]) != ev.included:
            self.decisions.append(Problem(ne.node, ev.round, f"decided {ev.decision[:90]} on {view}"))
        chains = self._chains(ne)
        # The node may have selected its own new block within the tolerance.
        chains += [c[1:] for c in chains if c and slot_of(c[0].name) == ev.slot]
        self._seen_and_on_chain(ne, view, chains)
        self._input(ne, "whether there is a certificate from two rounds ago", view["certFromTwoRoundsAgo"],
                    [ev.round - 2 in certs for certs in self.certs[ne.node].around(ne.t)])

    def _seen_and_on_chain(self, ne: pt.NodeEvent, view: dict, chains: List[List[Block]]) -> None:
        seen = view["latestCertSeen"]
        self._input(ne, "the round of the latest certificate seen", seen and seen["round"],
                    [max(certs, default=None) for certs in self.certs[ne.node].around(ne.t)])
        self._input(ne, "the round of the latest certificate on chain", view["latestCertOnChainRound"],
                    [latest_cert(c) for c in chains])

    def _check_blocks(self) -> None:
        """S5: a certificate in a block is new on its chain and has not expired."""
        for block in self.blocks.by_hash.values():
            if block.included is None:
                continue
            self.checked["blocks with a certificate"] += 1
            rnd, cert, a = block.included.round, block.cert_round, params_of(block.included.view).cert_max_rounds
            before = latest_cert(self.blocks.chain(block.prev) or [])
            name = f"block {block.name[:8]} has the certificate of round {cert}"
            if not rnd - a <= cert <= rnd:
                self.certs_in_blocks.append(f"{name}, but is in round {rnd} and A = {a}")
            if before is not None and cert <= before:
                self.certs_in_blocks.append(f"{name}, but its chain already has one of round {before}")
