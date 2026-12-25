# A node that was offline while the others kept voting gets the certificates it
# missed, follows the same chain and votes again.
#
# Certificates are only kept in memory, while blocks are on disk: a restarted
# node starts from its own chain without knowing any boost (cardano-peras#343).
let { Script, .. } = import "../schemas/script.ncl" in
let AddCert = { ns = "ChainDB.PerasCertDbEvent.AddCert" } in
{
  name = "node-restart",
  description = "A restarted pool gets the missed certificates and votes again",
  scenario = "vanilla",
  steps = [
    { echo = "Waiting for Peras to make certificates" },
    { expect = { on = 'all, within = 120, count = { event = AddCert, min = 2 } } },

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
