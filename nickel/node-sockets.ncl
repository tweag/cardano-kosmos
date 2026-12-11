# Paths of the sockets of the testnet's nodes, relative to the testnet directory.
let export = {
  # Socket of the node with the (1-based) index `idx`.
  mkSocketPath | String -> Number -> String =
    fun dir idx => "%{dir}/socket/node%{std.string.from_number idx}/sock",

  # Sockets of the nodes 1..numOfNodes.
  mkSocketPaths | String -> Number -> Array String =
    fun dir numOfNodes =>
      std.array.range 1 (numOfNodes + 1)
      |> std.array.map (mkSocketPath dir),

  # `--socket-path` arguments for all the nodes 1..numOfNodes.
  mkSocketPathArgs | String -> Number -> String =
    fun dir numOfNodes =>
      mkSocketPaths dir numOfNodes
      |> std.array.map (fun path => "--socket-path %{path}")
      |> std.string.join " ",

  # Socket cardano-tracer accepts the nodes' connections at.
  mkTracerSocketPath | String -> String =
    fun dir => "%{dir}/socket/sock",
}
in export
