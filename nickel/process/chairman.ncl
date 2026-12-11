let
  { ProcessConfig, .. } = import "../schemas/process-compose.ncl",
  { mkSocketPathArgs, .. } = import "../node-sockets.ncl",
in
fun input scenario =>
{
  command = "%{input.cardano_binaries.cardano_node_chairman} run --config %{input.directory}/configuration.yaml --timeout %{24 * 60 * 60} --require-progress 10" ++ " " ++ mkSocketPathArgs input.directory scenario.topology.num_of_nodes,
}
