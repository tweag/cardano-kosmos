#!/usr/bin/env python3
"""Compare rules.py with the results of the Agda model, see spec-vectors/."""
import json
import os
import unittest

import rules

VECTORS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "spec_vectors.json")


class SpecVectorsTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with open(VECTORS) as f:
            cls.vectors = json.load(f)

    def test_voting(self):
        self.assertGreater(len(self.vectors["voting"]), 500)
        for v in self.vectors["voting"]:
            p = rules.Params(v["ignoranceRounds"], v["cooldownRounds"], 0, v["blockMinSlots"], v["blockMaxSlots"],
                             v["certArrivalThreshold"], v["bootstrapRound"])
            start = v["round"] * v["roundLength"]
            cand = rules.candidate(v["chain"], start, p)
            s = v["seen"]
            seen = s and rules.SeenCert(s["round"], s["arrivalSlot"], s["round"] * v["roundLength"])
            extends = bool(s) and s["block"] is not None and cand is not None and s["block"] <= cand
            got = rules.voting(p, v["round"], start, 0 if cand is None else v["chain"][cand], seen, extends, v["onChain"])
            self.assertEqual({"candidate": cand, **got}, v["expected"], v)

    def test_inclusion(self):
        self.assertGreater(len(self.vectors["inclusion"]), 300)
        for v in self.vectors["inclusion"]:
            p = rules.Params(0, 1, v["certMaxRounds"], 0, 0, 0, None)
            latest = max(v["certs"])
            got = rules.include_cert(p, v["round"], latest, v["onChain"], v["round"] - 2 in v["certs"])
            self.assertEqual(latest if got else None, v["expected"], v)


if __name__ == "__main__":
    unittest.main()
