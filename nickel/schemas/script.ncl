# Testnet scripts: a timeline of actions on a running testnet and of
# expectations on the traces its nodes write. They are interpreted by
# scripts/testing-sidecar.
#
# Nodes are named by their scenario name (`pool1`), their label (`spo1`,
# `relay1`) or their data directory (`node1`).
#
# Times are in seconds. A time reference is a mark name, optionally followed by
# an offset: "restart", "restart+20", "restart-30". "start" is the time the
# script started and "now" the time the expectation is evaluated.

# Steps have exactly one action, except a step that only sets a mark.
let actions = [
  "stop", "start", "restart", "signal", "set_config", "set_topology",
  "partition", "heal",
  "wait", "expect", "assume", "echo",
] in

let ExactlyOneAction = std.contract.custom (fun label step =>
  let present = actions |> std.array.filter (fun a => std.record.has_field a step) in
  let n = std.array.length present in
  if n == 1 || (n == 0 && std.record.has_field "mark" step) then
    'Ok step
  else if n == 0 then
    std.contract.blame_with_message
      "A step needs one of the actions %{std.string.join ", " actions}, or a mark."
      label
  else
    std.contract.blame_with_message
      "A step has one action, found: %{std.string.join ", " present}."
      label
) in

let export = {
  # What a trace event must look like to match.
  Event = {
    # Regular expression searched in the event namespace, e.g.
    # "Forge.Loop.ForgedBlock" or "^Peras\\.Cert\\.Remote\\.(Send|Receive)\\.Done$".
    ns | String | optional,
    # Regular expressions searched in fields of the event, by dotted path, e.g.
    # { "data.decision" = "^IncludeCert" }. Non-string values are matched on
    # their JSON rendering. "${var}" is replaced by a variable bound earlier.
    # "> 5" and "< -0.5" compare a number instead; a regular expression cannot
    # start with < or > (write "^<").
    where | { _ | String } | optional,
    # The event concerns the connection with this node.
    peer | String | optional,
  },

  Query = {
    # Which nodes the expectation is about: a node, a list of nodes, 'all
    # (the default), or { except = [..] }.
    on | Dyn | optional,
    # Whether the assertion must hold on each of the nodes (the default) or on
    # at least one of them.
    quantifier | [| 'each, 'any |] | optional,
    # Only consider the events in this window (time references, see above).
    since | String | optional,
    until | String | optional,
    # Keep re-evaluating for up to this many seconds until the assertion holds.
    # An assertion that can only be broken by new events (absent, a count with
    # a max) is evaluated at the end of the window instead.
    within | Number | optional,

    # The assertion, exactly one of:
    present | Event | optional,
    absent | Event | optional,
    count | { event | Event, min | Number | optional, max | Number | optional } | optional,
    # The events occur in this order (other events may come in between).
    sequence | Array Event | optional,
    # peras-trace-analyzer/check_peras_logs.py reports no FAIL and no PENDING,
    # apart from the checks it lists in `ignore`.
    checks_pass | { ignore | Array String | default = [] } | optional,

    # Bind variables to fields of the first matched event, e.g.
    # { block = "data.block" }, to use them later as "${block}".
    bind | { _ | String } | optional,
    # Bind them to the last matched event instead.
    bind_last | Bool | optional,
  },

  Step = std.contract.Sequence [
    {
      # Records the time at which the action finished under this name.
      mark | String | optional,

      stop | String | optional,
      start | String | optional,
      restart | String | optional,
      # Sends a signal to the node process. HUP makes cardano-node re-read its
      # topology file; STOP and CONT freeze and thaw it.
      signal | { node | String, signal | [| 'HUP, 'STOP, 'CONT, 'TERM, 'KILL |] } | optional,
      # Changes fields of the node's configuration file (dotted paths), e.g.
      # { "Configuration.Peras.PerasEnabled" = false }. Takes effect when the
      # node next starts.
      set_config | { node | String, set | { _ | Dyn } } | optional,
      # Changes fields of the node's topology file (dotted paths, numbers index
      # arrays), e.g. { "localRoots.0.hotValency" = 0 }, then sends it SIGHUP
      # unless `reload = false`.
      set_topology | { node | String, set | { _ | Dyn }, reload | Bool | default = true } | optional,
      # Splits the network into groups of nodes that cannot reach each other,
      # by changing the topology of every node. Each node is in one group,
      # e.g. [["pool1", "relay1"], { except = ["pool1", "relay1"] }]. The
      # scenario needs the peer targets of nickel/scenarios/partition.ncl:
      # otherwise the nodes reconnect after about 30 s. Takes 22 s, until votes
      # and certificates have stopped crossing.
      partition | Array Dyn | optional,
      # Undoes the partition.
      heal | Bool | optional,
      wait | Number | optional,
      # The run fails if the query does not hold.
      expect | Query | optional,
      # The run is inconclusive (not failed) if the query does not hold: for
      # preconditions that are likely but not certain, e.g. leader election.
      assume | Query | optional,
      echo | String | optional,
    },
    ExactlyOneAction,
  ],

  Script = {
    name | String,
    description | String,
    # The scenario the script is written for.
    scenario | String,
    # Safety checks (full names, see check_peras_logs.py --safety) that this script
    # makes fail on purpose, to show a known bug. They do not fail the run.
    known_gaps | Array String | default = [],
    steps | Array Step,
  },
}
in export
