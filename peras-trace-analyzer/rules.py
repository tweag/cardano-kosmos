"""The Peras rules for votes and certificates, to evaluate them again on traces.

test_rules.py compares them with results of the executable model of the
specification, which is written in Agda. Slots and rounds are numbers; the genesis
block counts as a block of slot 0.
"""
from __future__ import annotations

import dataclasses
from typing import Dict, Optional, Sequence


@dataclasses.dataclass(frozen=True)
class Params:
    ignorance_rounds: int  # R
    cooldown_rounds: int  # K
    cert_max_rounds: int  # A
    block_min_slots: int  # L
    block_max_slots: int  # Lmax
    cert_arrival_threshold: int  # X, or Δ in the specification
    bootstrap_round: Optional[int]


@dataclasses.dataclass(frozen=True)
class SeenCert:
    """The latest certificate that a node has seen."""
    round: int
    arrival_slot: int
    round_start_slot: int  # of the round of the certificate


def candidate(chain_slots: Sequence[int], round_start_slot: int, p: Params) -> Optional[int]:
    """The position of the block to vote for: the newest that is more than L slots
    old. None is the genesis block. The slots are in ascending order."""
    old_enough = [i for i, s in enumerate(chain_slots) if s + p.block_min_slots < round_start_slot]
    return old_enough[-1] if old_enough else None


def voting(p: Params, rnd: int, round_start_slot: int, candidate_slot: int, seen: Optional[SeenCert],
           candidate_extends_seen: bool, on_chain: Optional[int]) -> Dict[str, bool]:
    """Each voting rule, and whether to vote."""
    # The arrival has no lower bound here, as in the node. The model rejects a
    # certificate that arrives before its round starts.
    vr1a = (seen is not None and rnd == seen.round + 1
            and seen.arrival_slot <= seen.round_start_slot + p.cert_arrival_threshold)
    vr1b = seen is not None and candidate_extends_seen
    vr2a = seen is None or rnd >= seen.round + p.ignorance_rounds
    # Voting resumes a multiple of K rounds after this one.
    reference = max((r for r in (p.bootstrap_round, on_chain) if r is not None), default=None)
    vr2b = reference is not None and rnd >= reference and (rnd - reference) % p.cooldown_rounds == 0
    vr3 = (round_start_slot >= p.block_min_slots
           and round_start_slot <= candidate_slot + p.block_max_slots)
    return {"VR-1A": vr1a, "VR-1B": vr1b, "VR-2A": vr2a, "VR-2B": vr2b, "VR-3": vr3,
            "vote": (vr1a and vr1b or vr2a and vr2b) and vr3}


def include_cert(p: Params, rnd: int, seen_round: int, on_chain: Optional[int],
                 cert_from_two_rounds_ago: bool) -> bool:
    """Whether a block of this round has to include the latest certificate seen."""
    return (rnd >= 2  # as in the node; the model has no such condition
            and not cert_from_two_rounds_ago
            and rnd <= seen_round + p.cert_max_rounds
            and (on_chain is None or seen_round > on_chain))
