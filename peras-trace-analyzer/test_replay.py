#!/usr/bin/env python3
"""Tests of the replay of decisions, on a small made-up run of one node."""
import unittest

import peras_tracer as pt
from replay import Replay

U, SLOT = 10, 1.0  # slots per round, seconds per slot
PARAMS = {"ignoranceRounds": 2, "cooldownRounds": 3, "certMaxRounds": 3, "blockMinSlots": 3,
          "certArrivalThreshold": 5, "certBoost": 15, "quorum": "77/100", "bootstrapRound": 1}


def h(n):
    return f"{n:064x}"


def name(slot):
    return f"{h(slot)}@{slot}"


def forged(slot, prev):
    return pt.NodeEvent(1, slot * SLOT, pt.ForgedBlock(h(slot), 0, slot, h(prev) if prev else "GenesisHash"))


def tip(slot, node=1, delay=0.1):
    return pt.NodeEvent(node, slot * SLOT + delay, pt.ChainTip(name(slot)))


def cert(rnd, block, slot):
    return pt.NodeEvent(1, slot * SLOT + 0.1, pt.CertDbAddCert(rnd, "AddedPerasCertToDB", name(block)))


def decision(rnd, vote, candidate, seen=None, on_chain=None, **changes):
    """`seen` is the round, the block and the arrival slot of the latest certificate."""
    view = {"params": PARAMS, "blockMaxSlots": 30, "roundStartSlot": rnd * U,
            "candidate": name(candidate) if candidate else "genesis", "candidateAge": "ok",
            "latestCertOnChainRound": on_chain,
            "latestCertSeen": seen and {"round": seen[0], "block": name(seen[1]), "arrivalSlot": seen[2],
                                        "roundStartSlot": seen[0] * U, "extendedByCandidate": True}}
    view.update(changes)
    return pt.NodeEvent(1, rnd * U * SLOT, pt.VoteRulesDecision(rnd, "Vote" if vote else "NoVote", vote, view))


