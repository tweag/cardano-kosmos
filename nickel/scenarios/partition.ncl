let { Scenario, count_dreps, mk_complete_links, .. } = import "../schemas/scenario.ncl"
in {
  name = "partition",
  description = "2 SPOs with 80% and 20% of the stake and a relay each, boost below k",
  topology = {
    magic = 42,
    nodes = [
      { name = "pool1",
        role = 'spo,
        stake = 80/100,
      },
      { name = "pool2",
        role = 'spo,
        stake = 20/100,
      },
      { name = "relay1",
        role = 'relay,
      },
      { name = "relay2",
        role = 'relay,
      },
    ],
    links = mk_complete_links nodes,
  },
  genesis = {
    max_lovelace_supply = 100000020000000,
    num_dreps = count_dreps topology.nodes,
    # In the other scenarios the boost (15) is larger than k, so that a single
    # certificate makes a block immutable. Here, as on mainnet, it only adds
    # weight, and a boosted chain competes with a longer one. k = 40 also
    # leaves time for the longer one to grow: nodes cannot forge on a chain
    # whose tip is more than 3k/f = 2400 slots (240 s) old.
    security_param_k = 40,
    # Longer than the partition lasts (it ends within 260 s). The nonce of the next epoch, and with it
    # the committee, would differ between the two sides of a partition.
    epoch_length_slots = 2700,
    peras_params = {
      cert_boost = 10,
      target_committee_size = 2,
    },
  },
  # Only connect to the peers of the topology file. With the default targets, a
  # node soon reconnects to peers that a partition took out of its topology.
  # (The target of known peers also limits those of the topology.)
  node_config = {
    Network = {
      DeadlineTargetNumberOfRootPeers = 0,
      DeadlineTargetNumberOfKnownPeers = 10,
      DeadlineTargetNumberOfEstablishedPeers = 0,
      DeadlineTargetNumberOfActivePeers = 0,
    },
  },
} | Scenario
