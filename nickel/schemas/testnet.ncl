let { Scenario, Genesis, .. } = import "./scenario.ncl"
in
let ProcessCompose = import "./process-compose.ncl"
in
let export = {
  cardano_binary_names = [
    "cardano-node",
    "cardano-node-chairman",
    "cardano-cli",
    "cardano-testnet",
    "cardano-tracer",
  ],

  # look cardano binaries in cabal's cache plan
  found_cardano_binaries =
    let cache_plan = import "../../dist-newstyle/cache/plan.json" in
      cache_plan."install-plan"
      |> std.array.fold_left (fun acc item =>
        if std.record.has_field "bin-file" item
          && item."component-name" == "exe:%{item."pkg-name"}"
          && std.array.elem item."pkg-name" cardano_binary_names
        then
          [{ field = std.string.replace "-" "_" item."pkg-name", value = item."bin-file" }] @ acc
        else acc
      ) [],

  CardanoBinaries =
    std.array.fold_left (fun acc b =>
      acc & { "%{b.field}" | String | default = b.value }
    ) {} found_cardano_binaries,

  mk_cardano_binaries_env = fun bins =>
    let mk_var_name = fun n => std.string.uppercase (std.string.replace "-" "_" n) in
    bins
      |> std.record.to_array
      |> std.array.map (fun cb => "%{mk_var_name cb.field}=%{cb.value}"),

  Severity = [| 'Debug, 'Info, 'Notice, 'Warning, 'Error |],
  Backend = [| '"Stdout HumanFormatColoured", 'EKGBackend, 'Forwarder |],
  Detail = [| 'DMinimal, 'DNormal, 'DExtended |],

  TraceOption = {
    severity | Severity,
    backends | Array Backend,
    detail | Detail | optional,
    maxFrequency | Number | optional,
  },

  InputParams = {
    directory | String,
    cardano_binaries | CardanoBinaries | default = {},
    cardano_binaries_env | Array String | default = mk_cardano_binaries_env cardano_binaries,
    ip | String | default = "127.0.0.1",
    node_ports_base | Number | default = 5000,
    victoria = {
      logs_port | Number | default = 9428,
      metrics_port | Number | default = 8428,
    },
    grafana = {
      port | Number | default = 3000,
    },
    prometheus = {
      address | String | default = "127.0.0.1",
      port | Number | default = 9090,
    },
    proxy | [| 'none, 'envoy { port | Number | default = 9091 } |] | default = 'none, 
    sidecar = {
      # SQLite database file, relative to the devnet directory.
      database | String | default = "sidecar.sqlite",
    },
    # TX canaries (scripts/canary.sh); defaults match ignite. Times in seconds.
    canary = {
      initial_delay | Number | default = 120,
      period | Number | default = 300,
      interval | Number | default = 270,
      jitter | Number | default = 60,
      lead | Number | default = 10,
      ttl | Number | default = 260,
      poll | Number | default = 0.2,
    },
    trace_options | { _ | TraceOption },
    testing | {
      # The script exported to JSON.
      script | String,
      # Stop the testnet when the script ends.
      exit_on_end | Bool | default = false,
    } | optional,
  },
  TestnetConfig = {
    nodes_arg | String,
    genesis | Genesis,
    testnet_magic | Number,
    ip | String,
    node_ports_base | Number,
    proxy | String,
    trace_options | { _ | TraceOption },
    cardano_tracer_config | { _ | Dyn },
    node_config | { _ | Dyn },
  },
}
in export
