// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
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
    mapping(PoolId poolId => Currency feeCurrency) internal poolFeeToken;
    mapping(PoolId poolId => bool isConfigured) internal isPoolFeeCurrencyConfiguredByPool;
    mapping(PoolId poolId => bool isRegistered) internal isPoolRegisteredByPool;
    mapping(PoolId poolId => mapping(uint256 currencyId => uint256 amount)) internal protocolFeesAccruedByPool;
    mapping(PoolId poolId => mapping(uint256 currencyId => uint256 amount)) internal operatorFeesAccruedByPool;
    struct Pairs {
        Currency currency0;
        Currency currency1;
    }
    mapping(PoolId poolId => Pairs pairs) internal pairsByPool;
}
