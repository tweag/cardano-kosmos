let { ProcessConfig, .. } = import "../schemas/process-compose.ncl" in
fun input =>
let dir = input.directory in
{
  command = m%"
    set -o pipefail
    python3 scripts/testing-sidecar/runner.py --dir "%{dir}" run "%{input.testing.script}" 2>&1 \
      | tee "%{dir}/logs/testing-sidecar.log"
  "%,
  availability = {
    restart = 'no,
    exit_on_end = input.testing.exit_on_end,
  },
}
