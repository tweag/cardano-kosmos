# Voting goes on while less than 23% of the stake is offline: a quorum needs
# 3/4 of the votes plus a safety margin of 2%.
#
# The pools that stop hold 18.75% of the stake. The ones left with a persistent
# seat (pool2, pool4 and pool16) hold 81.25%, so the quorum does not depend on
# the lottery for the non-persistent seat.
let { Script, .. } = import "../schemas/script.ncl" in
let offline = ["pool8", "pool32_1", "pool32_2"] in
let online = { except = offline } in
let AddCert = { ns = "ChainDB.PerasCertDbEvent.AddCert" } in
# Without the duplicates that a node gets from several peers.
let NewCert = AddCert & { where = { "data.result" = "^AddedPerasCertToDB$" } } in
{
  name = "minority-offline",
  description = "Certificates are made in every round with 18.75% of the stake offline",
  scenario = "vanilla",
  steps =
    [
      { echo = "Waiting for Peras to make certificates" },
      { expect = { on = 'all, within = 120, count = { event = NewCert, min = 2 } } },
    ]
    @ (offline |> std.array.map (fun n => { stop = n }))
    @ [
      { mark = "offline" },
      # 6 rounds of 9 s.
      { wait = 56 },
      # One decision per round, and voting in a round takes the certificate of
      # the previous one (VR-1A).
      { expect = {
          on = ["pool2", "pool4", "pool16"], since = "offline",
          count = { event = { ns = "Peras.Vote.Forging.RulesDecision", where = { "data.decision" = "^Vote .*VR1A" } }, min = 6 },
      } },
      { expect = {
          on = ["pool2", "pool4", "pool16"], since = "offline",
          absent = { ns = "Peras.Vote.Forging.RulesDecision", where = { "data.decision" = "^NoVote" } },
      } },
      { expect = { on = online, since = "now-12", present = AddCert } },
    ],
} | Script
