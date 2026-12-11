let { substringEnd, .. } = import "./prelude.ncl" in
let { filter, map, fold_left, length, flatten, map_with_index, .. } = std.array in
let { Scenario, Node, .. } = import "./schemas/scenario.ncl" in
let { InputParams, TestnetConfig, .. } = import "./schemas/testnet.ncl" in
let InitialFunds = { data | { _ | Number } } in
let
  mkPoolsFunds = fun fundsPerPool pools extraConfig =>
    let delegators =
      std.record.fields extraConfig.initialFunds.data
      |> filter (fun key => std.string.length key == 114) # base address: 1 + 28 + 28 bytes, hex-encoded
      |> map (fun hex =>
        let stakeCredHash = substringEnd 56 hex in # the last 56 symbols is stake credential hash
        let poolId = extraConfig.stakeCredentials.data."%{stakeCredHash}" in
        {
          baseAddressHex = hex,
          poolIndex = "%{std.string.from_number pools."%{poolId}".idx}",
        })
    in
    # cardano-testnet creates at least 3 stake delegators and assigns them to
    # pools round-robin, so a pool may own several delegator addresses. Split
    # the pool's funds between them, otherwise the pool's stake is multiplied.
    let delegatorsPerPool =
      delegators
      |> fold_left (fun acc d =>
        std.record.update d.poolIndex ((std.record.get_or d.poolIndex 0 acc) + 1) acc
      ) {}
    in
    delegators
    |> fold_left (fun acc d => acc & {
      "%{d.baseAddressHex}" | force =
        std.number.floor
          ((std.record.get d.poolIndex fundsPerPool)
            / (std.record.get d.poolIndex delegatorsPerPool)),
    }) {}
in
let
  mkFundsPerPool = fun availableFunds nodes =>
    nodes
    |> filter (fun n => n.role == 'spo)
    |> map_with_index (fun i n =>
        {
          field = "%{i + 1}",
          value = std.number.floor (availableFunds * n.stake),
        }
      )
    |> std.record.from_array,
in
let
  redistributeStakes = fun input =>
    let extraConfig = input.genesis.extraConfig in
    let initialFunds = extraConfig.initialFunds in
    let totalInitialFundsSupply = fold_left (fun acc p => acc + p.value) 0 (std.record.to_array initialFunds.data) in
    let halfOfTotal = totalInitialFundsSupply / 2 in
    let fundsPerPool = mkFundsPerPool halfOfTotal input.nodes in
    let poolsFunds = mkPoolsFunds fundsPerPool input.pools extraConfig in
    { data = initialFunds.data & poolsFunds }
in
let
  mkInitialFunds | Scenario -> Dyn -> Dyn -> InitialFunds =
    fun s shelleyGenesis poolsMap =>
      redistributeStakes {
        nodes = s.topology.nodes,
        pools = poolsMap,
        genesis = shelleyGenesis,
      }
in mkInitialFunds 

