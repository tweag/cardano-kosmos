# Peras model checking

A TLA+ model of the Peras protocol, checked with TLC. This is step 2
("Model-check the protocol") of [docs/peras-verification-plan.md](../docs/peras-verification-plan.md):
a bounded model with 3-4 nodes and small `K`, `R` and `A`, an adversary
that can delay, withhold, equivocate and split votes, and an environment
that can crash and restart nodes and partition the network. A bounded
model finds errors; it does not prove their absence.

## Running

```sh
./run.sh cfg/reach-cooldown.cfg        # seconds; has to find a "violation"
./run.sh cfg/smoke.cfg                 # minutes, exhaustive
./run.sh cfg/restart-g4.cfg            # under a minute, finds gap G4
./run.sh cfg/adversary-over-bound.cfg  # seconds, finds an S1 violation
```

`run.sh` downloads `tla2tools.jar` into `.tools/` on first use (Java is
the only requirement). Extra arguments are passed to TLC, e.g. simulation
mode for configurations whose state space is too large for exhaustive
search:

```sh
./run.sh cfg/adversary.cfg -simulate num=2000 -depth 120
./run.sh cfg/restart.cfg -simulate num=100000 -depth 120     # finds gap G5
./run.sh cfg/restart-s1.cfg -simulate num=100000 -depth 120  # G5 breaks S1
```

`num` is per worker, and TLC starts one worker per core.

TLC writes its output to stdout and, on a violation, a trace to
`Peras_TTrace_*.tla` and the `states/` directory. The traces of the
violations found so far are kept in `traces/`. To replay one, extract the
`CONFIG` section at its end into a `.cfg` file, and run TLC on the trace with
`Peras.tla` next to it. A simulated trace that visits a state twice, e.g. a
crash and an immediate restart, does not replay.

## The model (`Peras.tla`)

