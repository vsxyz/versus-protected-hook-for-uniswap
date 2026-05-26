// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";

abstract contract Events {
    event FeeSharesUpdated(
        uint256 totalShares, uint256 lpShares, uint256 protocolShares, uint256 operatorShares, uint24 lpFeePips
    );
    event TotalFeePipsUpdated(uint24 oldTotalFeePips, uint24 newTotalFeePips, uint24 lpFeePips);
    event PoolFeeCurrencyUpdated(PoolId indexed poolId, Currency indexed oldFeeCurrency, Currency indexed newFeeCurrency, bool wasConfigured);
    event ProtocolUpdated(address indexed oldProtocolWallet, address indexed newProtocolWallet);
    event OperatorTransferStarted(address indexed currentOperator, address indexed pendingOperator);
    event OperatorUpdated(address indexed oldOperator, address indexed newOperator);
    event ProtocolFeeAccrued(PoolId indexed poolId, Currency indexed currency, uint256 feeAmount, uint256 totalAccrued);
    event OperatorFeeAccrued(PoolId indexed poolId, Currency indexed currency, uint256 feeAmount, uint256 totalAccrued);
    event ProtocolFeesClaimed(PoolId indexed poolId, Currency indexed currency, address protocol, uint256 feeAmount);
    event OperatorFeesClaimed(PoolId indexed poolId, Currency indexed currency, address operator, uint256 feeAmount);
    event AddLiquidityObserved(
        address sender,
        address actualOwner,
        Currency currency0,
        Currency currency1,
        int128 amount0,
        int128 amount1,
        int256 liquidityDelta
    );
}
