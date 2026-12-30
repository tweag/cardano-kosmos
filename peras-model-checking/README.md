# Peras model checking

A TLA+ model of the Peras protocol, checked with TLC. This is step 2
("Model-check the protocol") of [docs/peras-verification-plan.md](../docs/peras-verification-plan.md):
a bounded model with 2 to 4 nodes and small `K`, `R` and `A`, an adversary
that can delay, withhold, equivocate and split votes, and an environment
that can crash and restart nodes and partition the network. A bounded
model finds errors; it does not prove their absence.

## Running

```sh
./run.sh cfg/reach-cooldown.cfg        # seconds; has to find a "violation"
./run.sh cfg/restart.cfg               # seconds, finds gap G5
./run.sh cfg/restart-g4.cfg            # about a minute, finds gap G4
./run.sh cfg/halt-l5.cfg               # about a minute, finds the halt of L5
```

`run.sh` downloads TLC 1.7.4 into `.tools/` on first use and checks its hash.
Java is the only other requirement. Extra arguments are passed to TLC, e.g. for
simulation, where the state space is too large for exhaustive search:

```sh
./run.sh cfg/adversary.cfg -simulate num=2000 -depth 120
```

`num` is per worker, and TLC starts one worker per core. Do not start two runs in
the same second: TLC then fails to parse the modules.

On a violation TLC prints the trace. With `-difftrace` it prints only what changes in
each state. The traces of the violations found are kept in that form in `traces/`.

## The model (`Peras.tla`)

