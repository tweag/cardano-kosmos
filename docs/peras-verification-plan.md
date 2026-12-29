# Peras verification plan

What it would take to verify the Peras implementation formally: the properties
to verify, the gaps already found between the specification and the code, and the
order of work.

The [test plan](peras-test-plan.md) covers what the testnet scripts check. This
document covers what tests alone cannot show.

Status: draft. The gaps come from reading the code, not from running it. No
proof or model exists yet.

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
| S1 | At most one block is certified per round | design, votes and certificates (an assumption there) | None. The vote DB raises `MultipleWinnersInRound`, but only for votes seen by one node |
| S2 | An honest pool casts at most one vote per round | implicit; S1 depends on it | None |
| S3 | Honest nodes vote only if (VR-1A ∧ VR-1B) ∨ (VR-2A ∧ VR-2B), for a block of allowed age | CIP-140, design | Property test against a Haskell model |
| S4 | An accepted certificate is backed by distinct eligible seats of total weight ≥ `τ` | design, certificates | Property tests of the committee and of vote aggregation |
| S5 | A certificate in a block of round `r` is valid, newer than the last one on chain, and from a round in `[r-A, r]` | design, block body | Forging side only (`needCert` property test, `expired-cert`). See G1 |
| S6 | The selected chain is the heaviest valid candidate, and the immutable tip never recedes | design, weighted chains | ChainDB state machine test, `partition` |
| S7 | Common prefix: honest nodes never roll back more than weight `k` | CIP-140, Peras paper | None |
| S8 | A certificate released late cannot overturn the chain after a cooldown | design, attack scenarios | None |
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
| L3 | Every cooldown ends, and all honest nodes resume voting in the same round | chain quality, common prefix | `cooldown-recovery` |
| L4 | In a cooldown, the latest certificate gets on chain before it expires | an honest block within `T_CQ` | `cert-inclusion` |
| L5 | The chain keeps growing whether or not Peras succeeds | Praos assumptions | Counterexample at test parameters, see below |
| L6 | A late or restarted node obtains the certificates it missed | one honest peer | `node-restart`, `late-join` |

- **L2 is conditional by design.** An adversary with 25% of the stake can prevent
  quorums by abstaining. A weaker one can do it with some probability by vote
  splitting.
- **L5 is the most important one.** Peras may lose its fast settlement, but it
  must not make Praos worse. The finding in the test plan, where a boosted chain
  with an old tip halts the network, violates L5 with `k = 20`. Whether it can
  happen with mainnet parameters is open.

## Gaps between specification and code

Paths are relative to
`packages/ouroboros-consensus/ouroboros-consensus/src/ouroboros-consensus/Ouroboros/Consensus/`
unless they start with `packages/` or name another package.

### G1: the round of a certificate in a block is not checked

Affects S5. The ledger's `validatePerasCert`
(`packages/cardano-ledger/eras/dijkstra/impl/src/Cardano/Ledger/Dijkstra/BlockBody/Internal.hs:271`)
always returns `True` and leaves validation to consensus. Consensus
(`Ledger/Extended.hs:400`) checks the cryptography and the quorum, but neither
that the round is in `[r-A, r]` nor that it is newer than the last certificate on
chain. An older certificate is accepted and absorbed with `max`
(`Ledger/Extended.hs:375`).

- An implementation that follows the design rejects such a block and this one
  accepts it, which can split the chain.
- The design relies on increasing rounds to limit an adversary to about one
  certificate per round on chain. That limit does not hold.

To do: decide whether the design or the code is right, then test a block with an
expired certificate and one with a repeated certificate.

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
diffusion catches up, the node can satisfy VR-2 when it should not. This may be
harmless, but no argument is written down.

### G5: one vote per round depends on timing

Affects S2, and through it S1. A node votes only in the first slot of a round
(`slotInRound /= 0` in `NodeKernel.hs:1342` of `ouroboros-consensus-diffusion`),
and past votes are kept in memory only. A restart within that slot, or two nodes
running with the same key, can produce two votes for different blocks.

### G6: the specifications disagree with each other and with the code

