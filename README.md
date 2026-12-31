# Cardano Kosmos

This is a monorepository of Cardano libraries for the development of [Peras](https://github.com/tweag/cardano-peras/).

The `main` branch follows [cardano-node](https://github.com/IntersectMBO/cardano-node)'s `master`, never catching up with it like [Sisyphus](https://en.wikipedia.org/wiki/Sisyphus). More details about the organization are below.

To start working, you simply need

```
nix develop
./scripts/run-peras-testnet.sh
```

That will build all necessary dependencies and start the Peras testnet process-compose. If you want to use `buck2` for faster rebuilds, use `nix develop .#with-buck2`.

To reconfigure the testnet or scenario params, change `nickel/scenarios/<scenario>.ncl` or `nickel/testnet.ncl` and reconfigure before run:

```
./scripts/setup-testnet-env.sh
./scripts/run-peras-testnet.sh
```

To isolate `node1` manually run in another `nix develop`:

```
./scripts/isolate-node.sh 1
```

to reset:

```
./scripts/isolate-node.sh reset
```

## Logs and Dashboards

Running `./scripts/run-peras-testnet.sh` will spin up a log collector and
metrics dashboard for the testnet. These are available at:

- [Logs](http://0.0.0.0:9428/select/vmui/), available once the `victoria-logs`
  process comes up
- [Dashboards](http://localhost:3000/d/da93ce09-7b06-49e0-812e-2872192a9bcf/default),
  available once the `grafana` process comes up. You shouldn't need to log in,
  but if you do, the credentials are `cardano/cardano`.

## Validation scripts

After running the network it's possible to analyse traces for an unexpected events.
It can be done using two tools in the projects:
- `peras-trace-analyzer/check_peras_logs.py` - logs checker
- `peras-trace-analyzer/vizualize_peras.py` - events visualization mechanism

Logs checker:

```sh
./peras-trace-analyzer/check_peras_logs.py
```

Will run analysis and provide details on if traces are conformant to the expected
ones, all `FAIL` events are subject for the deeper investigation. See `--help` for
more options

The checks that must hold in every run, whatever happens to the network, are also
available on their own with `--safety`. They cover the uniqueness of votes and
certificates over all nodes, and evaluate the decisions of the nodes to vote and to
include certificates again (`replay.py`). The rules for that are tested against the
executable model of the specification, see `peras-trace-analyzer/spec-vectors`.

```sh
./peras-trace-analyzer/visualize_peras.py
```

Will generate a html document with the protocol visualization based on traces.
It supports a high level representation as well as details on the network protocol
messages for cert and vote diffusion.
See `--help` for the list of available options.

## Work organization

There are two options how the work can be done:

1. "Kosmos as devenv". The work happens in an external checkout, e.g. `packages: ../ouroboros-consensus/`.
2. Internally in this repository.

If your work happens in one package, you need to iterate fast, send PRs upstream, fetch from them constantly, etc., then option #1 works better.

Option #2 suits better for a long-term work across multiple packages. If the work happens in multuple packages, glueing components, there is no need to send changes upstream, etc. In this case sending patches upstream will require the usage of `dude` command and external forks `tweag/cardano-node`, `tweag/ouroboros-consensus`, etc. See section below.

## How to send patch upstream

If your work has landed into Kosmos, you can push the changes to the upstream fork:

```
dude upstream ouroboros-consensus <commit|range>...

git -C .git/dude/upstream/ouroboros-consensus push git@github.com:tweag/ouroboros-consensus.git HEAD:<branch-name-in-remote>
# or git@github.com:IntersectMBO/ouroboros-consensus.git if you have permissions

dude upstream --clean ouroboros-consensus
```

That will apply the changes relevant to `packages/ouroboros-consensus` on top of the upstream branch and push them to the remote repository `tweag/ouroboros-consensus:<branch-name-in-remote>`.

It's possible to open a PR from `tweag/ouroboros-consensus:<branch-name-in-remote>` to `IntersectMBO/ouroboros-consensus` now.

## How packages are organized in Kosmos

Kosmos's `main` branch obligations:
- Always contain the latest state of `IntersectMBO/ouroboros-consensus`'s `peras/the-big-pr`.
- Provide a working `cardano-node` binary that runs this version of consensus.
- Provide a working local testnet setup that runs this `cardano-node`.

All of this is achieved with the help of a tool called `dude` (`scripts/dude`, available as `dude` in `nix develop`) and a set of external forks under the `tweag`'s organization.
The remote repos are vendored into `packages/*` directory and we always have the source code in our tree.
This helps us to fix the state of constantly changing tree of cardano repositories. PRs are being merged, commits squashed, etc.

`dude status` will tell the current pins:

```
> dude status
cardano-api
  upstream:     git@github.com:tweag/cardano-api.git
  base:         0024a90d94db11818c03a02da412904f12e147f6
  last sync:    44235170ec 2026-10-15 git subrepo pull --branch=0024a90d94db11818c03a02da412904f12e147f6 --force packages/cardano-api
  carried:      yes
  new commits:  0
  total diff:   1 file changed, 1 insertion(+), 1 deletion(-)

...
```

To update a package to a new upstream revision while keeping our changes:

```
dude sync ouroboros-consensus <rev>
```

`dude sync` adds two commits:
1. `dude: reset packages/<pkg> to upstream <rev>`: the package becomes an exact copy of upstream, so this commit shows what changed upstream.
2. `dude: reapply downstream changes to packages/<pkg>`: our changes made in Kosmos, replayed on top one by one and folded into one commit, so this commit shows the whole downstream delta. Its message lists the original commits.

Changes upstream already has are dropped. On a conflict it stops: resolve it, `git add` the files and run `dude sync --continue` (or `--skip` to drop that change, `--abort` to undo the sync).

Merge such PRs with "Rebase and merge". See `dude help` for the other commands.

As you can notice, there is no tracking branch, such as `peras/kosmos` for example. Why not?
The current practice is that we rebase a lot to keep up with the current upstream packages.
This approach does not provide a stable tracking branch yet.