Sources of the rules, in order of authority: the executable model of
peras-design (branch `qnikst/cip-addition`, peras-design#249), vendored
into this repository by `scripts/vendor-peras-spec.sh` as
`Test.Consensus.Peras.Spec.*`; `peras-trace-analyzer/rules.py`, which is
tested against that model; and the Haskell implementation in
`packages/ouroboros-consensus`.

- **Slots and rounds.** One global slot, shared by all nodes, as in the
  Agda model. A round is `U` slots; nodes vote only in the first slot of
  a round, and a slot leader forges only in its own slot, so missing the
  slot means missing the turn.
- **Voting rules** VR-1A, VR-1B, VR-2A, VR-2B, VR-3, exactly as in
  `Peras/Voting/Rules.hs` and `rules.py`: vote iff
  `((VR-1A /\ VR-1B) \/ (VR-2A /\ VR-2B)) /\ VR-3`. The candidate is the
  newest block of the preferred chain more than `L` slots old; nodes
  never vote for genesis, as in the Agda model (`makeVote'`).
- **Certificates** form locally when the seen votes for one
  `(round, block)` reach weight `Tau`, counting at most one vote per
  voter and round (the VoteDB deduplicates, as does the Agda model's
  `insertVote`). An honest node diffuses a certificate when it forms it;
  the adversary chooses when (SendCert), so it can withhold a
  certificate and release it late.
- **Chain selection** by weight: one per block plus `B` per seen
  certificate whose block is on the chain, ties broken by tip slot,
  creator, id. This matches the Agda model (`chainWeight` over
  `allSeenCerts`) and the code (the weight snapshot of the certificate
  DB, `PerasCertDB.getWeightSnapshot`).
- **Certificate inclusion** in a forged block follows `needCert`
  (`Peras/Cert/Inclusion.hs`): the latest certificate seen, not expired
  (`r <= c.round + A`), newer than the last one on chain, and not from
  two rounds ago.
- **Blocks** are identified by numbers; signatures and hashes are
  abstracted away, so the adversary cannot forge signatures or
  certificates, only equivocate, split, withhold and delay.

### Abstractions

- Messages travel over FIFO channels, one per ordered pair of nodes:
  delayed arbitrarily and reordered across channels, but not within one
  channel. Withholding is never sending. Duplication is a no-op here
  (votes deduplicate per seat and round; certificates and blocks are
  sets), so it is not modeled.
- Blocks diffuse one at a time; a block whose parent is not known yet
  waits at the head of its channel, and an invalid block is dropped.
- Received certificates are not gossiped again; certificates also spread
  inside blocks.
- The partition is a wall between the nodes in `Isolated` and the rest,
  in both directions; messages queue on blocked channels and flow after
  a heal.
- A crash wipes what the code keeps in memory only: the votes seen and
  cast (gap G5) and the certificates seen (gap G4). The block tree is on
  disk and survives. Not all honest nodes can be down at once.
- The adversary votes for any block it knows, in any past or current
  round, to any subset of nodes (point-to-point sends), at any time;
  with `AllowAdversaryBlocks` it can also forge blocks on any chain it
  knows, with any certificate it has seen, and announce them late. It does
  not repeat a message that has no effect; otherwise the channels would grow
  without bound, and no search could complete.

Known limits of these abstractions, to fix before S8, L3 and L5:

- The adversary is too weak in one way: its own votes are deduplicated, so
  it cannot form certificates for two blocks from its own two votes.
- It is too strong in another: with `AllowAdversaryBlocks`, not used by any
  configuration yet, it can forge any number of blocks in any slot.
- A restarted node does not get certificates again that were delivered before
  the crash. Real peers offer them at once, so the gap G4 is less likely than
  it looks here, unless all nodes with the certificate restart.
- Votes, certificates and blocks share a channel, and blocks are not relayed.
  A block that the adversary sends to one node only can block the channels
  from that node for good.

### Where the specifications disagree (gap G6)

Three differences are behind `CONSTANTS` flags, so both versions can be
checked:

- `VR1ALowerBound`: the VR-1A arrival window has a lower bound
  (design, peras-design#249) or not (code, `rules.py`).
- `NeedCertMinRound2`: certificate inclusion only from round 2 (code)
  or not (Agda model).
- `CertsFromBlocks`: a certificate in a received block counts as seen
  (CIP-140, Agda model) or not (code), gap G9. The monitor behind `S3*`
  always follows the specification.

### Parameters

`Peras.tla` assumes `K > R`, `K > A` and `Delta < U`, as the design does.
All configurations use `A = R = 3` and `K = 4`; the code sets `R = A` as
well. With `A < 3` no certificate could be included during a cooldown:
`needCert` wants one that is at most `A` rounds old, while none from two
rounds ago has been seen.

After a cooldown, voting resumes in round `Rboot + K = 5` at the earliest,
that is slot 10 with `U = 2`. A smaller `MaxSlot` silently leaves cooldowns
out. `NoVoteAfterCooldown` and `reach-cooldown.cfg` guard against that; check
it again when you change the parameters.

Other deliberate choices: received blocks are validated as the design
specifies (property S5: certificate formed, from a round in `[r-A, r]`,
newer than the previous one on chain) — the code in this repository does
the same, upstream does not (gap G1); VR-1B checks ancestry exactly, where the code
assumes a boosted block older than the immutable tip is on the chain
(there is no immutable tip in the model).

## Properties

IDs are those of `docs/peras-verification-plan.md`.

| Invariant | Property | Notes |
|---|---|---|
| `S1` | At most one block is certified per round, across all nodes | over all certificates ever formed, so that a crash does not hide a violation |
| `S2` | An honest pool casts at most one vote per round | `castHistory` is never wiped, so a second vote after a restart (gap G5) breaks it |
| `S3everSeen` | Every vote is justified by the rules w.r.t. the latest certificate the node has EVER seen | needs `History = TRUE`; a vote only justified because a restart made the node forget a certificate (gap G4) breaks it |
| `S3tooEarly` | As `S3everSeen`, for votes in a round that has no certificate yet | leaves out repeated votes (gap G5) and votes that are merely late |
| `S3noEarlyCert` | Every certificate has a vote that the rules justify | only without an adversary; needs `History = TRUE` |
| `S5` | A certificate in a block of an honest node is formed, in `[r-A, r]`, newer than the previous on chain | honest nodes only; the adversary can forge bad blocks |
| `ParentClosed`, `TypeOK` | sanity | |
| `L5Halt` | no honest node sits on a chain whose tip is past the forecast horizon | defined, not enabled in any config yet; see Next steps |

L3, L5 (as liveness) and S8 are not checked yet.

## Configurations

| Config | Setup | Expected |
|---|---|---|
| `reach-cooldown.cfg` | as `smoke.cfg` | `NoVoteAfterCooldown` violated, i.e. a cooldown and its end are reachable |
| `smoke.cfg` | 2 honest nodes, no faults | holds |
| `no-faults.cfg` | 3 honest nodes, no faults | holds |
| `adversary.cfg` | 3 honest + 1 adversary of weight 1, `Tau = 3`, `W = 4` | holds: `A_w = 1 < 2*Tau - W = 2` (quorum intersection) |
| `adversary-over-bound.cfg` | 2 honest + 1 adversary of weight 2, `Tau = 2`, `W = 4` | `S1` violated: `A_w = 2 >= 2*Tau - W = 0`; the adversary alone reaches the quorum and equivocates |
| `partition.cfg` | 4 honest nodes, wall isolating node 4 | holds |
| `restart.cfg` | 3 honest nodes, crash/restart | `S2` violated (gap G5) |
| `restart-s1.cfg` | as `restart.cfg`, without `S2` | `S1` violated (through gap G5) |
| `restart-g4.cfg` | 2 honest nodes, 1 block, crash/restart | `S3tooEarly` violated (gap G4) |
| `restart-g4-cert.cfg` | as `restart-g4.cfg`, one slot more | `S3noEarlyCert` violated: the harm of gap G4 |
| `block-certs-g9.cfg` | 3 honest nodes, `CertsFromBlocks = FALSE`, wall isolating node 3 | open (gap G9) |

The state space grows steeply with `MaxSlot`, `MaxBlock` and `N`. Only the
configurations with two nodes are searched exhaustively in minutes. For the
others use simulation, which finds errors without exhaustive coverage.

## Results

Run on 2026-12-30, TLC 2026.12.27.

Exhaustive:

- `smoke.cfg`: **holds**, 4.4M distinct states, 6 minutes with 3 workers.
- `reach-cooldown.cfg`: the end of a cooldown is reached after 18 states.
- `adversary-over-bound.cfg`: **S1 violated**. The adversary votes for
  different blocks to different nodes, and its weight alone is a quorum.
- `restart-g4.cfg`: **S3tooEarly violated** (gap G4), 32 states. Both nodes
  vote in rounds 1 to 3, the certificate of round 3 is late, and a cooldown
  begins. Node 2 has seen that certificate, restarts, and votes in round 5.
  With `R = 3` it should wait until round 6. This is the scenario
  `restart-in-cooldown` of the test plan.
- `restart-g4-cert.cfg`: **S3noEarlyCert violated**, 39 states, 21M distinct
  states in 5 minutes with 7 workers. As above, but both nodes restart in
  round 5. Both vote, and round 5 gets a certificate one round before the
  healing period is over. This settles the question that the plan leaves open
  for G4: nodes with a quorum that restart together do certify a block too
  early.

Simulation:

- `restart.cfg`: **S2 violated** (gap G5), in seconds. A node votes, receives
  another block, restarts within the slot, and votes for the other block.
- `restart-s1.cfg`: **S1 violated**, in under a minute. Nobody is malicious:
  node 2 votes for two blocks in round 5 as above, nodes 1 and 3 for one
  each, and both blocks get a certificate. A node that votes twice counts as
  adversarial weight, and `W = 3`, `Tau = 2` leave no margin for that. With
  `W = 4` and `Tau = 3`, two nodes have to do it. Nothing was found there in
  27,000 traces.
- `no-faults.cfg`, `adversary.cfg`, `partition.cfg`: **no violation** in 8,000
  traces each, 1.0 to 1.2M states. All three reach the end of a cooldown.
- `block-certs-g9.cfg`: **no violation** of `S3tooEarly` in 20,000 traces. This
  is weak evidence: it takes a certificate that arrives only in a block, on a
  fork that the node does not adopt. `S3everSeen` is violated, but only by a
  vote for a block that has its certificate already.

The traces of the violations are in `traces/`.

## Next steps

- L3 and L5 as liveness properties: they need fairness constraints in
  `Spec`, and the network to eventually
  deliver; the FIFO channels plus weak fairness on delivery and Tick are
  the starting point. `L5Halt` (defined in `Peras.tla`) is the bounded
  version: enable it in a partition config with a small `Horizon` to
  reproduce the test-plan finding that a boosted chain with an old tip
  halts the network.
- S8 (a certificate released late cannot overturn the chain after a
  cooldown): the adversary can already withhold and late-release
  certificates (`SendCert`); state the property and check it in an
  adversary config with `AllowAdversaryBlocks`.
- Symmetry reduction (TLC `SYMMETRY`) for the honest nodes would allow
  larger `N`; it needs a leadership schedule that does not break the
  symmetry (round-robin currently does).
- Cross-check the model against the Agda model's test vectors
  (`peras-trace-analyzer/spec_vectors.json`), as `rules.py` does.