def inclusion(slot, include, seen_round, on_chain=None, two_ago=False):
    view = {"params": PARAMS, "latestCertSeen": {"round": seen_round, "block": name(5)},
            "latestCertOnChainRound": on_chain, "certFromTwoRoundsAgo": two_ago}
    return pt.NodeEvent(1, slot * SLOT, pt.CertInclusionDecision(
        slot, slot // U, "IncludeCert" if include else "DoNotIncludeCert", view))


# Two blocks, a vote in the bootstrap round 1 and its certificate, a vote in round 2
RUN = [forged(5, None), tip(5), decision(1, True, 5), cert(1, 5, 11), forged(14, 5), tip(14),
       decision(2, True, 14, seen=(1, 5, 11))]


def replay(*events):
    r = Replay(sorted(events, key=lambda e: e.t))
    return [str(p) for p in r.decisions], [str(p) for p in r.inputs], r.certs_in_blocks


class ReplayTest(unittest.TestCase):
    def test_correct_run(self):
        self.assertEqual(replay(*RUN), ([], [], []))

    def test_a_vote_that_the_rules_forbid(self):
        decisions, inputs, _ = replay(*RUN, decision(3, True, 14, seen=(1, 5, 11)))
        self.assertEqual(len(decisions), 1)
        self.assertIn("VR-1A", decisions[0])
        self.assertEqual(inputs, [])

    def test_a_missing_vote(self):
        self.assertEqual(len(replay(*RUN[:-1], decision(2, False, 14, seen=(1, 5, 11)))[0]), 1)

    def test_a_vote_for_another_block_than_decided(self):
        vote = pt.NodeEvent(1, 20.1, pt.ForgedVote(2, 0, True, boosted_block=name(5)))
        self.assertIn("voted for", replay(*RUN, vote)[0][0])

    def test_a_wrong_candidate(self):
        # Consistent with the decision, but the block of slot 14 is old enough.
        decisions, inputs, _ = replay(*RUN[:-1], decision(2, True, 5, seen=(1, 5, 11)))
        self.assertEqual(decisions, [])
        self.assertIn("the candidate", inputs[0])

    def test_a_certificate_that_was_overlooked(self):
        _, inputs, _ = replay(*RUN[:-1], decision(2, False, 14))
        self.assertIn("latest certificate seen", inputs[0])

    def test_a_restart_forgets_certificates(self):
        restart = pt.NodeEvent(1, 16.0, pt.NodeStarted())
        self.assertEqual(replay(*RUN[:-1], restart, decision(2, False, 14)), ([], [], []))

    def after_restart(self, *events):
        r = Replay(sorted(events, key=lambda e: e.t))
        self.assertEqual((r.decisions, r.inputs), ([], []))
        return [str(p) for p in r.after_restart]

    def test_a_vote_that_only_a_restart_allows(self):
        # The certificates of rounds 2 and 3 are not on chain, so with K = 3 round 4 is
        # one to resume in, but R = 2 rounds have not passed since that of round 3.
        start, restart = pt.NodeEvent(1, 0.0, pt.NodeStarted()), pt.NodeEvent(1, 36.0, pt.NodeStarted())
        run = [start, *RUN[:-1], forged(25, 13 + 1), tip(25)]
        early = decision(4, True, 25)
        self.assertEqual(self.after_restart(*run, restart, early), [])  # had seen round 1
        fork = pt.NodeEvent(1, 31.0, pt.CertDbAddCert(3, "AddedPerasCertToDB", f"{h(99)}@24"))
        self.assertIn("round 3 before it restarted", self.after_restart(*run, fork, restart, early)[0])
        # VR-1 allows it if the candidate extends the block of that certificate.
        self.assertEqual(self.after_restart(*run, cert(3, 14, 31), restart, early), [])

    def test_a_block_that_arrives_during_the_decision(self):
        # Selected in slot 14, traced just after the decision of round 2
        late = [e for e in RUN if e is not RUN[5]] + [tip(14, delay=6.3)]
        self.assertEqual(replay(*late), ([], [], []))

    def test_a_block_adopted_without_a_trace(self):
        # The limiter of the node dropped the trace of slot 14, but not of slot 25.
        dropped = [e for e in RUN if e is not RUN[5]]
        self.assertEqual(len(replay(*dropped)[1]), 1)
        self.assertEqual(replay(*dropped, forged(25, 14), tip(25)), ([], [], []))

    def test_a_dropped_trace_does_not_excuse_other_candidates(self):
        dropped = [e for e in RUN[:-1] if e is not RUN[5]]
        after = [forged(25, 14), tip(25)]
        # A block that is on no chain of the node
        _, inputs, _ = replay(*dropped, *after, forged(13, 5), decision(2, True, 13, seen=(1, 5, 11)))
        self.assertIn("the candidate", inputs[0])
        # The next tip is on a fork, which is always traced.
        _, inputs, _ = replay(*dropped, forged(13, 5), forged(25, 13), tip(25),
                              decision(2, True, 14, seen=(1, 5, 11)))
        self.assertIn("the candidate", inputs[0])

    def test_certificates_in_blocks(self):
        # No certificate from round 2: that of round 1 is included in round 4, once.
        ok = [inclusion(42, True, 1), forged(42, 14), tip(42)]
        self.assertEqual(replay(*RUN, *ok), ([], [], []))
        again = [inclusion(45, True, 1, on_chain=1), forged(45, 42), tip(45)]
        decisions, _, blocks = replay(*RUN, *ok, *again)
        self.assertEqual((len(decisions), len(blocks)), (1, 1))
        self.assertIn("already has one of round 1", blocks[0])

    def test_an_expired_certificate_in_a_block(self):
        decisions, _, blocks = replay(*RUN, inclusion(52, True, 1), forged(52, 14), tip(52))
        self.assertEqual((len(decisions), len(blocks)), (1, 1))
        self.assertIn("A = 3", blocks[0])


if __name__ == "__main__":
    unittest.main()
