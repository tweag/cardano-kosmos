# A node that restarts in a cooldown, and does not get the certificates back
# before the next round, votes although it should still wait.
#
# This is gap G4 of docs/peras-verification-plan.md. The latest certificate seen
# is only kept in memory. Without one, VR-2A holds, as when Peras first starts, so
# the node can vote less than R rounds after a certificate it had seen.
#
# It takes a round that is a multiple of K = 12 rounds after the certificate on
# chain, here round 15 after round 3. Voting fails from round 13 on, so with R = 4
# no node may vote before round 16. The other nodes are frozen while pool8 starts:
# otherwise it has the certificates again within 0.1 s, and the restart would have
# to happen that close to the start of the round.
let { Script, .. } = import "../schemas/script.ncl" in
let others = ["pool4", "pool16", "pool32_1", "pool32_2", "relay1", "relay2"] in
let send = fun s => others |> std.array.map (fun n => { signal = { node = n, signal = s } }) in
let AddCert = fun round => {
  ns = "ChainDB.PerasCertDbEvent.AddCert",
  where = { "data.cert" = "pcRoundNo = PerasRoundNo %{round}," },
} in
let Decision = fun round decision => {
  ns = "Peras.Vote.Forging.RulesDecision",
  where = { "data.round" = "^%{round}$", "data.decision" = decision },
} in
{
  name = "restart-in-cooldown",
  description = "A pool that restarts in a cooldown without peers votes too early (known gap G4)",
  scenario = "vanilla",
  known_gaps = ["S3: votes heed the certificates seen before a restart"],
  steps = [
    { echo = "Waiting for the certificate of round 12" },
    { expect = { on = 'all, within = 180, present = AddCert "12" } },
    # Half of the stake: no quorum from round 13 on.
    { stop = "pool2", mark = "cooldown" },

    { expect = { on = "pool8", within = 40, present = Decision "14" "^NoVote" } },
    { assume = {
        on = "pool8",
        present = Decision "14" "^NoVote" & { where = { "data.view.latestCertOnChainRound" = "^3$" } },
    } },
    { expect = { on = "pool8", absent = AddCert "13" } },
  ]
  @ send 'STOP
  @ [
    { mark = "restart" },
    { restart = "pool8" },
    { assume = { on = "pool8", since = "restart", within = 20, present = Decision "15" "" } },
  ]
  @ send 'CONT
  @ [
    { mark = "thawed" },
    # The certificates did not arrive in time, which is the point of the freeze:
    # VR-2A is a constant only if the node knows no certificate.
    { assume = { on = "pool8", since = "restart", present = Decision "15" "VR2A := Bool True" } },
    # What the node does now. By the design it is NoVote: pool8 had seen the
    # certificate of round 12, and 12 + R > 15. If this fails, G4 may be fixed:
    # then expect "^NoVote" here, remove `known_gaps` and update the plan.
    { expect = { on = "pool8", since = "restart", present = Decision "15" "^Vote .*VR2A" } },

    # The network recovers from it.
    { start = "pool2" },
    { expect = { on = "pool8", since = "thawed", within = 30, present = AddCert "12" } },
    { expect = {
        on = 'all, since = "thawed", within = 200,
        present = { ns = "ChainDB.PerasCertDbEvent.AddCert",
                    where = { "data.cert" = "pcRoundNo = PerasRoundNo (1[5-9]|[2-9][0-9])," } },
    } },
  ],
} | Script
