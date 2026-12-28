# Voting goes on across epoch boundaries, where the stake distribution and the
# committee are replaced.
#
# An epoch is 720 slots, 8 rounds of 90 slots: epoch 1 starts with round 8 and
# epoch 2 with round 16. Every node gets a certificate for each round around
# both boundaries.
let { Script, .. } = import "../schemas/script.ncl" in
let CertOfRound = fun r => {
  ns = "ChainDB.PerasCertDbEvent.AddCert",
  where = { "data.cert" = "pcRoundNo = PerasRoundNo %{std.string.from_number r}," },
} in
{
  name = "epoch-boundary",
  description = "Every round around two epoch boundaries has a certificate",
  scenario = "vanilla",
  steps = [
    { echo = "Waiting for the first epoch boundary" },
    { expect = { on = 'all, within = 150, sequence = [6, 7, 8, 9, 10] |> std.array.map CertOfRound } },
    { echo = "Waiting for the second epoch boundary" },
    { expect = { on = 'all, within = 120, sequence = [14, 15, 16, 17, 18] |> std.array.map CertOfRound } },
    # Neither the voting nor the forging of blocks lacks an epoch context.
    { expect = { on = 'all, absent = {
        ns = "Peras.Vote.Forging.ViewError|Peras.Cert.Inclusion.(.*Error|PastHorizonException)|Forge.Loop.ForgedInvalidBlock",
    } } },
  ],
} | Script
