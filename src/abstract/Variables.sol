// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";

abstract contract Variables {
    uint256 internal constant _PIPS_DENOMINATOR = 1_000_000;

    address internal protocolWallet;
    address internal operatorWallet;
    address internal pendingOperator;

    uint24 internal totalFeePips;
    uint256 internal totalShares;
    uint256 internal lpShares;
    uint256 internal protocolShares;
    uint256 internal operatorShares;
    // The hook fee is always charged on the swap's unspecified currency, so fees can accrue
    // in either pool currency depending on the swap. Both are keyed by currency id below.
    mapping(PoolId poolId => mapping(uint256 currencyId => uint256 amount)) internal protocolFeesAccruedByPool;
    mapping(PoolId poolId => mapping(uint256 currencyId => uint256 amount)) internal operatorFeesAccruedByPool;
}
