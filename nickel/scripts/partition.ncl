# After a partition, all nodes choose the chain with a boosted block, even
# though the other one is longer.
#
# pool1 (80% of the stake) and relay1 are cut off from pool2 (20%) and relay2.
# pool1's side has a quorum, and a certificate boosts one of its blocks. Then
# pool1 stops, relay1 keeps its chain, and pool2 goes on until its own chain is
# longer than relay1's, but by less than the boost.
let { Script, .. } = import "../schemas/script.ncl" in
let AddCert = { ns = "ChainDB.PerasCertDbEvent.AddCert" } in
# Without the duplicates that a node gets from several peers.
let NewCert = AddCert & { where = { "data.result" = "^AddedPerasCertToDB$" } } in
# `block` is the name of a variable bound by an earlier step: Nickel turns
# "${%{block}}" into e.g. "${tip}", which the testing sidecar replaces by the
# block's hash when it runs the step.
let Immutable = fun block => {
  ns = "ChainDB.CopyToImmutableDBEvent.CopiedBlockToImmutableDB",
  where = { "data.slot.headerHash" = "^${%{block}}$" },
} in
{
  name = "partition",
  description = "After a partition, a shorter chain with a certificate wins over a longer one",
  scenario = "partition",
  steps = [
    { echo = "Waiting for Peras to make certificates" },
    { expect = { on = 'all, within = 120, count = { event = NewCert, min = 2 } } },
    { partition = [["pool1", "relay1"], ["pool2", "relay2"]], mark = "split" },

    # The chains split about 22 s before the partition is complete, so this
    # vote is for a block that pool2 does not have.
    { expect = {
        on = "pool1", since = "split", within = 20,
        present = { ns = "Peras.Vote.Forging.ForgedVote" },
        bind = { round = "data.round" },
    } },
    { expect = {
        on = "relay1", since = "split", within = 10,
        present = AddCert & { where = { "data.cert" = "pcRoundNo = PerasRoundNo ${round}," } },
    } },
    { stop = "pool1", mark = "stopped" },
    { wait = 3 },
    { expect = {
        on = "pool1", since = "split-20",
        present = { ns = "Forge.Loop.ForgedBlock" },
        bind = { height = "data.blockNo", tip = "data.block" }, bind_last = true,
    } },
    # pool2 makes a block every 10 s on average, so this may take too long:
    # past 240 s, no node could extend relay1's chain any more.
    { echo = "Waiting for pool2's chain to grow beyond block ${height}" },
    # That it makes blocks at all is certain, though.
    { expect = {
        on = "pool2", since = "split", until = "stopped+200",
        present = { ns = "Forge.Loop.ForgedBlock" },
    } },
    { assume = {
        on = "pool2", since = "split", until = "stopped+200",
        present = { ns = "Forge.Loop.ForgedBlock", where = { "data.blockNo" = "> ${height}" } },
        bind = { longer = "data.block" },
    } },
    # The partition held: pool2's side saw no certificate.
    { expect = { on = ["pool2", "relay2"], since = "split", absent = AddCert } },
    # Nodes reconnect at once, so mark the time before healing.
    { mark = "healing" },
    { heal = true },

    { expect = {
        on = ["pool2", "relay2"], since = "healing", within = 60,
        present = AddCert & { where = { "data.cert" = "pcRoundNo = PerasRoundNo ${round}," } },
    } },
    { expect = {
        on = ["pool2", "relay2"], since = "healing", within = 30,
        present = { ns = "ChainDB.AddBlockEvent.SwitchedToAFork" },
    } },
    { expect = { on = "relay1", since = "healing", absent = { ns = "ChainDB.AddBlockEvent.SwitchedToAFork" } } },

    # pool1 comes back, and its chain becomes immutable everywhere.
    { start = "pool1" },
    { expect = { on = 'all, since = "split", within = 180, present = Immutable "tip" } },
    { expect = { on = 'all, since = "split", absent = Immutable "longer" } },
  ],
} | Script
