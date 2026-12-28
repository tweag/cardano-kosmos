# Voting starts after a hard fork into Dijkstra, the first era with Peras.
#
# The network starts in Conway and forks at epoch 1 (slot 720, 72 s). Rounds
# are counted from the start of Dijkstra, and voting starts in round 2 (18 s
# later).
let { Script, .. } = import "../schemas/script.ncl" in
let CertOfRound = fun r => {
  ns = "ChainDB.PerasCertDbEvent.AddCert",
  where = { "data.cert" = "pcRoundNo = PerasRoundNo %{std.string.from_number r}," },
} in
{
  name = "hard-fork",
  description = "No votes in Conway, and certificates from round 2 of Dijkstra on",
  scenario = "hard-fork",
  steps = [
    { echo = "Waiting for blocks in Conway" },
    { expect = { on = "pool2", within = 60, present = { ns = "Forge.Loop.AdoptedBlock" }, }, mark = "conway" },
    { wait = 30 },
    { expect = { on = 'all, absent = { ns = "Peras.Vote.Forging.ForgedVote|ChainDB.PerasCertDbEvent.AddCert" } } },
    { echo = "Waiting for the hard fork" },
    { expect = { on = 'all, within = 150, sequence = [2, 3, 4, 5] |> std.array.map CertOfRound } },
    { expect = { on = 'all, absent = { ns = "Peras.Vote.Forging.ViewError|Forge.Loop.ForgedInvalidBlock" } } },
  ],
} | Script
