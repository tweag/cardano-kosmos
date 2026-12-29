# Peras testnet test plan

Which properties of Peras the testnet scripts in `nickel/scripts/` check, and
which they do not check yet. The scripts run on real `cardano-node` processes;
see [scripts/testing-sidecar/README.md](../scripts/testing-sidecar/README.md)
for how to run and write them.

Scope: behaviour of a network of honest nodes under faults. The voting and
inclusion rules, the databases, serialisation and cryptography are covered by
the unit and property tests of the vendored packages, in their own
repositories. Passing scripts are evidence, not proof: they do not replace an
audit, nor simulations with adversarial nodes.

Sources of the properties:
[CIP-140](https://github.com/cardano-foundation/CIPs/blob/master/CIP-0140/README.md)
(voting rules VR-1A to VR-3, block creation) and the
[design document](https://tweag.github.io/cardano-peras/peras-design.pdf).

## Covered

| Property | Script | Source |
|---|---|---|
| At most one block is certified per round, and a seat votes for at most one block per round, over all nodes | `check_peras_logs.py --safety`, run by CI and after every script | S1 and S2 of the [verification plan](peras-verification-plan.md) |
| Votes and included certificates follow from the rules, evaluated again on inputs that agree with the other traces | `check_peras_logs.py --safety` (`replay.py`) | S3 and S5 of the verification plan |
| Eligible pools vote, votes reach every node, a quorum makes one certificate per round, which reaches every node | `check_peras_logs.py`, run by CI and by the leader scripts | CIP-140, voting |
| Without a quorum, a forger includes the latest certificate, once | `cert-inclusion` | CIP-140, block creation |
| A node with the kill switch on makes no votes and includes no certificates | `killswitch`, `killswitch-cert-inclusion` | M1.4 |
| ObjectDiffusion clients terminate gracefully, also from an idle server | `objectdiffusion-termination` | M1.4 |
| After a cooldown, all pools resume voting in the same round | `cooldown-recovery` | VR-2A, VR-2B |
| Voting goes on when less than 23% of the stake is offline | `minority-offline` | quorum of 3/4 + 2% |
| A restarted node gets the certificates it missed, follows the same chain and votes again | `node-restart` | cardano-peras#343 |
| Known gap: a node that restarts in a cooldown, without peers, votes too early | `restart-in-cooldown` | G4 of the verification plan |
| A node that joins late catches up with blocks and certificates, then votes | `late-join` | cardano-peras#266 |
| Voting goes on across epoch boundaries, where the committee changes | `epoch-boundary` | design 2.2.5 |
| An expired certificate is not included: no node forges an invalid block | `expired-cert` | block creation, rule 2 |
| Peras comes back after the kill switch is turned off again | `killswitch-off` | cardano-peras#263 |
| Voting starts after a hard fork into Dijkstra | `hard-fork` | cardano-peras#92, #270 |
| After a partition, a boosted chain wins over a longer one | `partition` | design 2.7 |

## Findings

- **A boosted chain with an old tip can halt the network.** After a partition,
  nodes switch to the side with more weight, even if its last block is more than
  3k/f slots old. No node can forge on such a chain, since the current slot is
  past the forecast horizon, so no block is ever made again. Seen in an earlier
  version of `partition` with k = 20: 20% of the stake kept its own chain alive
  for 147 s while the certified side was down, and then gave it up for a chain
  that was past the horizon of 120 s. `partition` now stays within the horizon.
  To do: assess whether this can happen with mainnet parameters (36 h).

## Not possible with the current testnet

| Property | What is missing |
|---|---|
| Equivocating or withheld votes, vote splitting, forged or repeated certificates in blocks | A node that misbehaves on purpose |
| Late certificates (VR-1A) | Latency injection: nothing applies a scenario's `faults` |
| Pools without a BLS key (cardano-peras#309) | A way to leave the key out in `create-testnet-data` |
| Blocks full of transactions that also carry a certificate | A transaction generator |
| Realistic parameters (k = 2160, hundreds of seats) | A larger, long-running testnet |
