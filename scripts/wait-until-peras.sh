#!/usr/bin/env bash

set -e
set +m
shopt -s lastpipe

timeout_seconds=$1

./scripts/run-peras-testnet.sh --no-tui > /dev/null 2>&1 &
testnet_pid=$!

cleanup() {
  echo "Stopping testnet and all child processes..."
  # Negative PID kills the entire process group
  kill -TERM -$testnet_pid 2>/dev/null || true

  process-compose down -p 3030 || true
}

elapsed=0
interval=10

logs_dir="devnet-env/logs"
result="The checks did not run: no $logs_dir."

# The checker exits with 0 only if nothing is FAIL or PENDING. A FAIL can be
# transient (e.g. a vote that is still on its way to some node), so it is only
# final if it is still there at the timeout.
while [ $elapsed -lt $timeout_seconds ]; do
  if [ -d $logs_dir ]; then
    if result=$(./peras-trace-analyzer/check_peras_logs.py --no-cooldown 2>&1); then
      echo "$result"
      echo "All checks passed!"
      cleanup
      exit 0
    fi
  fi

  if ! kill -0 $testnet_pid 2>/dev/null; then
    echo "$result"
    echo "The testnet has stopped unexpectedly."
    exit 1
  fi

  sleep $interval
  elapsed=$((elapsed + interval))
  echo "(${elapsed}s / ${timeout_seconds}s elapsed)"
done

echo "$result"
echo "The checks did not pass within ${timeout_seconds}s."
cleanup
exit 1
