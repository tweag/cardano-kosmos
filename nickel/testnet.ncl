let { InputParams, .. } = import "./schemas/testnet.ncl"
in
{
  directory = "devnet-env",
  node_ports_base = 5000,
  victoria = {
    logs_port = 9428,
    metrics_port = 8428,
  },
  grafana = {
    port = 3000,
  },
  prometheus = {
    port = 9090,
  },
  proxy = 'none,
#  proxy = 'envoy { port = 9091 },
  trace_options = {
    "" = {
      severity = 'Notice,
      detail = 'DNormal,
      backends = [ 'EKGBackend, 'Forwarder, '"Stdout HumanFormatColoured" ],
    },
    Peras = {
      severity = 'Debug,
      backends = [ 'EKGBackend, 'Forwarder ],
      detail = 'DNormal,
    },
    "ChainDB.PerasVoteDbEvent" = {
      severity = 'Debug,
      backends = [ 'EKGBackend, 'Forwarder ],
    },
    Startup = {
      severity = 'Info,
      backends = [ 'EKGBackend, 'Forwarder ],
    },
    # Leadership and forged blocks: read by scripts/sidecar.sh (AdoptedBlock)
    # and by the testing-sidecar scripts.
    "Forge.Loop" = {
      severity = 'Info,
      backends = [ 'EKGBackend, 'Forwarder ],
    },
    "ChainDB.PerasCertDbEvent" = {
      severity = 'Debug,
      backends = [ 'EKGBackend, 'Forwarder ],
    },
    "ChainDB.CopyToImmutableDBEvent.CopiedBlockToImmutableDB" = {
      severity = 'Debug,
      backends = [ 'Forwarder ],
      detail = 'DNormal,
    },
  },
} | InputParams
