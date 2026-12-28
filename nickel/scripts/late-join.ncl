# A pool that joins once the others have been voting for a while catches up
# with the blocks and certificates, then votes too.
let { Script, .. } = import "../schemas/script.ncl" in
let AddCert = { ns = "ChainDB.PerasCertDbEvent.AddCert" } in
# Without the duplicates that a node gets from several peers.
let NewCert = AddCert & { where = { "data.result" = "^AddedPerasCertToDB$" } } in
{
  name = "late-join",
  description = "A pool that starts from an empty database catches up and votes",
  scenario = "vanilla",
  steps = [
    # Before the genesis start time, so pool8 has no blocks at all. It holds 1/8
    # of the stake: the others have a quorum without it.
    { stop = "pool8", mark = "stopped" },
    { echo = "Waiting for the other nodes to make certificates" },
    { expect = { on = { except = ["pool8"] }, within = 150, count = { event = NewCert, min = 6 } } },
    { expect = { on = "pool8", absent = AddCert } },

    # A certificate from before pool8 joins. Nodes keep certificates for 60 s
    # after their block becomes immutable.
    { expect = {
        on = "pool2", since = "now-12", within = 20,
        present = { ns = "Peras.Vote.Forging.ForgedVote" },
        bind = { earlier = "data.round" }, bind_last = true,
    } },
    { expect = {
        on = { except = ["pool8"] }, within = 10,
        present = AddCert & { where = { "data.cert" = "pcRoundNo = PerasRoundNo ${earlier}," } },
    } },

    { start = "pool8", mark = "joined" },
    { echo = "pool8 was not there in round ${earlier}" },
    { expect = {
        on = "pool8", since = "joined", within = 60,
        present = AddCert & { where = { "data.cert" = "pcRoundNo = PerasRoundNo ${earlier}," } },
    } },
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
    # The same chain: a block that becomes immutable on relay1 does so on every
    # node. Blocks take up to about 25 s to become immutable, so 30 s from now
    # they are ones made after pool8 voted.
    { mark = "voted" },
    { expect = {
        on = "relay1", since = "voted+30", within = 90,
        present = { ns = "ChainDB.CopyToImmutableDBEvent.CopiedBlockToImmutableDB" },
        bind = { block = "data.slot.headerHash" },
    } },
    { expect = {
        on = 'all, since = "voted", within = 60,
        present = { ns = "ChainDB.CopyToImmutableDBEvent.CopiedBlockToImmutableDB",
                    where = { "data.slot.headerHash" = "^${block}$" } },
    } },
  ],
} | Script
