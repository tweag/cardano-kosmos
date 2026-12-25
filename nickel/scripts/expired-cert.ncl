# A certificate that has expired is not included in blocks (CIP-140, block
# creation, rule 2), and voting still resumes.
#
# In a previous testnet run a node kept forging blocks with a stale
# certificate, and every other node rejected them.
#
# All pools are down for longer than a certificate stays valid (4 rounds with
# k = 10, 36 s), but not for longer than nodes can forecast the ledger state
# without blocks (3k/f = 600 slots, 60 s). The relays keep the latest
# certificate, and the restarted pools get it from them.
let { Script, .. } = import "../schemas/script.ncl" in
let pools = ["pool1", "pool2", "pool3", "pool4"] in
let AddCert = { ns = "ChainDB.PerasCertDbEvent.AddCert" } in
{
  name = "expired-cert",
  description = "After an outage of all pools, the expired certificate is not included and voting resumes",
  scenario = "leader",
  steps =
    [
      { echo = "Waiting for Peras to make certificates" },
      { expect = { on = 'all, within = 120, count = { event = AddCert, min = 3 } } },
      { mark = "outage" },
    ]
    @ (pools |> std.array.map (fun n => { stop = n }))
    @ [ { wait = 42 }, { mark = "restart" } ]
    @ (pools |> std.array.map (fun n => { start = n }))
    @ [
      # The forger knows the certificate, and leaves it out because of its age.
      { expect = {
          on = pools, quantifier = 'any, since = "restart", within = 60,
          present = { ns = "Peras.Cert.Inclusion.RulesDecision",
                      where = { "data.decision" = "^DoNotIncludeCert .*LatestCertSeenIsNotExpired" } },
      } },
      { echo = "Waiting for the cooldown to end" },
      { expect = {
          on = pools, quantifier = 'any, since = "restart", within = 240,
          present = { ns = "Peras.Vote.Forging.ForgedVote" },
          bind = { round = "data.round" },
      } },
      { expect = {
          on = 'all, since = "restart", within = 20,
          present = AddCert & { where = { "data.cert" = "pcRoundNo = PerasRoundNo ${round}," } },
      } },
      { expect = { on = 'all, since = "outage", absent = { ns = "Forge.Loop.ForgedInvalidBlock" } } },
    ],
} | Script
