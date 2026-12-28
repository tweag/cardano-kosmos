# A node that was offline while the others kept voting gets the certificates it
# missed, follows the same chain and votes again.
#
# Certificates are only kept in memory, while blocks are on disk: a restarted
# node starts from its own chain without knowing any boost (cardano-peras#343).
let { Script, .. } = import "../schemas/script.ncl" in
let AddCert = { ns = "ChainDB.PerasCertDbEvent.AddCert" } in
# Without the duplicates that a node gets from several peers.
let NewCert = AddCert & { where = { "data.result" = "^AddedPerasCertToDB$" } } in
{
  name = "node-restart",
  description = "A restarted pool gets the missed certificates and votes again",
  scenario = "vanilla",
  steps = [
    { echo = "Waiting for Peras to make certificates" },
    { expect = { on = 'all, within = 120, count = { event = NewCert, min = 2 } } },

    # pool8 holds 1/8 of the stake: the others still have a quorum.
    { stop = "pool8", mark = "stopped" },
    { wait = 20 },
    { expect = {
        on = "pool2", since = "stopped", within = 20,
        present = { ns = "Peras.Vote.Forging.ForgedVote" },
        bind = { missed = "data.round" },
    } },
    { expect = {
        on = "pool2", since = "stopped", within = 10,
        present = AddCert & { where = { "data.cert" = "pcRoundNo = PerasRoundNo ${missed}," } },
    } },
    { start = "pool8", mark = "restart" },

    { echo = "pool8 was offline in round ${missed}" },
    { expect = {
        on = "pool8", since = "restart", within = 40,
        present = AddCert & { where = { "data.cert" = "pcRoundNo = PerasRoundNo ${missed}," } },
    } },
    { expect = {
        on = "pool8", since = "restart", within = 40,
        present = { ns = "Peras.Vote.Forging.ForgedVote" },
        bind = { round = "data.round" },
    } },
    { echo = "pool8 votes again in round ${round}" },
    { expect = {
        on = 'all, since = "restart", within = 20,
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
