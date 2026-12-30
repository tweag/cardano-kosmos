#!/usr/bin/env bash
# Run TLC on a configuration: ./run.sh cfg/smoke.cfg
#
# Downloads tla2tools.jar into .tools/ on first use. Extra arguments are
# passed to TLC, e.g.:
#   ./run.sh cfg/restart.cfg -simulate -num 1000 -depth 100
set -euo pipefail
cd "$(dirname "$0")"

jar=.tools/tla2tools.jar
if [ ! -f "$jar" ]; then
  mkdir -p .tools
  echo "downloading tla2tools.jar..." >&2
  curl -sL -o "$jar" \
    https://github.com/tlaplus/tlaplus/releases/download/v1.8.0/tla2tools.jar
fi

cfg=${1:?usage: $0 CONFIG [TLC OPTIONS...]}
shift
exec java -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers auto \
  -config "$cfg" "$@" Peras.tla
