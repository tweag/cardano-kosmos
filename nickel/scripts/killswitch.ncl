# M1.4 kill switch: with PerasEnabled = false on every node, there is no Peras
# activity at all.
#
# The nodes start with Peras enabled, so they are all restarted with the kill
# switch on before Peras gets going.
let { Script, .. } = import "../schemas/script.ncl" in
let nodes = ["pool2", "pool4", "pool8", "pool16", "pool32_1", "pool32_2", "relay1", "relay2"] in
{
  name = "killswitch",
  description = "With the kill switch on every node, no votes or certificates are made",
  scenario = "vanilla",
  steps =
    (nodes |> std.array.map (fun n =>
      { set_config = { node = n, set = { "Configuration.Peras.PerasEnabled" = false } } }))
    @ [ { mark = "restarting" } ]
    @ (nodes |> std.array.map (fun n => { restart = n }))
    @ [
      { mark = "disabled" },
      # Long enough for Peras to have voted with Peras enabled: voting starts
      # after the bootstrap cooldown, 12 rounds (216 s) with k = 10.
      { wait = 300 },
      { expect = { since = "disabled", absent = { ns = "Peras.Vote.Forging.ForgedVote" } } },
      { expect = { since = "disabled", absent = { ns = "ChainDB.PerasCertDbEvent.AddCert" } } },
      # Traced once, when the vote forging starts.
      { expect = { on = { except = ["relay1", "relay2"] }, since = "restarting",
                   present = { ns = "Peras.Vote.Forging.PerasNotEnabledByNode" } } },
      # Traced on each block the node forges.
      { expect = { on = { except = ["relay1", "relay2"] }, quantifier = 'any, since = "disabled",
                   present = { ns = "Peras.Cert.Inclusion.NotEnabledByNode" } } },
      { expect = { since = "disabled", absent = { ns = "Peras.Cert.Inclusion.RulesDecision" } } },
    ],
} | Script
