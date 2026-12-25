let { Scenario, count_dreps, mk_complete_links, .. } = import "../schemas/scenario.ncl"
in {
  name = "isolated-latency",
  description = "6 SPOs, 2 relays, node 1 isolated, latency injected between nodes 2 to 6",
  topology = {
    magic = 42,
    nodes = [
      { name = "pool1",
        role = 'spo,
      },
      { name = "pool2",
        role = 'spo,
      },
      { name = "pool3",
        role = 'spo,
      },
      { name = "pool4",
        role = 'spo,
      },
      { name = "pool5",
        role = 'spo,
      },
      { name = "pool6",
        role = 'spo,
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
    # See nickel/scenarios/leader.ncl: with k = 5, Peras falls into a
    # cooldown on its own in ~3% of rounds.
    security_param_k = 10,
    epoch_length_slots = 720,
  },
  # TODO: nothing applies the faults yet. scripts/isolate-node.sh isolates a
  # node by hand, with proxy = 'envoy in nickel/testnet.ncl.
  faults = [
    'isolate [1],
    'latency {
      nodes = [2, 3, 4, 5, 6],
      direction = 'both,
      latency_ms = 200,
      jitter_ms = 50,
    },
  ],
} | Scenario

