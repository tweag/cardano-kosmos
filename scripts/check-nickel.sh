#!/usr/bin/env bash
#
# Checks that every scenario and every testing-sidecar script evaluates, i.e.
# that it satisfies its schema, and that the scripts' scenarios exist. Takes
# seconds, needs no testnet.

set -u
cd "$(dirname "$0")/.." || exit 1

failed=0
for file in nickel/scenarios/*.ncl nickel/scripts/*.ncl; do
    # Evaluate all of it, rather than export it: a scenario's faults are enum
    # variants, which have no JSON form.
    expr="let v = import \"$file\" in std.deep_seq v (std.record.get_or \"scenario\" \"\" v)"
    if ! scenario=$(nickel export --format text <<<"$expr"); then
        echo "FAIL $file"
        failed=1
        continue
    fi
    if [[ "$file" == nickel/scripts/* ]]; then
        if [ ! -f "nickel/scenarios/$scenario.ncl" ]; then
            echo "FAIL $file: no scenario '$scenario' in nickel/scenarios/"
            failed=1
            continue
        fi
    fi
    echo "ok   $file"
done
exit "$failed"