| Rule | CIP-140 | Design | Code |
|---|---|---|---|
| Minimum block age, block in slot `s`, round starting in slot `t` | `s + L ≤ t` | `s + L < t` | `s + L < t` |
| Maximum block age `M` | none | `t < s + M` | `t ≤ s + M` |
| Cooldown `K` | `⌈(A + T_CP) / U⌉` | `⌈(T_heal + T_CQ + T_CP) / U⌉ + 1` | as the design |
| Deadline for the previous round's certificate (VR-1A) | none in the Agda rule | within the first `Δ` slots of its round | arrival slot ≤ round start + `U/3` |

One version has to be made normative before anything is proved against it. The
value `U/3` is a placeholder for `Δ` (cardano-peras#358).

### G7: a node can override consensus parameters

`orUnsafeEnv` (`Peras/Params.hs:390`) reads `K`, `R`, `A`, `B`, the quorum and
others from environment variables. Every property above assumes that all nodes
use the same values. The testnet needs the override, mainnet must not have it.

## Plan

### 1. Settle the specification

- Resolve G1 and G6 with the authors of the design and the CIP.
- Keep this document as the register of properties: each has an ID, a statement,
  its assumptions and its evidence (proved, model-checked, tested, monitored or
  assumed).

### 2. Model-check the protocol

A model in TLA+ or Quint with 3 or 4 nodes and small `K`, `R` and `A`.

- The adversary can delay, withhold, equivocate and split votes.
- The environment can crash and restart nodes and partition the network.
- Check S1, S2, S8, L3 and L5.

It answers G4 and G5 directly, and shows under which parameters the halt of L5
can happen. A bounded model finds errors, it does not prove their absence.

### 3. Prove the core

In Agda or Lean, for all parameters that meet stated conditions:

- S1, from the weight inequality and S2.
- Inequalities between parameters: `K > R`, and the shortcut in VR-1B that a
  boosted block older than the immutable tip is on our chain
  (`Peras/Voting/View.hs:327`).
- Agreement on VR-2B: nodes with the same latest certificate on chain resume in
  the same round.
- Invariants of vote aggregation (`Peras/Vote/Aggregation.hs`): the weight equals
  the sum over distinct seats, and at most one certificate is made per round.

### 4. Connect the specification to the Haskell code

The property test of the voting rules compares the code with a model written in
Haskell next to it, which mirrors it closely. A misreading shared by both passes.
Replace the model with an executable version of the formal specification, first for
the voting and inclusion rules, then for vote aggregation and chain selection.

### 5. Simulate several nodes with an adversary

Run several nodes in `io-sim` with Peras enabled. No such simulation was found:
the ThreadNet test of Praos uses `NoPerasEnabled`. This makes possible most of
what the test plan lists as not possible on the testnet: equivocating or withheld
votes, vote splitting and late certificates.

### 6. Check testnet logs against the model

Extend `peras-trace-analyzer/check_peras_logs.py` to:

- check S1 and S2 across all nodes, and S5 for every block;
- replay each node's decisions through the executable specification (S3);
- compare the measured diffusion delay with `Δ`, the assumption behind L1.

## Existing formal work

- CIP-140 contains a relational specification in Agda. It states properties but
  proves none in the document itself.
- [peras-design](https://github.com/input-output-hk/peras-design) has a small-step
  semantics in Agda and has been in maintenance mode since November 2024. In
  `SmallStep.lagda.md`, the fields for unique votes and for the absence of
  equivocation are commented out. S1 and S2 need them.
- The CIP says that `peras-design` also contains proofs and a scaffold for
  conformance tests. To do: check what is there before starting step 3 or 4.
- [Formalizing Nakamoto-Style Proof of Stake](https://arxiv.org/pdf/2007.12105)
  proves safety and liveness of a related protocol in Coq, for a synchronous
  network and static corruption.

## Assumed, not verified

- Security of BLS signatures and of the VRF.
- The probabilistic bounds of Praos: chain growth, chain quality, common prefix.
- Correctness of GHC, its runtime and STM.
- S7 in full. A mechanised proof is a research project. The plan is to cite the
  paper and prove only that the chosen parameters meet its conditions.

## Next steps

1. G1: decide which side is right and add the two block tests.
2. G6: choose the normative rules.
3. Step 2: a first model with cooldown, restart and partition.
