# Peras verification plan

What it would take to verify the Peras implementation formally: the properties
to verify, the gaps already found between the specification and the code, and the
order of work.

The [test plan](peras-test-plan.md) covers what the testnet scripts check. This
document covers what tests alone cannot show.

Status: draft. Most gaps come from reading the code. A bounded
[model](../peras-model-checking/README.md) confirms G4, G5 and the halt of L5. No usable
proof exists yet, see [Existing formal work](#existing-formal-work).

## Approach

"Peras is correct" splits into three claims, each with its own method:

1. **The protocol is right**: the rules imply safety and liveness.
   Method: model checking and proofs.
2. **The code follows the protocol**: the Haskell code refines the rules.
   Method: conformance tests against the formal specification.
3. **The assumptions hold**: diffusion delay, honest stake, consistent
   parameters. Method: monitoring on the testnet.

Sources of the properties:
[CIP-140](https://github.com/cardano-foundation/CIPs/blob/master/CIP-0140/README.md)
and the
[design document](https://tweag.github.io/cardano-peras/peras-design.pdf).

Notation: `U` round length, `L` minimum block age, `A` certificate expiry, `R`
ignorance period, `K` cooldown period, `B` boost, `k` security parameter, `τ`
quorum threshold including the safety margin, `Δ` network delay.

## Safety properties

A violation is a finite trace, so these can be checked as invariants of a model
and as monitors over logs.

| ID | Property | Source | Evidence today |
|---|---|---|---|
| S1 | At most one block is certified per round | design, votes and certificates (an assumption there) | `check_peras_logs.py --safety`, over the nodes of every testnet run. The vote DB raises `MultipleWinnersInRound`, but only for votes seen by one node. Model: holds, unless honest nodes vote twice (G5) |
| S2 | An honest pool casts at most one vote per round | implicit; S1 depends on it | `check_peras_logs.py --safety`, as for S1. Model: broken by a restart (G5) |
| S3 | Honest nodes vote only if (VR-1A ∧ VR-1B) ∨ (VR-2A ∧ VR-2B), for a block of allowed age | CIP-140, design | `SpecConformance`: comparison with the Agda model, from the chain to the decision. Before it, a property test against a Haskell model. On testnets, `replay.py` evaluates every decision again. Model: broken by a restart (G4) |
| S4 | An accepted certificate is backed by distinct eligible seats of total weight ≥ `τ` | design, certificates | Property tests of the committee and of vote aggregation. `SpecConformance` for the quorum |
| S5 | A certificate in a block of round `r` is valid, newer than the last one on chain, and from a round in `[r-A, r]` | design, block body | Forging: `SpecConformance`, `needCert` property test, `expired-cert`, `replay.py` for the blocks of testnets. Validation: `Test.Consensus.Peras.Cert.InBlock`. Not upstream, see G1 |
| S6 | The selected chain is the heaviest valid candidate, and the immutable tip never recedes | design, weighted chains | `SpecConformance` for the weight of two forks, ChainDB state machine test, `partition` |
| S7 | Common prefix: honest nodes never roll back more than weight `k` | CIP-140, Peras paper | None |
| S8 | A certificate released late cannot overturn the chain after a cooldown | design, attack scenarios | Model: holds for one early partition, if the healing period outgrows the boost |
| S9 | A syncing node selects the honest chain, comparing weighted density | design, Genesis | Not implemented. See G3 |
| S10 | A node downloads at most a bounded number of votes per seat and round | design, equivocation | None with a misbehaving peer |

### S1: quorum intersection

Let `W` be the total weight of the committee and `A_w` the weight of the
adversary, who can vote twice. If two blocks both reach the quorum `τ` in one
round, then `2τ ≤ W + A_w`. Without further assumptions on how weight is split
between seats, S1 is guaranteed when

    A_w < 2τ - W

With `τ = 0.77` and `W = 1`, this is `A_w < 0.54`. Two things to prove or bound:

- `W` is not exactly 1 when some seats are non-persistent. The safety margin has
  to cover the difference.
- The argument needs S2. An honest pool that votes twice counts towards `A_w`.

## Liveness properties

These hold only under assumptions on time and stake. On a log, only bounded
versions can be checked ("within N rounds").

| ID | Property | Assumptions | Evidence today |
|---|---|---|---|
| L1 | If votes of weight ≥ `τ` are cast for one block, every honest node has the certificate before the round ends | delay ≤ `Δ` | `check_peras_logs.py` |
| L2 | Successful rounds are followed by successful rounds | honest online weight ≥ `τ`, no vote splitting | `minority-offline`, `epoch-boundary` |
| L3 | Every cooldown ends, and all honest nodes resume voting in the same round | chain quality, common prefix | `cooldown-recovery`. Model: no cooldown lasts longer than `K` rounds, after one early partition |
| L4 | In a cooldown, the latest certificate gets on chain before it expires | an honest block within `T_CQ` | `cert-inclusion` |
| L5 | The chain keeps growing whether or not Peras succeeds | Praos assumptions | Counterexamples on a testnet and in the model, see below |
| L6 | A late or restarted node obtains the certificates it missed | one honest peer | `node-restart`, `late-join` |

- **L2 is conditional by design.** An adversary with 25% of the stake can prevent
  quorums by abstaining. A weaker one can do it with some probability by vote
  splitting.
- **L5 is the most important one.** Peras may lose its fast settlement, but it
  must not make Praos worse. The finding in the test plan, where a boosted chain
  with an old tip halts the network, violates L5 with `k = 20`. The model finds the
  same halt (`halt-l5.cfg`), without an adversary and with votes and certificates that
  survive restarts:

  1. A partition isolates a minority. The other side has a quorum and certifies blocks.
  2. That side goes down for longer than the forecast horizon. The minority goes on.
  3. The two sides meet. The boosts make the old chain the heavier one, so all nodes
     switch to it. Its tip is past the horizon, and nobody can forge.

  With Praos alone they would select the longer chain of the minority and go on.
- **L5 on mainnet** is not checked, only estimated by hand, with `k = 2160`, `f = 1/20`,
  `U = 90`, `B = 15`, a horizon of `3k/f` = 36 h, and a certificate in every round. If the
  partition isolates 20% of the stake, the certified side has to run for about 1.8 h after
  it, and then be down for more than 36 h. With Praos alone it takes about 12 h. So the
  outage has to be as long as before, but a much shorter partition is enough. The minority's
  chain has about 1360 blocks by then, fewer than `k`, so the limit on rollbacks does not
  stop the switch. Other limits were not looked at.

## Gaps between specification and code

Paths are relative to
`packages/ouroboros-consensus/ouroboros-consensus/src/ouroboros-consensus/Ouroboros/Consensus/`
unless they start with `packages/` or name another package.

### G1: the round of a certificate in a block was not checked

Affects S5. Fixed here, not upstream. The authors of the design still have to confirm
the rule: it changes which blocks are valid, so all nodes have to agree on it.

The ledger's `validatePerasCert`
(`packages/cardano-ledger/eras/dijkstra/impl/src/Cardano/Ledger/Dijkstra/BlockBody/Internal.hs:271`)
always returns `True` and leaves validation to consensus. Consensus only checked the
cryptography and the quorum. Now `checkPerasCertInBlockRound`
(`Peras/Cert/Inclusion.hs`), called when a block is applied (`Ledger/Extended.hs`), also
rejects a certificate

- from more than `A` rounds before the block,
- that is not newer than the latest one on the chain that the block extends,
- of a later round than the block.

`A` is that of the epoch of the block, as when a block is forged. Blocks that are
applied again, e.g. from disk at startup, are not checked again.

Without the rule, an implementation that follows the design rejects blocks that this one
accepts, which can split the chain. The design also relies on increasing rounds to limit
an adversary to about one certificate per round on chain.

Tests: `Test.Consensus.Peras.Cert.InBlock` applies such blocks. A property in
`Test.Consensus.Peras.Cert.Inclusion` checks that a certificate that `needCert` includes
is valid in the block, unless it is from a later round. `needCert` follows the CIP and
does not exclude those, but a node whose clock is behind can have seen one. The ChainDB
thus does not consider it for inclusion (`getPerasCertInclusionView`). That has no test.
On a testnet (`cert-inclusion`, 2026-12-30) all nodes accepted the certificates in blocks.

One case is left in which an honest node could forge an invalid block. It chooses the
parent of the block first, and decides about the certificate later, on its chain at that
time. If it switches to a fork in between, the parent can already have the certificate.
That window is short, and it was not observed.

The gap is upstream, as of 2026-12-29:

- At the tip of the [stack of PRs](https://github.com/IntersectMBO/ouroboros-consensus/stack/2570)
  (`object_diffusion/gsm`, `d188b52`) `perasCertMaxRounds` is only used to decide what to
  include, never to validate a block.
- [#2577](https://github.com/IntersectMBO/ouroboros-consensus/pull/2577) stops
  resolving rounds of the next epoch, and nothing else.
- The work in progress that moves the validation to the ledger
  ([cardano-peras#152](https://github.com/tweag/cardano-peras/issues/152)) mirrors the
  function, so it has the same gap.

There a certificate can be from the epoch of the block or the one before. On mainnet that
is up to 9600 rounds, while `A` is 484.

An expired certificate may be more than wasted space. `K` is longer than `A` by a
common prefix window, so that all nodes agree on the latest certificate on chain
when they resume voting (VR-2B). A certificate that was withheld and is included
later than `A` rounds changes that round without this window. This follows from the
design, it was not tried out.

### G2: votes and certificates are accepted without checking block age or future rounds

Affects S3 and S4. `defaultVerifyPerasVote` and `defaultVerifyPerasCert`
(`Block/SupportsPeras.hs:373`, `:438`) leave the check for the future to the hard
fork combinator. Its instance (`HardFork/Combinator/Basics.hs`) only checks that
the eras match. The one bound on the round is that it belongs to the current or
the previous epoch (`Peras/Context.hs`). Honest nodes apply the age limits when
they vote, but nobody rejects a vote that breaks them.

Related: cardano-peras#308.

### G3: Genesis compares density without weight

Affects S9. `densityDisconnect` (`Genesis/Governor.hs:377`) counts blocks only.
The design describes an attack on exactly this: boosts can leave the honest chain
heavy but sparse, so a syncing node prefers a dense adversarial chain.

### G4: a restarted node forgets the latest certificate it has seen

Affects S3 and S8. The latest certificate seen is held in memory
(`Storage/PerasCertDB/Impl.hs`). After a restart it is absent, and VR-2A is then
true (`Peras/Voting/Rules.hs:303`), as for a first bootstrap. Until certificate
diffusion catches up, the node can satisfy VR-2 when it should not.

This happens: in `restart-in-cooldown`, pool8 sees the certificate of round 12,
restarts in round 14 while the other nodes are frozen, and votes in round 15 through
VR-2. With `R = 4` it should not vote before round 16.

It needs all of: a cooldown that has begun, a round `c*K` after the certificate on
chain, less than `R` rounds after the latest certificate, and a start of the round
before the certificates are back. One such vote does no harm. It takes nodes
with a quorum that restart together, e.g. after a power failure or an upgrade, to
certify a block without the healing period.

The model confirms both. In `restart-g4.cfg` one node restarts and votes too early, in
`restart-g4-cert.cfg` two nodes with a quorum do, and their block is certified before the
healing period is over. If certificates survive a restart (`restart-g4-certs-persisted.cfg`),
neither happens, in all states within the bounds.

`check_peras_logs.py --safety` reports such votes in every scenario, by comparing them
with the certificates seen before the restart. `restart-in-cooldown` lists that check in
`known_gaps`, so that it does not fail.

The draft [#2564](https://github.com/IntersectMBO/ouroboros-consensus/pull/2564)
stores certificates on disk and, by its description, restores the latest one seen.
That should close the gap. `restart-in-cooldown` then fails, and has to expect
`NoVote`, without `known_gaps`.

Seen on testnets on 2026-12-29, one restart each in `cooldown-recovery`,
`node-restart` and `partition`: the node had the latest certificate again within
0.1 s, 5 to 6 s before its first decision, and made no vote that the rules forbid.
With peers, the restart has to be that close to the start of a round.

### G5: one vote per round depends on timing

Affects S2, and through it S1. A node votes only in the first slot of a round
(`slotInRound /= 0` in `NodeKernel.hs:1342` of `ouroboros-consensus-diffusion`),
and past votes are kept in memory only. A restart within that slot, or two nodes
running with the same key, can produce two votes for different blocks.

The model finds the restart (`restart.cfg`). It also finds two certificates in one round
with honest nodes only (`restart-s1.cfg`), where one double voter is enough to break
`A_w < 2τ - W`. With `τ = 0.77` that takes 54% of the committee's weight, so on mainnet the
restarts mainly use up margin against an adversary. If votes survive a restart
(`restart-votes-persisted.cfg`), S1 and S2 hold in all states within the bounds. #2564
stores certificates, so it does not close this gap. Two nodes with the same key need another
solution.

### G6: the specifications disagree with each other and with the code

| Rule | CIP-140 | Design | Code |
|---|---|---|---|
| Minimum block age, block in slot `s`, round starting in slot `t` | `s + L ≤ t` | `s + L < t` | `s + L < t` |
| Maximum block age `M` | none | `t < s + M` | `t ≤ s + M` |
| Cooldown `K` | `⌈(A + T_CP) / U⌉` | `⌈(T_heal + T_CQ + T_CP) / U⌉ + 1` | as the design |
| Deadline for the previous round's certificate (VR-1A) | none in the Agda rule | within the first `Δ` slots of its round | arrival slot ≤ round start + `U/3` |

One version has to be made normative before anything is proved against it. The
value `U/3` is a placeholder for `Δ` (cardano-peras#358).

[peras-design#249](https://github.com/input-output-hk/peras-design/pull/249), our
draft, adds the deadline to the Agda rule: the certificate must arrive in
`[start, start + Δ]`, both ends included. The code has no lower bound, so it
accepts a certificate that arrives before its round starts.

### G7: a node can override consensus parameters

`orUnsafeEnv` (`Peras/Params.hs:390`) reads `K`, `R`, `A`, `B`, the quorum and
others from environment variables. Every property above assumes that all nodes
use the same values. The testnet needs the override, mainnet must not have it.

### G8: the voting deadline of an era transition underflows in short epochs

Not about Peras, but it affects its testnets. `votingDeadline`
(`ouroboros-consensus-cardano/.../Shelley/Ledger/Ledger.hs`) is the start of the next
epoch minus two stability windows. With the testnet's `epochLength = 720`, `k = 10`
and `f = 0.05`, that is 720 - 1200 in the first epoch. A node built with the cabal flag
`asserts` crashes there. Without it, the number wraps around and is larger than any
slot. Mainnet is not affected: an epoch has 432000 slots, two windows 259200.

### G9: a certificate that arrives in a block does not count as seen

In CIP-140 and in its executable model, a node adds the certificates in the chains that
it receives to those it has seen, also from a chain that it does not adopt. The code only
reads a certificate in a block to validate it and to record its round as the latest one
on chain (`Ledger/Extended.hs`). Only certificate diffusion and the node's own votes add
to the `PerasCertDB`. A certificate that arrives in a block and nowhere else

- does not boost its block,
- is not the latest certificate seen (VR-1, VR-2A, and what a forger includes),
- is not passed on by certificate diffusion.

Test: "Peras certificates" in `Test.Ouroboros.Storage.ChainDB.Unit`. A node with the
certificate only in a block switches to a longer fork. With the same certificate from
diffusion it stays. If the gap is closed, that test has to change.

What follows is from reading. The model has not found a vote that is too early because of it
(`block-certs-g9.cfg`), but the simulation is unlikely to reach the case, so this is open:

- Honest nodes rarely notice. The forger of the block has the certificate in its
  database, and offers it by diffusion.
- An adversary can put a certificate that it withheld into its block only. All nodes that
  have not seen it then agree with each other, but judge the chain by less weight than
  the specification does.
- VR-2 is mostly safe. If the certificate is on the node's chain, VR-2B waits `K` rounds
  from it, which is more than `R`. If it is on a fork that the node does not adopt,
  nothing stands in for VR-2A.

The design only says that certificates "can occasionally be diffused in blocks too". Its
authors have to say whether nodes should take them from there.

## Plan

### 1. Settle the specification

- Resolve G1, G6 and G9 with the authors of the design and the CIP.
- Keep this document as the register of properties: each has an ID, a statement,
  its assumptions and its evidence (proved, model-checked, tested, monitored or
  assumed).

### 2. Model-check the protocol

A first version is done: [`peras-model-checking`](../peras-model-checking/README.md), in TLA+,
with 2 to 4 nodes and small `K`, `R` and `A`. The README lists every configuration with its
result.

- The adversary can delay, withhold, equivocate and split votes.
- The environment can crash and restart nodes and partition the network.
- S1, S2, S3, S5, S8 and bounded versions of L3 and L5 are checked.

Results: G4 and G5 are real and do harm, and storing certificates and votes closes them. The
halt of L5 follows from the protocol, not from the code. A bounded model finds errors, it does
not prove their absence.

To do:

- S8 and L3 with an adversary that also forges blocks, and a directed search for G9.
- Under which parameters the halt of L5 can happen. The estimate for mainnet above is not from
  the model.
- Compare the rules of the model with the test vectors of the Agda model.

### 3. Prove the core

In Agda or Lean, for all parameters that meet stated conditions. The definitions
in `SmallStep.lagda.md` are a starting point, but the proofs have to be written
from scratch: `main` of `peras-design` has none for these.

- S1, from the weight inequality and S2. Done in general form in peras-design#249;
  to do: connect it to the certificates of the model.
- Inequalities between parameters: `K > R`, and the shortcut in VR-1B that a
  boosted block older than the immutable tip is on our chain
  (`Peras/Voting/View.hs:327`).
- Agreement on VR-2B: nodes with the same latest certificate on chain resume in
  the same round. Done in peras-design#249.
- Invariants of vote aggregation (`Peras/Vote/Aggregation.hs`): the weight equals
  the sum over distinct seats, and at most one certificate is made per round.

### 4. Connect the specification to the Haskell code

Done for the voting and inclusion rules, vote aggregation and chain selection: `Test.Consensus.Peras.SpecConformance` in
the tests of `ouroboros-consensus` compares each rule with the executable model of
peras-design#249, which is translated from Agda. It starts from a chain, so it also
covers how the inputs of the rules are computed (`Peras/Voting/View.hs`), which no
test did before. CI runs it.

Votes and certificates go through the real `PerasVoteDB` and `PerasCertDB`, with the mock
committee:

- *Vote aggregation*: the same votes, with random weights, repeated and equivocating ones,
  give the same certificates, at the same vote.
- *Chain selection*: for two forks and certificates in any order, both prefer the same
  chain, and have the same latest certificate.

Planted bugs were found in both: `>` for `>=` in the quorum, and boosts that replace each
other when they should add up.

`scripts/vendor-peras-spec.sh` copies the model from a checkout of `peras-design`.
Run it again when the model changes.

The test stays within assumptions that are listed at the top of the module. Three of
them are differences that are still open: the lower bound for the arrival of a
certificate (G6), certificates in rounds 0 and 1, and certificates in blocks (G9).

Two more are expected:

- If two blocks reach a quorum in one round, the model makes both certificates. The code
  reports `MultipleWinnersInRound` and drops the vote. A node counts one
  vote per voter and round, so this needs `2τ ≤ W`. The test checks that it happens in
  exactly the same cases.
- At equal weight, the model compares slot, creator and signature of the tips, the code
  the tiebreaker of Praos. The test only checks that both see a tie.

Not compared: the limit of `k` on rollbacks and garbage collection, which the model does
not have, and real committees and signatures.

To do: the external runner of `peras-design` can test a whole node. It pushes whole
chains and votes slot by slot, so it needs an adapter to the mini-protocols.

### 5. Simulate several nodes with an adversary

Run several nodes in `io-sim` with Peras enabled. No such simulation was found:
the ThreadNet test of Praos uses `NoPerasEnabled`. This makes possible most of
what the test plan lists as not possible on the testnet: equivocating or withheld
votes, vote splitting and late certificates.

Started with one real node: `Test.Consensus.Peras.Node` runs the node kernel, ChainDB and network
protocols of the Leios node tests in `io-sim` with Peras enabled, and scripted peers cast votes
over vote diffusion. The crypto is mocked, and the committee has four seats of equal weight with a
quorum of three. Checked over rounds 1 to 4:

- the node votes in the bootstrap round, forms a certificate with two peers' votes, boosts the
  block, and goes on voting by VR-1;
- with one peer's vote it forms no certificate, and votes again only when VR-2 allows it;
- without a pool of its own it forms the certificate from three peers' votes.

A quorum lowered by one seat and a broken VR-1A, planted on purpose, are both caught.

Still to do, in this order:

1. attacks by the scripted peers: double votes, late certificates, certificates only in blocks
   (G9), votes for future rounds or blocks of a wrong age (G2);
2. several real nodes: S1, the halt (L5), restarts (G4, G5) and partitions.

### 6. Check testnet logs against the model

Done: `check_peras_logs.py --safety`, after every scripted run and in CI.

- S1 and S2 are checked across all nodes.
- S3 and S5: a node traces the inputs of each decision, in the field `view`.
  `replay.py` evaluates the rules again on them, and compares the inputs with what
  the other traces say about the chain and the certificates of the node.
- The rules in `rules.py` are tested against results of the Agda model.
- The nodes have to agree on the parameters of Peras, which are traced as well (G7).

To do: compare the measured diffusion delay with `Δ`, the assumption behind L1.

## Existing formal work

### CIP-140

Contains a relational specification in Agda. It states properties but proves none
in the document itself. For proofs and conformance tests it refers to
`peras-design`.

### peras-design

[peras-design](https://github.com/input-output-hk/peras-design) has been in
maintenance mode since November 2024. Checked at commit `1ea1b655` with
Agda 2.6.4.3, the version the CIP names, and standard library 2.0.

| Part | State |
|---|---|
| `src/Peras/SmallStep.lagda.md`: small-step semantics | Typechecks. Definitions only. The fields for unique votes and no equivocation, which S1 and S2 need, are commented out |
| `src/Peras/Conformance/Model.agda`: executable model | Typechecks. Translated to Haskell with `agda2hs` |
| `src/Peras/Conformance/Soundness.agda`: the model follows the semantics | **Does not typecheck**, see below |
| `peras-simulation`: conformance tests with `quickcheck-dynamic` | Present, with a runner for external nodes over a pipe (JSON). Not run for this document |
| Safety or liveness of the protocol | No theorem found on `main`. An old branch, `yveshauser/proofs`, postulates chain growth and has common prefix commented out |

The soundness proof is the only large proof, and it cannot be relied on:

- **It has gaps.** Five properties of the block tree are holes: certificates of
  known chains are known, the preferred chain is valid, optimal and known, and a
  quorum yields a certificate. Cases are missing for `BadChain`, and for `Tick`
  whenever the slot is not the first of a round or the node casts no vote.
- **Its assumptions are contradictory.** `existsTrees` is postulated, and it
  implies that a clock does not change when it ticks. With it, any state that
  satisfies the `Invariant` of the proof leads to a contradiction, so the theorem
  would say nothing even with the gaps filled. The postulates `fetched→[]`,
  `foldr-step` and `eqList-sound` are false as well. Each was refuted in Agda.
- **CI does not check it.** The Agda build collects `*.lagda.md` files only, and
  no file imports this one.

This does not show that the model is wrong, only that nothing proves it right.

The unmerged `yveshauser/*` branches with later or earlier versions of the
soundness proof have holes too, and those inspected keep `existsTrees`.

The model on `main` also differs from what this repository implements:

| | Model | Code |
|---|---|---|
| Quorum | counts votes | sums weights |
| VR-1A | no deadline for the certificate (added by #249) | arrival deadline |
| Several certificates for one block | one boost | boosts add up (also in #249) |
| Maximum block age (VR-3) | none | `perasBlockMaxSlots` |
| Bootstrap round (VR-2B) | none | `perasBootstrapStatus` |
| Parties | the tested node and one other, both honest | any |

### peras-design#249

The draft [peras-design#249](https://github.com/input-output-hk/peras-design/pull/249)
(branch `qnikst/cip-addition` of the tweag fork) brings the specification, the
executable model and the Haskell prototype closer to the code. With the local
changes on top of `cba6b69b`, not published yet, it has:

- the VR-1A deadline, the block age limits (VR-3) and the bootstrap round (VR-2B);
- no genesis certificate: before the first quorum there is none, as in the code;
- quorums by weight, over at most one vote per party and round;
- boosts that add up, and chains that are invalid if a certificate has a boost
  other than `B`.

`Properties.lagda.md` replaces the soundness proof. It has no holes and is checked
by CI. It proves:

- **S1, in general form**: two quorums for different blocks need `2τ ≤ W + A_w`. Not
  yet connected to the certificates of the model.
- Two parties in the same round, with the same parameters and the same latest
  certificate on chain, agree on VR-2B. This is a part of L3.
- Without a certificate and a bootstrap round, nobody votes.
- In every reachable state of the model, a party has at most one vote per round,
  and every certificate has the boost `B`.

Open points:

- That the model follows the small-step semantics is no longer claimed.
- The VR-1A deadline has a lower bound in the specification, but not in the code.
- The code never includes a certificate in rounds 0 and 1, the specification can.

### Other

- [Formalizing Nakamoto-Style Proof of Stake](https://arxiv.org/pdf/2007.12105)
  proves safety and liveness of a related protocol in Coq, for a synchronous
  network and static corruption. The semantics in `peras-design` follow it.

## Assumed, not verified

- Security of BLS signatures and of the VRF.
- The probabilistic bounds of Praos: chain growth, chain quality, common prefix.
- Correctness of GHC, its runtime and STM.
- S7 in full. A mechanised proof is a research project. The plan is to cite the
  paper and prove only that the chosen parameters meet its conditions.

## Next steps

1. G1: confirm the rule with the authors of the design, then send it upstream.
2. G6 and G9: choose the normative rules, and the open differences of step 4.
3. L5: take the halt to the authors of the design. It is in the protocol.
4. G5: store the votes cast, next to the certificates of #2564.
5. Step 2: the open points of the model.
6. Step 5: votes and certificates of a misbehaving node.
