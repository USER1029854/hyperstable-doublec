#!/bin/bash
# Re-runnable command log for the Hyperstable CDP FIND-1 verification.
# Pinned head: block 44,649,615 on HyperEVM (chainId 999).
set -euo pipefail
export PATH="$PATH:/root/.foundry/bin"
export RPC=https://rpc.hyperliquid.xyz/evm
LM=0x401E28035ECF5976Db0Fa5b657cbB12B160296Dc   # LiquidationManagerV2 (active)
BUF=0x35b2200Ca9F7298Ad3BE73Bd1cbfCc20c7886578  # LiquidationBuffer
PM=0x8ADf2532c86aB123228D75Eb9DA5085DC3eAf5b9   # PositionManager (ERC1967 proxy)
EK=${ETHERSCAN_API_KEY:?set ETHERSCAN_API_KEY}

# 1. the active liquidation manager is LM
cast call $PM "liquidationManager()(address)" --rpc-url $RPC

# 2. it holds DEPOSITOR (1) but not REDEEMER (2)
cast call $BUF "rolesOf(address)(uint256)" $LM --rpc-url $RPC
cast call $BUF "hasAllRoles(address,uint256)(bool)" $LM 2 --rpc-url $RPC

# 3. REDEEMER_ROLE was never granted to anyone: full-range RolesUpdated log query
#    topic0 = keccak("RolesUpdated(address,uint256)")
curl -sS "https://api.etherscan.io/v2/api?chainid=999&module=logs&action=getLogs&address=$BUF\
&topic0=0x715ad5ce61fc9595c7b415289d59cf203f23a94fa06f04af7e489a0a76e1fe26\
&fromBlock=3724675&toBlock=99999999&apikey=$EK" \
 | jq -r '.result[] | "block=\(.blockNumber) user=0x\(.topics[1][26:]) roles=\(.topics[2])"'

# 4. every live vault is armed (buffer.deposits > 0) and the debt figure
for i in $(seq 0 9); do
  echo "vault $i deposits=$(cast call $BUF 'deposits(uint8)(uint256)' $i --rpc-url $RPC)"
done

# 5. fetch verified sources (writes audit/evidence/deployment/<addr>/src)
./audit/fetch_src.sh $LM
./audit/fetch_src.sh $BUF

# 6. the fork PoC (16 tests, all passing)
cd poc && forge test -vv
