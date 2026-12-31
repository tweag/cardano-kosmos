# testing-sidecar

Scripts that act on a running testnet and check what its nodes trace. They
replace step-by-step manual reproductions (stop a node in the TUI, edit a file,
grep the logs between two timestamps) with a file that runs the same way
locally and in CI.

## Running a script

```sh
./scripts/run-peras-testnet.sh --script nickel/scripts/killswitch-cert-inclusion.ncl
```

The scenario defaults to the one the script names. The `testing-sidecar` process runs
the script once the first node is up. It logs to `devnet-env/logs/testing-sidecar.log`
and writes a report to `devnet-env/script-report.json`.

With `--no-tui`, the testnet stops when the script ends and the exit code is
the script's outcome: 0 PASS, 1 FAIL, 2 ERROR, 3 INCONCLUSIVE.

A script that passes, or is inconclusive, still fails if the traces of all nodes
together violate a safety property (`check_peras_logs.py --safety`): two certified
blocks in a round, two votes of a seat in a round, or a decision to vote or to
include a certificate that does not follow from the rules. A script that shows a known
bug names the checks that it makes fail in `known_gaps`.

A script can also run against a testnet that is already up, from another
`nix develop` shell:

```sh
python3 scripts/testing-sidecar/runner.py run nickel/scripts/objectdiffusion-termination.ncl
```

## Interactive use

```sh
python3 scripts/testing-sidecar/runner.py repl
```

```
kosmos> nodes
kosmos> stop pool1 as stopped
kosmos> config pool1 Configuration.Peras.PerasEnabled=false
kosmos> start pool1 as restart
kosmos> events pool1 Forge.Loop.ForgedBlock restart
kosmos> expect {"on": "pool1", "since": "restart", "absent": {"ns": "Peras.Cert.Inclusion.RulesDecision"}}
kosmos> topology relay1 localRoots.0.hotValency=0 as t2
```

`help` lists the commands. If a script fails between `partition` and `heal` on a
testnet that stays up, `heal` here undoes the partition. One expectation can also be evaluated against the
logs without a running testnet:

```sh
python3 scripts/testing-sidecar/runner.py check '{"on": "pool2", "present": {"ns": "Forge.Loop.ForgedBlock"}}'
```

## Writing a script

Scripts live in `nickel/scripts/` and follow `nickel/schemas/script.ncl`, which
documents every field. A script is a list of steps. Each step has one action:

| Action | Effect |
|---|---|
| `stop`, `start`, `restart` | the node's process, through the process-compose API |
| `signal` | `HUP` (re-read topology), `STOP`/`CONT` (freeze/thaw), `TERM`, `KILL`. Nodes that are still frozen when the script ends are thawed |
| `set_config` | change the node's own `node-data/nodeN/configuration.yaml`, for its next start |
| `set_topology` | change the node's `topology.json`, then `SIGHUP` it |
| `partition`, `heal` | split the network into groups of nodes that cannot reach each other, and undo it. The scenario needs the peer targets of `nickel/scenarios/partition.ncl` |
| `wait` | seconds |
| `expect` | a query over the traces; the run FAILs if it does not hold |
| `assume` | the same, but the run is INCONCLUSIVE instead (for likely-but-random preconditions such as leader election) |
| `echo` | a message in the log |

`mark = "name"` on any step records when the step finished. Queries use marks
for their window: `since = "restart"`, `until = "t1+20"`, `since = "now-20"`.

A query selects nodes (`on`: a node, a list, `'all`, `{ except = [..] }`) and
has one assertion:

- `present` / `absent`: an event matching `{ ns, where, peer }`
- `count`: `{ event, min, max }` matching events
- `sequence`: events in this order
- `checks_pass`: `peras-trace-analyzer/check_peras_logs.py` has no FAIL or PENDING

`within` keeps re-evaluating for that many seconds. `bind = { block = "data.block" }`
captures a field of the first matched event (the last one with `bind_last = true`),
used later as `"${block}"`. In `where`, `"> 5"` and `"< -0.5"` compare numbers, and
anything else is a regular expression. One that starts with `<` or `>` is an error
if no number follows; write `"^<"` to match the character.

## Scripts

| Script | Scenario | Checks |
|---|---|---|
| `killswitch-cert-inclusion` | leader | M1.4 Annex 2, DoNotIncludeCert |
| `cert-inclusion` | leader | M1.4 Annex 2, IncludeCert |
| `objectdiffusion-termination` | vanilla | M1.4 Annex 1 |
| `killswitch` | vanilla | M1.4 kill switch on every node |
| `cooldown-recovery` | leader | After a cooldown, all pools resume voting in the same round |
| `minority-offline` | vanilla | Voting goes on when less than 23% of the stake is offline |
| `node-restart` | vanilla | A restarted node gets the certificates it missed, follows the same chain and votes again |
| `restart-in-cooldown` | vanilla | Known gap G4: a node that restarts in a cooldown, without peers, votes too early |
| `late-join` | vanilla | A node that joins late catches up with blocks and certificates, then votes |
| `epoch-boundary` | vanilla | Voting goes on across epoch boundaries, where the committee changes |
| `expired-cert` | leader | An expired certificate is not included: no node forges an invalid block |
| `killswitch-off` | leader | Peras comes back after the kill switch is turned off again |
| `hard-fork` | hard-fork | Voting starts after a hard fork into Dijkstra |
| `partition` | partition | After a partition, a boosted chain wins over a longer one |
