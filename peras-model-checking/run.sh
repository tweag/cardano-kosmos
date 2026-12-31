#!/usr/bin/env bash
# Run TLC on a configuration: ./run.sh cfg/smoke.cfg
#
# Downloads tla2tools.jar into .tools/ on first use. Extra arguments are
# passed to TLC, e.g.:
#   ./run.sh cfg/restart.cfg -simulate num=1000 -depth 100
set -euo pipefail
cd "$(dirname "$0")"

version=1.7.4
sha256=936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88
jar=.tools/tla2tools-$version.jar
if [ ! -f "$jar" ]; then
  mkdir -p .tools
  echo "downloading tla2tools.jar $version..." >&2
  curl -fsSL -o "$jar.tmp" \
    "https://github.com/tlaplus/tlaplus/releases/download/v$version/tla2tools.jar"
  echo "$sha256  $jar.tmp" | sha256sum --check --quiet
  mv "$jar.tmp" "$jar"
fi

cfg=${1:?usage: $0 CONFIG [TLC OPTIONS...]}
shift
exec java -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers auto \
  -config "$cfg" "$@" Peras.tla
