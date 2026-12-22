#!/usr/bin/env bash

set -e

if [ ! $CARDANO_CLI ]; then
  export CARDANO_CLI=$(cabal list-bin cardano-cli)
fi

scenarioArg="${1:-vanilla}"
scenarioFile="$scenarioArg"
if [ ! -f "$scenarioArg" ]; then
  scenarioFile="nickel/scenarios/$scenarioArg.ncl"
  if [ ! -f "$scenarioFile" ]; then
      echo "Unknown scenario '$scenarioArg': $scenarioFile does not exist." >&2
      usage
      exit 1
  fi
fi

DEVENV_PATH="$2"

# prepare pools.json and the Peras public keys file
json_output="{}"
public_keys_output="{}"

for pool_dir in "${DEVENV_PATH}"/pools-keys/pool*; do
  pool_name=$(basename "$pool_dir")
  pool_index=$(echo "$pool_name" | sed 's/[^0-9]//g')

  pool_id=$($CARDANO_CLI dijkstra stake-pool id --cold-verification-key-file "$pool_dir/cold.vkey" --output-hex | tr -d '[:space:]')

  # Generate a fresh BLS key pair for Peras voting, and extract the raw key
  # bytes from the text envelopes by stripping the CBOR byte-string header
  # (e.g. '5820' for the 32-byte signing key, '58c0' for the 192-byte
  # verification key).
  $CARDANO_CLI dijkstra node key-gen-BLS \
    --verification-key-file "$pool_dir/bls.vkey" \
    --signing-key-file "$pool_dir/bls.skey"
  private_key=$(jq -r '.cborHex' "$pool_dir/bls.skey" | sed 's/^58..//')
  public_key=$(jq -r '.cborHex' "$pool_dir/bls.vkey" | sed 's/^58..//')

  # Append the key-value pair to the JSON objects using jq
  if [ -n "$pool_id" ]; then
    json_output=$(echo "$json_output" | jq \
      --arg key "$pool_id" \
      --argjson idx "$pool_index" \
      --arg priv "$private_key" \
      '. + {($key): {"idx": $idx, "private_key": $priv}}')
    public_keys_output=$(echo "$public_keys_output" | jq \
      --arg key "$pool_id" \
      --argjson idx "$pool_index" \
      --arg pub "$public_key" \
      '. + {($key): {"idx": $idx, "public_key": $pub}}')
  fi
done

echo "$json_output" > "$DEVENV_PATH"/pools-map.json
echo "$public_keys_output" > "$DEVENV_PATH"/peras-public-keys.json

echo "(import \"nickel/redistribute-stakes.ncl\")
      (import \""$scenarioFile"\")
      (import \"$DEVENV_PATH/shelley-genesis.json\")
      (import \"$DEVENV_PATH/pools-map.json\")
      " | nickel export --format json
