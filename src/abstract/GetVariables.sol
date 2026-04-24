// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Variables} from "./Variables.sol";

abstract contract GetVariables is Variables {
    function PIPS_DENOMINATOR() public pure returns (uint256) { return _PIPS_DENOMINATOR; }
    function PROTOCOL_WALLET() public view returns (address) { return protocolWallet; }
    function OPERATOR_WALLET() public view returns (address) { return operatorWallet; }
    function PENDING_OPERATOR() public view returns (address) { return pendingOperator; }
    function TOTAL_FEE_PIPS() public view returns (uint24) { return totalFeePips; }
    function TOTAL_SHARES() public view returns (uint256) { return totalShares; }
    function LP_SHARES() public view returns (uint256) { return lpShares; }
    function PROTOCOL_SHARES() public view returns (uint256) { return protocolShares; }
    function OPERATOR_SHARES() public view returns (uint256) { return operatorShares; }
    function HOOK_SHARES() public view returns (uint256) { return protocolShares + operatorShares; }
    function FEE_TOKEN(PoolId poolId) public view returns (Currency feeToken, bool isConfigured) {
        feeToken = poolFeeToken[poolId];
        isConfigured = isPoolFeeCurrencyConfiguredByPool[poolId];
    }
}
