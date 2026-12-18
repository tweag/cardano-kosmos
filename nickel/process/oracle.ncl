# An optional process that acts on the testnet once it has started.
#
# If the testnet was started with a script (run-peras-testnet.sh --script),
# it runs that script with testnet-dsl, logging to <directory>/logs/script.log
# and writing its report to <directory>/script-report.json. Otherwise it runs ./scripts/oracle.sh if it
# exists, for local work (the path is gitignored).
let { ProcessConfig, .. } = import "../schemas/process-compose.ncl" in
fun input =>
let oracle_path = "./scripts/oracle.sh" in
let script_path = "%{input.directory}/script.json" in
{
  command = m%"
    if [ -f "%{script_path}" ]; then
      set -o pipefail
      python3 testnet-dsl/kosmos_dsl.py --dir "%{input.directory}" run "%{script_path}" 2>&1 \
        | tee "%{input.directory}/logs/script.log"
    elif [ -f "%{oracle_path}" ]; then
      echo "Running oracle process %{oracle_path}"
      bash %{oracle_path}
    else
      echo "No oracle to run. You might want to consider adding one at %{oracle_path}."
    fi
  "%,
}
