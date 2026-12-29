#!/usr/bin/env bash
# Copy the executable Peras model into the tests of ouroboros-consensus.
#
#   scripts/vendor-peras-spec.sh PATH_TO_PERAS_DESIGN
#
# The model is written in Agda, in https://github.com/input-output-hk/peras-design,
# and translated to Haskell there (peras-simulation/src). The copies differ only in
# their module names and in what they import from outside of the model:
# Spec/Foreign.hs and Spec/Orphans.hs are written by hand and are not touched here.
set -euo pipefail

src=${1:?usage: $0 PATH_TO_PERAS_DESIGN}
cd "$(dirname "$0")/.."
dst=packages/ouroboros-consensus/ouroboros-consensus/test/consensus-test/Test/Consensus/Peras/Spec
spec=peras-simulation/src/Peras

if [ -n "$(git -C "$src" status --porcelain -- "$spec")" ]; then
  echo "$src has uncommitted changes in $spec" >&2
  exit 1
fi
commit=$(git -C "$src" log -1 --format=%H -- "$spec")

for module in Block Chain Crypto Numbering Util Conformance/Model Conformance/Params; do
  out=$dst/$(basename "$module").hs
  {
    echo "{-# OPTIONS_GHC -w #-}"
    echo "-- Copied from $spec/$module.hs of peras-design at"
    echo "-- $commit by scripts/vendor-peras-spec.sh. Do not edit."
    sed -E \
      -e 's/\bPeras\.(Conformance\.)?(Block|Chain|Crypto|Foreign|Model|Numbering|Orphans|Params|Util)\b/Test.Consensus.Peras.Spec.\2/g' \
      -e '/Data\.Default/d' \
      -e '/^-- FIXME: What are the actual values/,$d' \
      "$src/$spec/$module.hs"
  } > "$out"
done
echo "vendored $commit"
echo "Now run peras-trace-analyzer/spec-vectors/generate.sh"
