# M1.4 Annex 2, DoNotIncludeCert case: a node whose kill switch is on does not
# include a certificate in the blocks it forges, even when the network is in
# cooldown and a certificate could be included.
#
# pool1 holds 85% of the stake. Stopping it breaks the quorum, so the network
# enters cooldown. It restarts with PerasEnabled = false and, with that much
# stake, very likely forges the next block.
let { Script, .. } = import "../schemas/script.ncl" in
{
  name = "killswitch-cert-inclusion",
  description = "A node with Peras disabled forges blocks without certificates during a cooldown",
  scenario = "leader",
  steps = [
    { echo = "Waiting for Peras to make certificates" },
    { expect = { checks_pass = { ignore = ["non-persistent voters change"] }, within = 420 } },
    # Voting only starts some rounds in (VR-2B), and the first certificate is
    # itself included on chain. Wait for a few rounds with certificates, so
    # that the cooldown below is the one caused by stopping pool1. If Peras
    # falls into a cooldown on its own, the run proves nothing: inconclusive.
    { assume = { on = 'all, within = 120,
                 count = {
                   # Without the duplicates that a node gets from several peers.
                   event = { ns = "ChainDB.PerasCertDbEvent.AddCert",
                             where = { "data.result" = "^AddedPerasCertToDB$" } },
                   min = 3,
                 } } },

    { stop = "pool1", mark = "stopped" },
    { wait = 30 },
    { set_config = { node = "pool1", set = { "Configuration.Peras.PerasEnabled" = false } } },
    { start = "pool1", mark = "restart" },

    # Leadership is random: if pool1 does not forge, the run is inconclusive.
    { assume = {
        on = "pool1", since = "restart", within = 60,
        present = { ns = "Forge.Loop.ForgedBlock" },
        bind = { block = "data.block" },
    } },
    { expect = {
        on = "pool1", since = "restart",
        sequence = [
          { ns = "Forge.Loop.NodeIsLeader" },
          { ns = "Peras.Cert.Inclusion.NotEnabledByNode" },
          { ns = "Forge.Loop.ForgedBlock", where = { "data.block" = "${block}" } },
        ],
    } },
    # With the kill switch, the node never evaluates the inclusion rules.
    { expect = { on = "pool1", since = "restart", absent = { ns = "Peras.Cert.Inclusion.RulesDecision" } } },
    { expect = {
        # Every node makes the block immutable. (The chain selection traces
        # only name the new tip, not every block a fork switch brings in.)
        on = 'all, within = 90,
        present = { ns = "ChainDB.CopyToImmutableDBEvent.CopiedBlockToImmutableDB",
                    where = { "data.slot.headerHash" = "^${block}$" } },
    } },
    # The nodes with Peras enabled still evaluate the inclusion rules. Whether
    # one of them includes the certificate depends on timing: the 5% pools
    # forge rarely, and the certificate expires after a few rounds.
    { expect = {
        on = ["pool2", "pool3", "pool4"], quantifier = 'any, since = "restart", within = 180,
        present = { ns = "Peras.Cert.Inclusion.RulesDecision" },
    } },
  ],
} | Script
