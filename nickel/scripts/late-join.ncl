# A pool that joins once the others have been voting for a while catches up
# with the blocks and certificates, then votes too.
let { Script, .. } = import "../schemas/script.ncl" in
let AddCert = { ns = "ChainDB.PerasCertDbEvent.AddCert" } in
{
  name = "late-join",
  description = "A pool that starts from an empty database catches up and votes",
  scenario = "vanilla",
  steps = [
    # Before the genesis start time, so pool8 has no blocks at all. It holds 1/8
    # of the stake: the others have a quorum without it.
    { stop = "pool8", mark = "stopped" },
    { echo = "Waiting for the other nodes to make certificates" },
    { expect = { on = { except = ["pool8"] }, within = 150, count = { event = AddCert, min = 6 } } },
    { expect = { on = "pool8", absent = AddCert } },

    { start = "pool8", mark = "joined" },
    { expect = {
        on = "pool8", since = "joined", within = 60,
        present = { ns = "Peras.Vote.Forging.ForgedVote" },
        bind = { round = "data.round" },
    } },
    { echo = "pool8 votes in round ${round}" },
    { expect = {
        on = 'all, since = "joined", within = 20,
        present = AddCert & { where = { "data.cert" = "pcRoundNo = PerasRoundNo ${round}," } },
    } },
    # The same chain: a block pool2 forges from now on becomes immutable on
    # every node.
    { mark = "voted" },
    { expect = {
        on = "pool2", since = "voted", within = 60,
        present = { ns = "Forge.Loop.AdoptedBlock" },
        bind = { block = "data.blockHash" },
    } },
    { expect = {
        on = 'all, since = "voted", within = 60,
        present = { ns = "ChainDB.CopyToImmutableDBEvent.CopiedBlockToImmutableDB",
                    where = { "data.slot.headerHash" = "^${block}$" } },
    } },
  ],
} | Script
