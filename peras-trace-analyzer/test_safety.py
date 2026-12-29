#!/usr/bin/env python3
"""Tests of the trace parsing and of the safety checks.

    python3 -m unittest discover -s peras-trace-analyzer
"""
import unittest

import peras_tracer as pt
from safety import Safety

BLOCK_A = r'{\219\EM\DLE\188\204j\241\DLE\DC1\US\244]W\230OF\221\128\253\156\240\191\221@*\214\SOH\172y\198\222'
HASH_A = "7bdb1910bccc6af110111ff45d57e64f46dd80fd9cf0bfdd402ad601ac79c6de"


def shown(kind, rnd, block, slot, seat=0):
    point = f'unPerasBoostedBlock = At (Bytes32RealPoint (SlotNo {slot}) "{block}")'
    if kind == "vote":
        return (f"PerasVote {{pvRoundNo = PerasRoundNo {rnd}, pvBoostedBlock = PerasBoostedBlock {{{point}}}, "
                f"pvSeatIndex = PerasSeatIndex {{unPerasSeatIndex = {seat}}}}}, unVoteWeight = 1 % 20")
    return f"PerasCert {{pcRoundNo = PerasRoundNo {rnd}, pcBoostedBlock = PerasBoostedBlock {{{point}}}, pcVoters = ..}}"


def add_vote(node, rnd, seat, block, slot=7, result="AddedPerasVoteButDidntGenerateNewCert"):
    data = {"voteId": f"PerasVoteId {{pviRoundNo = PerasRoundNo {rnd}, pviSeatIndex = PerasSeatIndex {{unPerasSeatIndex = {seat}}}}}",
            "vote": shown("vote", rnd, block, slot, seat), "result": result}
    return pt.NodeEvent(node, 0.0, pt.PerasTracer.parse_event("ChainDB.PerasVoteDbEvent.AddVote", data))


def add_cert(node, rnd, block, slot=7):
    data = {"round": f"PerasRoundNo {rnd}", "cert": shown("cert", rnd, block, slot), "result": "AddedPerasCertToDB"}
    return pt.NodeEvent(node, 0.0, pt.PerasTracer.parse_event("ChainDB.PerasCertDbEvent.AddCert", data))


class ShowTest(unittest.TestCase):
    def test_hash_from_a_real_trace(self):
        self.assertEqual(pt.bytes_from_show(BLOCK_A).hex(), HASH_A)

    def test_escapes(self):
        for text, expected in [(r"\SO\&H", [14, 72]), (r"\SOH", [1]), (r"\1\&2", [1, 50]), (r"\"\\n", [34, 92, 110]),
                               (r"\n\DEL ", [10, 127, 32])]:
            self.assertEqual(list(pt.bytes_from_show(text)), expected, text)

    def test_block_with_a_quote_in_its_hash(self):
        self.assertEqual(add_cert(1, 3, r"a\"b").event.boosted_block, "612262@7")


class SafetyTest(unittest.TestCase):
    def check(self, *events):
        s = Safety().add_all(events)
        self.assertEqual(s.unreadable, 0)
        return [r for r, _ in s.conflicting_certs()], [k for k, _ in s.conflicting_votes()]

    def test_agreement(self):
        self.assertEqual(self.check(add_cert(1, 3, "a"), add_cert(2, 3, "a"), add_cert(1, 4, "b"),
                                    add_vote(1, 3, 0, "a"), add_vote(2, 3, 0, "a"), add_vote(1, 3, 1, "b")), ([], []))

    def test_two_nodes_with_different_certificates(self):
        self.assertEqual(self.check(add_cert(1, 3, "a"), add_cert(2, 3, "b")), ([3], []))

    def test_equivocation_seen_by_different_nodes(self):
        self.assertEqual(self.check(add_vote(1, 3, 0, "a"), add_vote(2, 3, 0, "b")), ([], [(3, 0)]))

    def test_equivocation_ignored_by_the_vote_db(self):
        self.assertEqual(self.check(add_vote(1, 3, 0, "a"), add_vote(1, 3, 0, "b", result="PerasVoteAlreadyInDB")),
                         ([], [(3, 0)]))

    def test_unreadable_events_are_counted(self):
        ev = pt.PerasTracer.parse_event("ChainDB.PerasCertDbEvent.AddCert",
                                        {"round": "PerasRoundNo 3", "cert": "something else", "result": "Added"})
        self.assertEqual(Safety().add_all([pt.NodeEvent(1, 0.0, ev)]).unreadable, 1)


if __name__ == "__main__":
    unittest.main()
