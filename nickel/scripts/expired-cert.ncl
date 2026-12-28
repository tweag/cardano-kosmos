# A certificate that has expired is not included in blocks (CIP-140, block
# creation, rule 2), and voting still resumes.
#
# In a previous testnet run a node kept forging blocks with a stale
# certificate, and every other node rejected them.
#
# All pools are down for longer than a certificate stays valid, but not for
# longer than nodes can forecast the ledger state without blocks (3k/f = 600
# slots, 60 s). With k = 10, the certificate of round r is valid up to the end
# of round r + 4, i.e. for 45 s from the start of round r, and it is made after
# that start. The relays keep the latest certificate, and the restarted pools
# get it from them.
let { Script, .. } = import "../schemas/script.ncl" in
let pools = ["pool1", "pool2", "pool3", "pool4"] in
let AddCert = { ns = "ChainDB.PerasCertDbEvent.AddCert" } in
# Without the duplicates that a node gets from several peers.
let NewCert = AddCert & { where = { "data.result" = "^AddedPerasCertToDB$" } } in
{
  name = "expired-cert",
  description = "After an outage of all pools, the expired certificate is not included and voting resumes",
  scenario = "leader",
  steps =
    [
      { echo = "Waiting for Peras to make certificates" },
      { expect = { on = 'all, within = 120, count = { event = NewCert, min = 3 } } },
      { mark = "outage" },
    ]
    @ (pools |> std.array.map (fun n => { stop = n }))
    @ [ { wait = 45 }, { mark = "restart" } ]
    @ (pools |> std.array.map (fun n => { start = n }))
    @ [
      # The forger knows the certificate, and leaves it out because of its age.
      { expect = {
          on = pools, quantifier = 'any, since = "restart", within = 60,
          present = { ns = "Peras.Cert.Inclusion.RulesDecision",
                      where = { "data.decision" = "^DoNotIncludeCert .*LatestCertSeenIsNotExpired" } },
      } },
      # Nor was it included before, while still valid: then the forger would have
      # left it out for being on chain already. Voting resumes 12 rounds after
      # round r, at least 50 s after the restart, and makes certificates that
      # may be included.
      { expect = {
          on = pools, since = "restart", until = "restart+40",
          absent = { ns = "Peras.Cert.Inclusion.RulesDecision",
                     where = { "data.decision" = "^IncludeCert" } },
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
