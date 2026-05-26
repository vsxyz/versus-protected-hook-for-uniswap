// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Utils} from "./Utils.sol";

abstract contract Operations is Utils {
    function _setPoolFeeCurrency(PoolId poolId, Currency feeCurrency) internal {
        Currency oldFeeCurrency;
        bool wasConfigured;
        (oldFeeCurrency, wasConfigured) = _poolFeeCurrencyConfig(poolId);
        if (isPoolRegisteredByPool[poolId]) {
            Pairs memory pairs = pairsByPool[poolId];
            if (!(pairs.currency0 == feeCurrency || pairs.currency1 == feeCurrency)) {
                revert InvalidPoolFeeCurrency(poolId, feeCurrency, pairs.currency0, pairs.currency1);
            }
        }
        poolFeeToken[poolId] = feeCurrency;
        isPoolFeeCurrencyConfiguredByPool[poolId] = true;

        emit PoolFeeCurrencyUpdated(poolId, oldFeeCurrency, feeCurrency, wasConfigured);
    }

    function _setProtocol(address newProtocolWallet) internal {
        if (newProtocolWallet == address(0)) revert InvalidRecipient();

        address oldProtocolWallet = protocolWallet;
        protocolWallet = newProtocolWallet;

        emit ProtocolUpdated(oldProtocolWallet, newProtocolWallet);
    }

    function _setOperator(address newOperator) internal {
        if (newOperator == address(0)) revert InvalidRecipient();

        pendingOperator = newOperator;

        emit OperatorTransferStarted(operatorWallet, newOperator);
    }

    function _acceptOperator() internal {
        address oldOperator = operatorWallet;
        address newOperator = pendingOperator;

        pendingOperator = address(0);
        operatorWallet = newOperator;

        emit OperatorUpdated(oldOperator, newOperator);
    }

    function _setTotalFeePips(uint24 newTotalFeePips) internal {
        if (newTotalFeePips >= _PIPS_DENOMINATOR) revert InvalidTotalFee(newTotalFeePips);
        // totalFeePips must use the same pips units as the sum of lp/protocol/operator shares.
        // Since totalShares is set first by `_setFeeShares`, enforce the invariant here.
        if (uint256(newTotalFeePips) != totalShares) revert TotalFeePipsMismatch(newTotalFeePips, totalShares);

        uint24 oldTotalFeePips = totalFeePips;
        totalFeePips = newTotalFeePips;

        emit TotalFeePipsUpdated(oldTotalFeePips, newTotalFeePips, adjustedLPFeePips());
    }

    function _setFeeShares(uint256 newLpShares, uint256 newProtocolShares, uint256 newOperatorShares) internal {
        uint256 newTotalShares = newLpShares + newProtocolShares + newOperatorShares;
        if (newTotalShares == 0) {
            revert InvalidFeeShares(newTotalShares, newLpShares, newProtocolShares, newOperatorShares);
        }

        totalShares = newTotalShares;
        lpShares = newLpShares;
        protocolShares = newProtocolShares;
        operatorShares = newOperatorShares;

        emit FeeSharesUpdated(newTotalShares, newLpShares, newProtocolShares, newOperatorShares, adjustedLPFeePips());
    }

    function _takeAndSplit(PoolId poolId, Currency currency0, Currency currency1, uint256 feeAmount) internal {
        (uint256 protocolFee, uint256 operatorFee) = splitHookFeeAmount(feeAmount);
        if (protocolFee == 0 && operatorFee == 0) return;

        Currency feeCurrency = _poolFeeCurrency(poolId, currency0, currency1);
        uint256 feeCurrencyId = feeCurrency.toId();

        // Take protocol and operator shares into the hook with one PoolManager call.
        _poolManager().take(feeCurrency, address(this), protocolFee + operatorFee);

        if (protocolFee > 0) {
            uint256 updatedAccrued = protocolFeesAccruedByPool[poolId][feeCurrencyId] + protocolFee;
            protocolFeesAccruedByPool[poolId][feeCurrencyId] = updatedAccrued;
            emit ProtocolFeeAccrued(poolId, feeCurrency, protocolFee, updatedAccrued);
        }
        if (operatorFee > 0) {
            uint256 updatedAccrued = operatorFeesAccruedByPool[poolId][feeCurrencyId] + operatorFee;
            operatorFeesAccruedByPool[poolId][feeCurrencyId] = updatedAccrued;
            emit OperatorFeeAccrued(poolId, feeCurrency, operatorFee, updatedAccrued);
        }
    }

    function _claimProtocolFee(PoolId poolId, Currency currency) internal returns (uint256 accrued) {
        uint256 currencyId = currency.toId();
        accrued = protocolFeesAccruedByPool[poolId][currencyId];
        if (accrued == 0) return 0;

        protocolFeesAccruedByPool[poolId][currencyId] = 0;
        currency.transfer(protocolWallet, accrued);

        emit ProtocolFeesClaimed(poolId, currency, protocolWallet, accrued);
    }

    function _claimProtocolFees(PoolId poolId, Currency[] calldata currencies) internal returns (uint256[] memory amounts) {
        uint256 currenciesLength = currencies.length;
        amounts = new uint256[](currenciesLength);

        for (uint256 i; i < currenciesLength; ++i) {
            amounts[i] = _claimProtocolFee(poolId, currencies[i]);
        }
    }

    function _claimOperatorFee(PoolId poolId, Currency currency) internal returns (uint256 accrued) {
        uint256 currencyId = currency.toId();
        accrued = operatorFeesAccruedByPool[poolId][currencyId];
        if (accrued == 0) return 0;

        operatorFeesAccruedByPool[poolId][currencyId] = 0;
        currency.transfer(operatorWallet, accrued);

        emit OperatorFeesClaimed(poolId, currency, operatorWallet, accrued);
    }

    function _claimOperatorFees(PoolId poolId, Currency[] calldata currencies) internal returns (uint256[] memory amounts) {
        uint256 currenciesLength = currencies.length;
        amounts = new uint256[](currenciesLength);

        for (uint256 i; i < currenciesLength; ++i) {
            amounts[i] = _claimOperatorFee(poolId, currencies[i]);
        }
    }
}
