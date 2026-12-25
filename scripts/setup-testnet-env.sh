#!/usr/bin/env bash

set -e

# CARDANO_BINARIES_DIR: use the binaries in this directory instead of building
# them.
if [ -n "${CARDANO_BINARIES_DIR:-}" ]; then
  echo "Using the cardano binaries in $CARDANO_BINARIES_DIR"
  CARDANO_CLI="$CARDANO_BINARIES_DIR/cardano-cli"
  CARDANO_TESTNET="$CARDANO_BINARIES_DIR/cardano-testnet"
  CARDANO_NODE_CHAIRMAN="$CARDANO_BINARIES_DIR/cardano-node-chairman"
  CARDANO_NODE="$CARDANO_BINARIES_DIR/cardano-node"
  CARDANO_TRACER="$CARDANO_BINARIES_DIR/cardano-tracer"
  for binary in "$CARDANO_CLI" "$CARDANO_TESTNET" "$CARDANO_NODE_CHAIRMAN" "$CARDANO_NODE" "$CARDANO_TRACER"; do
    if [ ! -x "$binary" ]; then
      echo "No executable $binary" >&2
      exit 1
    fi
  done
elif echo "Building cardano packages..." && command -v buck2 >/dev/null 2>&1; then
  CARDANO_CLI=$(buck2 build root//packages/cardano-cli/cardano-cli:cardano-cli-exe -m static --show-full-simple-output)
  CARDANO_TESTNET=$(buck2 build root//packages/cardano-node/cardano-testnet:cardano-testnet-exe -m static --show-full-simple-output)
  CARDANO_NODE_CHAIRMAN=$(buck2 build root//packages/cardano-node/cardano-node-chairman:cardano-node-chairman -m static --show-full-simple-output)
  CARDANO_NODE=$(buck2 build root//packages/cardano-node/cardano-node:cardano-node-exe -m static --show-full-simple-output)
  CARDANO_TRACER=$(buck2 build root//packages/cardano-node/cardano-tracer:cardano-tracer-exe -m static --show-full-simple-output)
else
  cabal build cardano-node-chairman cardano-testnet cardano-cli cardano-node cardano-tracer

  CARDANO_CLI=$(cabal list-bin cardano-cli:exe:cardano-cli)
  CARDANO_TESTNET=$(cabal list-bin cardano-testnet:exe:cardano-testnet)
  CARDANO_NODE=$(cabal list-bin cardano-node:exe:cardano-node)
  CARDANO_NODE_CHAIRMAN=$(cabal list-bin cardano-node-chairman:exe:cardano-node-chairman)
  CARDANO_TRACER=$(cabal list-bin cardano-tracer:exe:cardano-tracer)
fi

export CARDANO_CLI CARDANO_TESTNET CARDANO_NODE CARDANO_NODE_CHAIRMAN CARDANO_TRACER

DEVENV_PATH="${1:-devnet-env}"

echo "Setting up Peras devenv at ./${DEVENV_PATH}"

if [ -d "$DEVENV_PATH" ]; then
  echo "./${DEVENV_PATH} exists already, removing"
  rm -rf ${DEVENV_PATH}
fi

mkdir -p ${DEVENV_PATH}

scenarioArg="${2:-vanilla}"
scenarioFile="$scenarioArg"
if [ ! -f "$scenarioArg" ]; then
  scenarioFile="nickel/scenarios/$scenarioArg.ncl"
  if [ ! -f "$scenarioFile" ]; then
      echo "Unknown scenario '$scenarioArg': $scenarioFile does not exist." >&2
      exit 1
  fi
fi

echo "Using: $scenarioFile"

cardano_binaries='{
  "cardano_node": "'"$CARDANO_NODE"'",
  "cardano_cli": "'"$CARDANO_CLI"'",
  "cardano_testnet": "'"$CARDANO_TESTNET"'",
  "cardano_node_chairman": "'"$CARDANO_NODE_CHAIRMAN"'",
  "cardano_tracer": "'"$CARDANO_TRACER"'"
}'

echo $cardano_binaries > "$DEVENV_PATH/cardano_binaries.json"

testnet_config=$(echo '(import "nickel/mk-testnet-config.ncl") (import "'"$DEVENV_PATH/cardano_binaries.json"'") (import "nickel/testnet.ncl") (import "'"$scenarioFile"'")' | nickel export --format json)

trace_options=$(echo $testnet_config | jq -r '.trace_options')

# cardano-tracer setup
cardano_tracer_config=$(echo $testnet_config | jq -r '.cardano_tracer_config')
echo $cardano_tracer_config > "$DEVENV_PATH/cardano-tracer-config.json"
mkdir -p "$DEVENV_PATH/socket"

read -r \
  nodes_arg \
  testnet_magic \
  epoch_length_slots \
  slot_length_seconds \
  security_param_k \
  active_slot_coeff_f \
  num_dreps \
  max_lovelace_supply \
  start_directly_in_dijkstra \
  proxy_mode \
  ip \
  node_ports_base \
  peras_genesis \
  < <(echo $testnet_config | jq -r '[
    .nodes_arg,
    .testnet_magic,
    .genesis.epoch_length_slots,
    .genesis.slot_length_seconds,
    .genesis.security_param_k,
    .genesis.active_slot_coeff_f,
    .genesis.num_dreps,
    .genesis.max_lovelace_supply,
    .genesis.start_directly_in_dijkstra,
    
    .proxy,
    .ip,
    .node_ports_base,
    (.genesis.peras_params | tojson)
  ] | @tsv')

echo "Running cardano_testnet create-env"

"$CARDANO_TESTNET" create-env \
  --nodes="$nodes_arg" \
  --num-dreps="$num_dreps" \
  --max-lovelace-supply="$max_lovelace_supply" \
  --testnet-magic="$testnet_magic" \
  --epoch-length="$epoch_length_slots" \
  --slot-length="$slot_length_seconds" \
  --active-slots-coeff="$active_slot_coeff_f" \
  --output="$DEVENV_PATH"

# generated config files
shelleyGenesisFile="${DEVENV_PATH}/shelley-genesis.json"
byronGenesisFile="${DEVENV_PATH}/byron-genesis.json"
dijkstraGenesisFile="${DEVENV_PATH}/dijkstra-genesis.json"
configurationFile="${DEVENV_PATH}/configuration.yaml"

echo "Changing genesis params"

new_initial_funds=$(./scripts/redistribute-stakes.sh "$scenarioArg" "$DEVENV_PATH")

# cardano-testnet has no flag for the security parameter (it hardcodes k = 5)
jq ".securityParam = $security_param_k |
    .extraConfig.initialFunds = $new_initial_funds" $shelleyGenesisFile | sponge $shelleyGenesisFile

jq ".protocolConsts.k = $security_param_k" $byronGenesisFile | sponge $byronGenesisFile

jq --argjson peras "$peras_genesis" \
  '.perasCertBoost = $peras.cert_boost |
   .perasHealingFactor = $peras.healing_factor |
   .perasMinCandidateBlockAge = $peras.min_candidate_block_age_slots |
   .perasTargetCommitteeSize = $peras.target_committee_size |
   .perasQuorumThresholdSafetyMargin = $peras.quorum_threshold_safety_margin |
   .perasBootstrapRound = $peras.bootstrap_round' $dijkstraGenesisFile | sponge $dijkstraGenesisFile

echo "Changing configuration params"

if [ "$start_directly_in_dijkstra" = true ]; then
  jq ".Configuration.Testing.TestDijkstraHardForkAtEpoch = 0 |
      .Configuration.Testing.ExperimentalHardForksEnabled = true" $configurationFile | sponge $configurationFile
else
  # cardano-testnet writes TestDijkstraHardForkAtEpoch = 0 on its own.
  dijkstra_epoch=$(echo $testnet_config | jq '.genesis.dijkstra_hard_fork_epoch')
  jq --argjson epoch "$dijkstra_epoch" \
    'if $epoch == null then del(.Configuration.Testing.TestDijkstraHardForkAtEpoch)
     else .Configuration.Testing.TestDijkstraHardForkAtEpoch = $epoch end' \
    $configurationFile | sponge $configurationFile
fi

dijkstraGenesisHash=$($CARDANO_CLI hash genesis-file --genesis "$DEVENV_PATH/dijkstra-genesis.json")
shelleyGenesisHash=$($CARDANO_CLI hash genesis-file --genesis "$DEVENV_PATH/shelley-genesis.json")
# The Byron genesis changed too (protocolConsts.k), and its hash is the one of
# its canonical JSON.
byronGenesisHash=$($CARDANO_CLI byron genesis print-genesis-hash --genesis-json "$byronGenesisFile")

jq --argjson trace_options "$trace_options" \
  '.Configuration.HermodTracing.TraceOptions = $trace_options |
  .Configuration.Testing.DijkstraGenesisHash = "'$dijkstraGenesisHash'" |
  .Configuration.Protocol.ShelleyGenesisHash = "'$shelleyGenesisHash'" |
  .Configuration.Protocol.ByronGenesisHash = "'$byronGenesisHash'" |
  .Configuration.Peras.PerasEnabled = true |
  .Configuration.HermodTracing.TraceOptionForwarder = { queueSize: 512 }' $configurationFile | sponge $configurationFile

echo $testnet_config | jq '{ Configuration: .node_config }' > "$DEVENV_PATH/node-config-overrides.json"
jq -s '.[0] * .[1]' "$configurationFile" "$DEVENV_PATH/node-config-overrides.json" | sponge "$configurationFile"

num_of_nodes=$(find "$DEVENV_PATH/node-data/" -mindepth 1 -type d | wc -l)

# save the list of ports for later
node1Port=$(cat "$DEVENV_PATH/node-data/node1/port")
portsOfNodes=$(jq -r '['"$node1Port"'] + [.localRoots.[0].accessPoints[].port]' "$DEVENV_PATH/node-data/node1/topology.json")
echo $portsOfNodes > "$DEVENV_PATH/nodes-ports.json"

if [[ $proxy_mode == "envoy"* ]]; then
  use_proxy=true
else
  use_proxy=false
fi

# Apply the scenario's links in both modes; only the target port differs.
testnetTopology=$(echo '((import "nickel/mk-node-topologies.ncl") "'"$ip"'" (import "'"$scenarioFile"'") '"$use_proxy"' '"$node_ports_base"'  '"$portsOfNodes"')' | nickel export --format json)

for node_idx in $(seq 1 $num_of_nodes); do
  newTopology=$(echo $testnetTopology | jq '.node_topologies['"$((node_idx - 1))"']')
  echo $newTopology > "$DEVENV_PATH/node-data/node$node_idx/topology.json"
  # Each node gets its own configuration, so that a node can be reconfigured
  # alone. Genesis files stay in $DEVENV_PATH.
  jq 'walk(if type == "object" then with_entries(
        if (.key | endswith("GenesisFile")) then .value = "../../" + .value else . end)
      else . end)' "$configurationFile" > "$DEVENV_PATH/node-data/node$node_idx/configuration.yaml"
  mkdir -p "$DEVENV_PATH/logs/node$node_idx"
  mkdir -p "$DEVENV_PATH/socket/node$node_idx"
done

topologiesPath="$DEVENV_PATH/topologies.json"
echo $testnetTopology | jq '.nodes' > "$topologiesPath"

if [[ $proxy_mode == "envoy"* ]]; then
  envoyConfig=$(echo '((import "nickel/mk-envoy-config.ncl") "'"$DEVENV_PATH"'" "'"$ip"'" 9091 (import "'"$scenarioFile"'") (import "'"$topologiesPath"'"))' | nickel export --format json)

  echo $envoyConfig | jq '.main' > "$DEVENV_PATH/envoy.json"
  echo $envoyConfig | jq '.clusters' > "$DEVENV_PATH/cds.json"
  echo $envoyConfig | jq '.listeners' > "$DEVENV_PATH/lds.json"
fi

echo "Ready."