Sources of the rules, in order of authority: the executable model of
peras-design (branch `qnikst/cip-addition`, peras-design#249), vendored
into this repository by `scripts/vendor-peras-spec.sh` as
`Test.Consensus.Peras.Spec.*`; `peras-trace-analyzer/rules.py`, which is
tested against that model; and the Haskell implementation in
`packages/ouroboros-consensus`.

- **Slots and rounds.** One global slot, shared by all nodes, as in the
  Agda model. A round is `U` slots; nodes vote only in the first slot of
  a round, and a slot leader forges only in its own slot. Leadership is
  round-robin.
- **Voting rules** VR-1A, VR-1B, VR-2A, VR-2B, VR-3, as in
  `Peras/Voting/Rules.hs` and `rules.py`: vote iff
  `((VR-1A /\ VR-1B) \/ (VR-2A /\ VR-2B)) /\ VR-3`. The candidate is the
  newest block of the preferred chain more than `L` slots old; nodes
  never vote for genesis, as in the Agda model (`makeVote'`).
- **Certificates** form when the votes a node has seen for one
  `(round, block)` reach weight `Tau`, counting at most one vote per
  voter and round, as in the vote DB and in the Agda model's `insertVote`.
- **Chain selection** by weight: one per block plus `B` per seen
  certificate whose block is on the chain, ties broken by tip slot,
  creator, id.
- **Certificate inclusion** in a forged block follows `needCert`
  (`Peras/Cert/Inclusion.hs`): the latest certificate seen, not expired
  (`r <= c.round + A`), newer than the last one on chain, and not while a
  certificate from two rounds ago has been seen.
- **Block validity**: the certificate in a block is from a round in `[r-A, r]` and
  newer than the previous one on chain (S5). The code in this repository checks
  the same, upstream does not (gap G1).
- **Forecast horizon**: a node cannot forge on a chain whose tip is more than
  `Horizon` slots old.

### Abstractions

- **Diffusion.** There are no messages. A node takes a vote, certificate or block
  from any honest node that has it and can be reached. Any delay and any order is
  possible, items are relayed, and a restarted node can get them again. A block waits
  for its parent.
- **`Synchronous = TRUE`** restricts that: honest nodes that reach each other have the
  same items before the slot ends, and vote and forge whenever they should. The bounded
  versions of L3 and L5 need this, and it makes S8 small enough to search.
- **The adversary.** Its nodes work together, see everything at once, and give items to
  whom and when they like, across a partition too. They vote for as many blocks as they
  like. The model does not track these votes. It gives the adversary every
  certificate that they could complete, together with the votes that honest nodes ever
  cast. The adversary forges only in slots it leads, but as often as it likes and also
  later, up to `MaxAdvBlock` blocks. It cannot forge signatures.
- **The partition** is a wall between the nodes in `Isolated` and the rest.
- **A crash** wipes what the code keeps in memory only: the votes seen and cast (gap G5)
  and the certificates seen (gap G4). The blocks are on disk and survive. Not all honest
  nodes can be down at once. `MaxFaults` bounds crashes and partitions together.

Left out: the limit of `k` on rollbacks, an immutable tip, elections (every node has a
seat in every round), and epochs.

### Choices between the specification and the code

| Constant | `TRUE` | `FALSE` |
|---|---|---|
| `VR1ALowerBound` | the arrival window of VR-1A has a lower bound (design, G6) | it has none (code) |
| `NeedCertMinRound2` | certificates are included only from round 2 on (code) | from the start (Agda model) |
| `CertsFromBlocks` | a certificate in a received block counts as seen (CIP-140, Agda model) | it does not (code, G9) |
| `PersistCerts` | certificates seen survive a restart (draft ouroboros-consensus#2564) | they do not (code, G4) |
| `PersistVotes` | votes survive a restart | they do not (code, G5) |

### Parameters

`Peras.tla` assumes `K > R`, `K > A` and `Delta < U`, as the design does.
All configurations use `A = R = 3` and `K = 4`; the code sets `R = A` as
well. With `A < 3` no certificate could be included during a cooldown:
`needCert` wants one that is at most `A` rounds old, while none from two
rounds ago has been seen.

After a cooldown, voting resumes in round `Rboot + K` at the earliest. With
`Rboot = 1` and `U = 2` that is slot 10. A smaller `MaxSlot` silently leaves the end of
cooldowns out. `NoVoteAfterCooldown` and `reach-cooldown.cfg` guard against that; check
it again when you change the parameters.

## Properties

IDs are those of `docs/peras-verification-plan.md`. "History" means that the invariant
only has a meaning with `History = TRUE`, "sync" with `Synchronous = TRUE`.

| Invariant | Property | Needs |
|---|---|---|
| `S1` | At most one block is certified per round, over all certificates ever formed | |
| `S2` | An honest pool casts at most one vote per round, over all votes ever cast | |
| `S3everSeen` | Every vote is justified by the rules, given the latest certificate the node has EVER seen | History |
| `S3tooEarly` | As `S3everSeen`, for votes in a round that has no certificate yet. Leaves out repeated votes and votes that are merely late | History |
| `S3noEarlyCert` | Every certificate has a vote that the rules justify | History, no adversary |
| `S5` | A certificate in a block of an honest node is formed, in `[r-A, r]`, newer than the previous on chain | |
| `S8` | When a node votes again after a cooldown, no certificate of an earlier round, formed or still possible, can take that block off its chain | History |
| `L3bounded` | No more than `MaxCooldown` rounds pass without a certificate | sync, honest quorum |
| `L5notHalted` | It does not happen that all honest nodes are on chains past the horizon, while the longest chain of one of them, without boosts, is not | sync |
| `ParentClosed`, `TypeOK` | sanity | |

## Configurations and results

Run on 2026-12-30 with TLC 1.7.4. "Exhaustive" means every state within the bounds of the
configuration, "simulation" random traces, which is much weaker.

As expected:

| Config | Setup | Result |
|---|---|---|
| `no-faults.cfg` | 3 honest nodes | holds in 8,000 simulated traces |
| `adversary.cfg` | 3 honest nodes, 1 adversary, `Tau = 3`, `W = 4`, so `A_w = 1 < 2*Tau - W = 2` | holds in 8,000 simulated traces |
| `partition.cfg` | 4 honest nodes, wall around node 4 | holds in 8,000 simulated traces |
| `smoke.cfg` | 2 honest nodes, no faults | holds, exhaustive, 12.7M states, 7 minutes with 3 workers |
| `restart-votes-persisted.cfg` | as `restart.cfg`, `PersistVotes` | S1 and S2 hold, exhaustive, 203,714 states |
| `restart-g4-certs-persisted.cfg` | as `restart-g4.cfg`, `PersistCerts` | `S3tooEarly` and `S3noEarlyCert` hold, exhaustive, 4.7M states |
| `late-cert-s8.cfg` | partition in the first rounds, 1 adversary, boost 2 | S8 holds, exhaustive, 9.9M states, 34 minutes with 3 workers |
| `cooldown-l3.cfg` | the same partition, 1 adversary, `MaxCooldown = K = 4` | `L3bounded` holds, exhaustive, 1.1M states, 4 minutes with 3 workers |

Controls. TLC has to find a violation, otherwise the check they belong to shows nothing:

| Config | Violated | What it shows |
|---|---|---|
| `reach-cooldown.cfg` | `NoVoteAfterCooldown` | the bounds include the end of a cooldown |
| `adversary-over-bound.cfg` | `S1` | the adversary equivocates, once its weight is over the bound |
| `late-cert-s8-large-boost.cfg` | `S8` | with boost 8 the late certificate does overturn the chain |
| `cooldown-l3-tight.cfg` | `L3bounded` | cooldowns of 4 rounds happen |

Problems found:

| Config | Violated | Gap |
|---|---|---|
| `restart.cfg` | `S2` | G5: a node votes, restarts within the slot, gets another block and votes for that |
| `restart-s1.cfg` | `S1` | G5: the same, and both blocks get a certificate. All nodes are honest |
| `restart-g4.cfg` | `S3tooEarly` | G4: a node restarts in a cooldown and votes before the healing period is over |
| `restart-g4-cert.cfg` | `S3noEarlyCert` | G4: two nodes do that together and certify a block |
| `halt-l5.cfg` | `L5notHalted` | L5: a boosted chain with an old tip halts all nodes |

Open: `block-certs-g9.cfg` (gap G9, certificates in blocks do not count as seen). No
harmful vote in 200 s of simulation. That is weak evidence: it takes a certificate that
arrives only in a block, on a fork that the node does not adopt.

What the results mean for the implementation is in the verification plan.

### Notes

- **S1 through G5.** `restart-s1.cfg` has `W = 3` and `Tau = 2`. A node that votes twice
  counts as adversarial weight, and `A_w = 1` is not below `2*Tau - W = 1`. With mainnet's
  quorum it takes far more weight than one node.
- **L3.** `CooldownCanBeTooLong` drops the states from which the bound cannot be broken
  before `MaxSlot`. That hides no violation of `L3bounded`, but the other invariants are
  checked on fewer states there.
- **S8** depends on the boost. In `late-cert-s8.cfg` the honest chain outgrows it during the
  healing period, in `late-cert-s8-large-boost.cfg` it does not. The adversary has no blocks
  of its own there.
- **L5.** `halt-l5.cfg` uses a state constraint, `CertifiedSideDown`, to lead the search to
  the scenario seen on a testnet. It shows that the halt can happen, not how likely it is.

## Next steps

- S8 and L3 with blocks of the adversary (`MaxAdvBlock > 0`), and a directed
  configuration for G9.
- L3 and L5 as liveness properties, with fairness constraints. They are bounded versions
  now.
- Cross-check the model against the Agda model's test vectors
  (`peras-trace-analyzer/spec_vectors.json`), as `rules.py` does. So far the rules were
  only compared by reading.
