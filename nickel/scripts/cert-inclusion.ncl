# M1.4 Annex 2, IncludeCert case: during a cooldown, the forger of a block
# includes the latest certificate it has seen, and only once.
#
# pool1 holds 85% of the stake. Stopping it breaks the quorum, so the network
# enters cooldown. Which node includes the certificate depends on who forges
# first: a 5% pool during the outage, or pool1 once it is back. Either way,
# the certificate is then on chain and is not included again.
let { Script, .. } = import "../schemas/script.ncl" in
let IncludeCert = {
  ns = "Peras.Cert.Inclusion.RulesDecision",
  where = { "data.decision" = "^IncludeCert" },
} in
{
  name = "cert-inclusion",
  description = "During a cooldown a forger includes the latest certificate, which all nodes adopt",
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
    { start = "pool1", mark = "restart" },

    { expect = {
        quantifier = 'any, since = "stopped", within = 150,
        present = IncludeCert,
        bind = { slot = "data.slot", round = "data.round" },
    } },
    { echo = "A certificate was included in the block of slot ${slot} (round ${round})" },
    { expect = {
        # Every node makes the block immutable. (The chain selection traces
        # only name the new tip, not every block a fork switch brings in.)
        on = 'all, within = 90,
        present = { ns = "ChainDB.CopyToImmutableDBEvent.CopiedBlockToImmutableDB",
                    where = { "data.slot.slot" = "^${slot}$" } },
    } },
    # Once it is on chain, pool1 does not include that certificate again.
    { assume = {
        on = "pool1", since = "restart", within = 120,
        present = { ns = "Peras.Cert.Inclusion.RulesDecision",
                    where = { "data.decision" = "LatestCertSeenIsNewerThanLatestCertOnChain" } },
    } },
  ],
} | Script
