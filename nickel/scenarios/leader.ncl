let { Scenario, count_dreps, mk_complete_links, .. } = import "../schemas/scenario.ncl"
in {
  name = "leader",
  description = "3 SPOs, 2 relays, 1 SPO is a leader, no faults",
  topology = {
    magic = 42,
    nodes = [
      { name = "pool1",
        role = 'spo,
        stake = 997/1000,
      },
      { name = "pool2",
        role = 'spo,
        stake = 1/1000,
      },
      { name = "pool3",
        role = 'spo,
        stake = 1/1000,
      },
      { name = "pool4",
        role = 'spo,
        stake = 1/1000,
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
    peras = {
      perasMinCandidateBlockAge = 30,
      perasQuorumThresholdSafetyMargin = 0.02,
      perasTargetCommitteeSize = 4,
    },
  },
} | Scenario

