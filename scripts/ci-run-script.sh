#!/usr/bin/env bash
#
# Runs one testing-sidecar script (nickel/scripts/<NAME>.ncl) on a fresh
# testnet, for CI. The testnet's logs and the script's report are kept in
# ci-results/<NAME>/ (to upload as an artifact), and the outcome is added to the
# GitHub step summary when there is one.
#
# Exit code: 0 on PASS and on INCONCLUSIVE (a precondition that is likely but
# random did not hold, e.g. a leader election; reported as a warning), 1
# otherwise.
#
# Usage: scripts/ci-run-script.sh NAME

set -u

name="${1:?usage: $0 NAME}"
script="nickel/scripts/$name.ncl"
devenv="devnet-env"
results="ci-results/$name"

if [ ! -f "$script" ]; then
    echo "No script $script" >&2
    exit 1
fi

./scripts/run-peras-testnet.sh --no-tui --script "$script"
code=$?

mkdir -p "$results"
cp -r "$devenv/logs" "$results/" 2>/dev/null
# cardano-tracer's node.json links are absolute, into $devenv, which the next
# script recreates. The files they point to are copied next to them.
find "$results" -type l -delete
# topologies.json lets `runner.py --dir ci-results/NAME check ...` query them.
cp "$devenv/script.json" "$devenv/script-report.json" "$devenv/process-compose.yaml" \
   "$devenv/topologies.json" "$results/" 2>/dev/null

case "$code" in
    0) outcome=PASS ;;
    1) outcome=FAIL ;;
    3) outcome=INCONCLUSIVE ;;
    *) outcome=ERROR ;;
esac
detail=""
if [ -f "$devenv/script-report.json" ]; then
    detail=$(jq -r '.detail' "$devenv/script-report.json")
fi

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
        echo "### \`$name\`: $outcome"
        [ -n "$detail" ] && printf '```\n%s\n```\n' "$detail"
        if [ -f "$devenv/logs/testing-sidecar.log" ]; then
            echo "<details><summary>Script log</summary>"
            echo
            printf '```\n%s\n```\n' "$(cat "$devenv/logs/testing-sidecar.log")"
            echo "</details>"
        fi
    } >> "$GITHUB_STEP_SUMMARY"
fi

case "$outcome" in
    PASS) exit 0 ;;
    INCONCLUSIVE)
        echo "::warning title=$name inconclusive::$(echo "$detail" | head -1)"
        exit 0
        ;;
    *)
        echo "::error title=$name $outcome::$(echo "$detail" | head -1)"
        exit 1
        ;;
esac
