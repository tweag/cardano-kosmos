"""Safety properties of Peras, checked over the traces of all nodes together.

The names S1 and S2 are those of docs/peras-verification-plan.md. A violation is a
bug, or an adversary with more stake than the protocol tolerates, whatever
happened to the network: there is no scenario in which these may fail.
"""
from __future__ import annotations

import collections
from typing import Dict, Iterable, List, Set, Tuple

import peras_tracer as pt

# key -> block -> nodes that saw it
Seen = Dict[object, Dict[str, Set[int]]]


class Safety:
    """Collects what the nodes trace about votes and certificates."""

    def __init__(self) -> None:
        self.certs: Seen = collections.defaultdict(lambda: collections.defaultdict(set))
        self.votes: Seen = collections.defaultdict(lambda: collections.defaultdict(set))
        self.unreadable = 0

    def add(self, ne: pt.NodeEvent) -> None:
        ev = ne.event
        if isinstance(ev, pt.CertDbAddCert):
            self._see(self.certs, ev.round, ev.boosted_block, ne.node)
        elif isinstance(ev, (pt.VoteDbAddVote, pt.ForgedVote)):
            # The VoteDB ignores a second vote of a seat, but it is still traced.
            self._see(self.votes, (ev.round, ev.seat), ev.boosted_block, ne.node)

    def add_all(self, events: Iterable[pt.NodeEvent]) -> "Safety":
        for ne in events:
            self.add(ne)
        return self

    def _see(self, seen: Seen, key, block, node) -> None:
        if block is None:
            # Not skipped in silence: a change of the trace format must not turn
            # these checks off.
            self.unreadable += 1
        else:
            seen[key][block].add(node)

    def conflicting_certs(self) -> List[Tuple[int, Dict[str, Set[int]]]]:
        """S1: at most one block is certified per round."""
        return _conflicts(self.certs)

    def conflicting_votes(self) -> List[Tuple[Tuple[int, int], Dict[str, Set[int]]]]:
        """S2: a seat votes for at most one block per round."""
        return _conflicts(self.votes)


def _conflicts(seen: Seen) -> list:
    return [(k, dict(blocks)) for k, blocks in sorted(seen.items()) if len(blocks) > 1]


def describe(blocks: Dict[str, Set[int]]) -> str:
    return " vs ".join(f"{b[:8]}{b[b.find('@'):] if '@' in b else ''} on nodes {sorted(ns)}"
                       for b, ns in sorted(blocks.items()))
