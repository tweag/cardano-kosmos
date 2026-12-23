let { Scenario, count_dreps, mk_complete_links, .. } = import "../schemas/scenario.ncl"
in {
  name = "leader",
  description = "4 SPOs, 2 relays, pool1 holds 85% of the stake, no faults",
  topology = {
    magic = 42,
    nodes = [
      { name = "pool1",
        role = 'spo,
        stake = 85/100,
      },
      { name = "pool2",
        role = 'spo,
        stake = 5/100,
      },
      { name = "pool3",
        role = 'spo,
        stake = 5/100,
      },
      { name = "pool4",
        role = 'spo,
        stake = 5/100,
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
    # VR-3 votes for a block between L (min_candidate_block_age_slots) and
    # M = k/f slots old. With k = 5, M - L is 70 slots, which has no block in
    # ~3% of rounds, enough to put Peras in a cooldown on its own. k = 10
    # makes M - L 170 slots. The epoch must stay longer than 3k/f = 600.
    security_param_k = 10,
    epoch_length_slots = 720,
    peras_params = {
      target_committee_size = 4,
    },
  },
} | Scenario
