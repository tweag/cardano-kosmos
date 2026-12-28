# After a cooldown, all pools resume voting, in the same round (VR-2A, VR-2B).
#
# pool1 holds 85% of the stake. Stopping it breaks the quorum, so the network
# enters a cooldown. It ends a multiple of K rounds (12 with k = 10, 108 s)
# after the round of the latest certificate on chain.
let { Script, .. } = import "../schemas/script.ncl" in
let pools = ["pool1", "pool2", "pool3", "pool4"] in
let AddCert = { ns = "ChainDB.PerasCertDbEvent.AddCert" } in
# Without the duplicates that a node gets from several peers.
let NewCert = AddCert & { where = { "data.result" = "^AddedPerasCertToDB$" } } in
{
  name = "cooldown-recovery",
  description = "After a cooldown, all pools vote again in the same round and make a certificate",
  scenario = "leader",
  steps = [
    { echo = "Waiting for Peras to make certificates" },
    { expect = { on = 'all, within = 120, count = { event = NewCert, min = 3 } } },

    { stop = "pool1", mark = "stopped" },
    # Two rounds without a quorum.
    { wait = 20 },
    { start = "pool1", mark = "restart" },
    { expect = {
        on = pools, since = "stopped", within = 30,
        present = { ns = "Peras.Vote.Forging.RulesDecision", where = { "data.decision" = "^NoVote" } },
    } },

    { echo = "In a cooldown, waiting for it to end" },
    { expect = {
        on = pools, quantifier = 'any, since = "restart", within = 240,
        present = { ns = "Peras.Vote.Forging.RulesDecision", where = { "data.decision" = "^Vote .*VR2A" } },
        bind = { round = "data.round" },
    } },
    { echo = "Voting resumes in round ${round}" },
    { expect = {
        on = pools, since = "restart", within = 10,
        present = { ns = "Peras.Vote.Forging.RulesDecision",
                    where = { "data.decision" = "^Vote .*VR2A", "data.round" = "^${round}$" } },
    } },
    { expect = {
        on = 'all, since = "restart", within = 10,
        present = AddCert & { where = { "data.cert" = "pcRoundNo = PerasRoundNo ${round}," } },
    } },
    # From then on, pools vote through the normal path again.
    { expect = {
        on = pools, since = "now-10", within = 20,
        present = { ns = "Peras.Vote.Forging.RulesDecision", where = { "data.decision" = "^Vote .*VR1A" } },
    } },
  ],
} | Script
