// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";

abstract contract Errors {
    error InvalidRecipient();
    error InvalidFeeShares(uint256 totalShares, uint256 lpShares, uint256 protocolShares, uint256 operatorShares);
    error InvalidTotalFee(uint24 totalFeePips);
    error TotalFeePipsMismatch(uint24 totalFeePips, uint256 totalShares);
    error PoolFeeCurrencyNotConfigured(PoolId poolId);
    error InvalidPoolFeeCurrency(PoolId poolId, Currency configuredFeeCurrency, Currency currency0, Currency currency1);
    error Unauthorized();
    error UnauthorizedPendingOperator();
}
