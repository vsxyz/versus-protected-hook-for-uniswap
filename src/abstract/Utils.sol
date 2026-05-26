// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Errors} from "./Errors.sol";
import {Events} from "./Events.sol";
import {Variables} from "./Variables.sol";

abstract contract Utils is Errors, Events, Variables {
    function _poolManager() internal view virtual returns (IPoolManager);

    function hookShares() internal view returns (uint256) {
        return protocolShares + operatorShares;
    }

    function _poolFeeCurrencyConfig(PoolId poolId) internal view returns (Currency feeCurrency, bool isConfigured) {
        feeCurrency = poolFeeToken[poolId];
        isConfigured = isPoolFeeCurrencyConfiguredByPool[poolId];
    }

    function _poolFeeCurrency(PoolId poolId, Currency currency0, Currency currency1) internal view returns (Currency feeCurrency) {
        bool isConfigured;
        (feeCurrency, isConfigured) = _poolFeeCurrencyConfig(poolId);
        if (!isConfigured) revert PoolFeeCurrencyNotConfigured(poolId);
        if (!(feeCurrency == currency0 || feeCurrency == currency1)) {
            revert InvalidPoolFeeCurrency(poolId, feeCurrency, currency0, currency1);
        }
    }

    function _isFeeCurrencyInput(Currency feeCurrency, Currency currency0, Currency currency1, bool zeroForOne)
        internal
        pure
        returns (bool)
    {
        return feeCurrency == (zeroForOne ? currency0 : currency1);
    }

    /// @dev
    /// When the fee token is the input asset, the actual charging order for gross input X is:
    /// 1) hook fee = X * totalFeePips * hookShares / (totalShares * 1e6)
    /// 2) LP fee = (X - hook fee) * adjustedLPFeePips / 1e6
    ///
    /// The goal is to preserve the LP share of the total fee based on gross input X.
    /// target LP fee = X * totalFeePips * lpShares / (totalShares * 1e6)
    ///
    /// Therefore, adjustedLPFeePips is derived to satisfy:
    /// (X - hook fee) * adjustedLPFeePips / 1e6 = target LP fee
    ///
    /// Rearranged:
    /// adjustedLPFeePips =
    ///   totalFeePips * lpShares * 1e6 / (totalShares * 1e6 - totalFeePips * hookShares)
    ///
    /// This is not an arbitrary adjustment; it preserves the LP share ratio even after
    /// the input-side hook fee is taken first. Rounding up prevents the LP share from
    /// being underfunded in integer pips.
    function adjustedLPFeePips() public view returns (uint24) {
        if (totalFeePips == 0 || totalShares == 0) return 0;

        uint256 currentHookShares = hookShares();
        uint256 numerator = uint256(totalFeePips) * lpShares * _PIPS_DENOMINATOR;
        uint256 denominator = totalShares * _PIPS_DENOMINATOR - uint256(totalFeePips) * currentHookShares;
        return uint24(FullMath.mulDivRoundingUp(numerator, 1, denominator));
    }

    function _operatorFeeAccrued(PoolId poolId, Currency currency) internal view returns (uint256) {
        return operatorFeesAccruedByPool[poolId][currency.toId()];
    }

    function _protocolFeeAccrued(PoolId poolId, Currency currency) internal view returns (uint256) {
        return protocolFeesAccruedByPool[poolId][currency.toId()];
    }

    function _operatorFeesAccrued(PoolId poolId, Currency[] calldata currencies)
        internal
        view
        returns (uint256[] memory amounts)
    {
        uint256 currenciesLength = currencies.length;
        amounts = new uint256[](currenciesLength);

        for (uint256 i; i < currenciesLength; ++i) {
            amounts[i] = _operatorFeeAccrued(poolId, currencies[i]);
        }
    }

    function _protocolFeesAccrued(PoolId poolId, Currency[] calldata currencies)
        internal
        view
        returns (uint256[] memory amounts)
    {
        uint256 currenciesLength = currencies.length;
        amounts = new uint256[](currenciesLength);

        for (uint256 i; i < currenciesLength; ++i) {
            amounts[i] = _protocolFeeAccrued(poolId, currencies[i]);
        }
    }

    function _lpFeePipsForSwap(PoolId poolId, Currency currency0, Currency currency1, bool zeroForOne)
        internal
        view
        returns (uint24)
    {
        Currency feeCurrency = _poolFeeCurrency(poolId, currency0, currency1);

        // If the fee token is the input asset, the hook fee and LP fee are taken from the same side.
        // Use adjustedLPFeePips to preserve the LP share ratio against the gross amount.
        if (_isFeeCurrencyInput(feeCurrency, currency0, currency1, zeroForOne)) {
            return adjustedLPFeePips();
        }

        // If the fee token is the output asset, the LP fee applies only on the input side.
        // The hook fee does not reduce the LP fee base, so the simple share ratio is enough.
        if (totalFeePips == 0) return 0;
        return uint24(FullMath.mulDiv(uint256(totalFeePips), lpShares, totalShares));
    }

    function quoteHookFeeFromGrossAmount(uint256 grossAmount) internal view returns (uint256) {
        if (totalFeePips == 0 || grossAmount == 0) return 0;

        uint256 currentHookShares = hookShares();
        if (currentHookShares == 0) return 0;

        return FullMath.mulDiv(grossAmount, uint256(totalFeePips) * currentHookShares, totalShares * _PIPS_DENOMINATOR);
    }

    function quoteHookFeeFromNetAmount(uint256 netAmount) internal view returns (uint256) {
        if (totalFeePips == 0 || netAmount == 0) return 0;

        uint256 numerator = uint256(totalFeePips) * hookShares();
        uint256 denominator = totalShares * _PIPS_DENOMINATOR - numerator;
        return FullMath.mulDivRoundingUp(netAmount, numerator, denominator);
    }

    function splitHookFeeAmount(uint256 feeAmount) public view returns (uint256 protocolFee, uint256 operatorFee) {
        uint256 currentHookShares = hookShares();
        if (feeAmount == 0 || currentHookShares == 0) return (0, 0);

        protocolFee = FullMath.mulDiv(feeAmount, protocolShares, currentHookShares);
        operatorFee = feeAmount - protocolFee;
    }

    function _poolInputFromDelta(IPoolManager.SwapParams calldata params, BalanceDelta delta)
        internal
        pure
        returns (uint256)
    {
        int128 inputDelta = params.zeroForOne ? delta.amount0() : delta.amount1();
        return uint256(uint128(-inputDelta));
    }

    function _poolOutputFromDelta(IPoolManager.SwapParams calldata params, BalanceDelta delta)
        internal
        pure
        returns (uint256)
    {
        int128 outputDelta = params.zeroForOne ? delta.amount1() : delta.amount0();
        return uint256(uint128(outputDelta));
    }
}
