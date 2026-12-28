# Turning the kill switch on for a pool that the quorum needs stops Peras, and
# turning it off again brings Peras back.
#
# pool1 holds 85% of the stake. Without its votes there is no quorum, so the
# network enters a cooldown, while pool1 keeps forging blocks.
let { Script, .. } = import "../schemas/script.ncl" in
let AddCert = { ns = "ChainDB.PerasCertDbEvent.AddCert" } in
# Without the duplicates that a node gets from several peers.
let NewCert = AddCert & { where = { "data.result" = "^AddedPerasCertToDB$" } } in
let set_peras = fun enabled =>
  { set_config = { node = "pool1", set = { "Configuration.Peras.PerasEnabled" = enabled } } } in
{
  name = "killswitch-off",
  description = "Certificates stop with the kill switch on pool1, and come back once it is off",
  scenario = "leader",
  steps = [
    { echo = "Waiting for Peras to make certificates" },
    { expect = { on = 'all, within = 120, count = { event = NewCert, min = 3 } } },

    set_peras false,
    { restart = "pool1", mark = "disabled" },
    # The round of the restart may still have got its certificate.
    { wait = 40 },
    { expect = { on = "pool1", since = "disabled", present = { ns = "Forge.Loop.AdoptedBlock" } } },
    { expect = { on = "pool1", since = "disabled", absent = { ns = "Peras.Vote.Forging.ForgedVote" } } },
    { expect = { on = 'all, since = "disabled+10", absent = AddCert } },

    set_peras true,
    { restart = "pool1", mark = "enabled" },
    { echo = "Waiting for the cooldown to end" },
    { expect = {
        on = "pool1", since = "enabled", within = 240,
        present = { ns = "Peras.Vote.Forging.ForgedVote" },
        bind = { round = "data.round" },
    } },
    { echo = "pool1 votes again in round ${round}" },
    { expect = {
        on = 'all, since = "enabled", within = 20,
        present = AddCert & { where = { "data.cert" = "pcRoundNo = PerasRoundNo ${round}," } },
    } },
  ],
} | Script
