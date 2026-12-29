#!/usr/bin/env bash
# Write ../spec_vectors.json, the results of the Agda model that the tests of
# ../rules.py compare with. Run it after scripts/vendor-peras-spec.sh.
#
# Needs a GHC with aeson, bytestring and containers. In the root of the repository:
#   nix shell --impure --expr 'with builtins.getFlake "nixpkgs"; legacyPackages.${builtins.currentSystem}.haskellPackages.ghcWithPackages (p: [ p.aeson ])' \
#     --command peras-trace-analyzer/spec-vectors/generate.sh
set -euo pipefail
cd "$(dirname "$0")"
spec=../../packages/ouroboros-consensus/ouroboros-consensus/test/consensus-test
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
ghc -v0 -O0 -i"$spec" -outputdir "$tmp" -o "$tmp/vectors" Main.hs
LC_ALL=C.UTF-8 "$tmp/vectors" > ../spec_vectors.json
wc -c ../spec_vectors.json
