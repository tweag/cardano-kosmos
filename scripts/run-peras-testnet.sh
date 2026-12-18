#!/usr/bin/env bash

set -e

usage() {
    echo "Usage: $0 [--no-tui] [--script SCRIPT] [SCENARIO]" >&2
    echo "  SCENARIO defaults to the script's scenario, or to 'vanilla'." >&2
    echo "  --script runs a testnet-dsl script (e.g. nickel/scripts/*.ncl) once the" >&2
    echo "  testnet is up. With --no-tui, the testnet stops when the script ends and" >&2
    echo "  the exit code is the script's (0 PASS, 1 FAIL, 2 ERROR, 3 INCONCLUSIVE)." >&2
    echo "Available scenarios:" >&2
    for f in nickel/scenarios/*.ncl; do
        [ -e "$f" ] && echo "  $(basename "$f" .ncl)" >&2
    done
    echo "Available scripts:" >&2
    for f in nickel/scripts/*.ncl; do
        [ -e "$f" ] && echo "  $f" >&2
    done
}

DEVENV_PATH="devnet-env"
# run process-compose with tui by default
PC_DISABLE_TUI=false

runTestnet() {
    scriptFile=""
    scenarioArg=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --no-tui)
                # otherwise in detached mode
                PC_DISABLE_TUI=true
                ;;
            --script)
                scriptFile="${2:?--script needs a file}"
                shift
                ;;
            *)
                scenarioArg="$1"
                ;;
        esac
        shift
    done

    scriptJson=""
    if [ -n "$scriptFile" ]; then
        # Export the script first, so that a broken one fails before the build.
        scriptJson=$(nickel export --format json "$scriptFile")
        scriptScenario=$(echo "$scriptJson" | jq -r '.scenario')
        if [ -z "$scenarioArg" ]; then
            scenarioArg="$scriptScenario"
        elif [ "$(basename "$scenarioArg" .ncl)" != "$scriptScenario" ]; then
            echo "Script $scriptFile is written for scenario '$scriptScenario', not '$scenarioArg'." >&2
            exit 1
        fi
    fi

    scenarioArg="${scenarioArg:-vanilla}"
    scenarioFile="$scenarioArg"
    if [ ! -f "$scenarioArg" ]; then
      scenarioFile="nickel/scenarios/$scenarioArg.ncl"
      if [ ! -f "$scenarioFile" ]; then
          echo "Unknown scenario '$scenarioArg': $scenarioFile does not exist." >&2
          usage
          exit 1
      fi
    fi

    echo "Setting up: $DEVENV_PATH"
    if [ -d "$DEVENV_PATH" ]; then
      echo "./$DEVENV_PATH exists, removing"
      rm -rf "$DEVENV_PATH"
    fi
    
    bash ./scripts/setup-testnet-env.sh "$DEVENV_PATH" "$scenarioArg"

    # The oracle process runs the script (nickel/process/oracle.ncl).
    exitOnScriptEnd=""
    if [ -n "$scriptJson" ]; then
        echo "$scriptJson" > "$DEVENV_PATH/script.json"
        echo "Script: $scriptFile"
        if [ "$PC_DISABLE_TUI" = true ]; then
            exitOnScriptEnd='& { processes.oracle.availability.exit_on_end = true }'
        fi
    fi

    echo "Running: $scenarioFile"
    export PC_DISABLE_TUI

    pathOutput="$DEVENV_PATH/process-compose.yaml"

    poolsMapPath="$DEVENV_PATH/pools-map.json"
    output=$(echo '(import "nickel/mk-process-compose.ncl") (import "nickel/testnet.ncl") (import "'"$DEVENV_PATH/cardano_binaries.json"'") (import "'"$scenarioFile"'") (import "'"$DEVENV_PATH/topologies.json"'") (import "'"$poolsMapPath"'") "'"$poolsMapPath"'" '"$exitOnScriptEnd" | nickel export --format yaml)
    echo "$output" > "$DEVENV_PATH/process-compose.yaml"

    if [ -z "$exitOnScriptEnd" ]; then
        exec process-compose up \
            -f "$DEVENV_PATH"/process-compose.yaml \
            -p 3030 \
            -L "$DEVENV_PATH"/logs/process-compose.log 2>/dev/null
    fi

    process-compose up \
        -f "$DEVENV_PATH"/process-compose.yaml \
        -p 3030 \
        -L "$DEVENV_PATH"/logs/process-compose.log 2>/dev/null || true
    reportFile="$DEVENV_PATH/script-report.json"
    if [ ! -f "$reportFile" ]; then
        echo "The script left no report at $reportFile." >&2
        exit 2
    fi
    outcome=$(jq -r '.outcome' "$reportFile")
    echo "$outcome $(jq -r '.detail' "$reportFile")"
    case "$outcome" in
        PASS) exit 0 ;;
        FAIL) exit 1 ;;
        INCONCLUSIVE) exit 3 ;;
        *) exit 2 ;;
    esac
}

case "${1:-}" in
    -h | --help)
        usage
        exit 0
        ;;
    *)
        runTestnet "$@"
        ;;
esac
