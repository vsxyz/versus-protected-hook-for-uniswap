// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {SafeCast} from "@uniswap/v4-core/src/libraries/SafeCast.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {
    BeforeSwapDelta,
    BeforeSwapDeltaLibrary,
    toBeforeSwapDelta
} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {BaseHook} from "v4-periphery/src/utils/BaseHook.sol";
import {Operations} from "./Operations.sol";

abstract contract HookInterfaces is BaseHook, Operations {
    using SafeCast for int256;
    using SafeCast for uint256;
    using PoolIdLibrary for PoolKey;

    constructor(IPoolManager _manager) BaseHook(_manager) {}

    function _poolManager() internal view override returns (IPoolManager) {
        return poolManager;
    }

    function getHookPermissions() public pure virtual override returns (Hooks.Permissions memory) {
        return Hooks.Permissions({
            // Initialize
            beforeInitialize: false,
            afterInitialize: true,
            // Add Liquidity
            beforeAddLiquidity: false,
            afterAddLiquidity: true,
            // Remove Liquidity
            beforeRemoveLiquidity: false,
            afterRemoveLiquidity: false,
            // Swap
            beforeSwap: true,
            afterSwap: true,
            // Donate
            beforeDonate: false,
            afterDonate: false,
            // Swap Return Delta
            beforeSwapReturnDelta: true,
            afterSwapReturnDelta: true,
            // Add Liquidity Return Delta
            afterAddLiquidityReturnDelta: false,
            // Remove Liquidity Return Delta
            afterRemoveLiquidityReturnDelta: false
        });
    }

    /// @dev
    /// Sets the dynamic pool's stored lpFee to the initial total fee.
    /// Actual swaps prefer the beforeSwap override, so this is mainly
    /// used for display and as a default fallback.
    function _afterInitialize(
        address, /* sender */
        PoolKey calldata key,
        uint160, /* sqrtPriceX96 */
        int24 /* tick */
    )
        internal
        virtual
        override
        returns (bytes4)
    {
        _poolFeeCurrency(key.toId(), key.currency0, key.currency1);
        poolManager.updateDynamicLPFee(key, totalFeePips);
        pairsByPool[key.toId()] = Pairs({
            currency0: key.currency0,
            currency1: key.currency1
        });
        isPoolRegisteredByPool[key.toId()] = true;
        return IHooks.afterInitialize.selector;
    }

    /// @dev
    /// Called immediately after liquidity is added.
    /// - `sender`: the caller of PoolManager.modifyLiquidity
    /// - `actualOwner`: the real position owner passed by the periphery in hookData
    /// - `delta.amount0/amount1`: token changes from the caller's perspective
    ///   In a normal add-liquidity flow, negative values mean the caller supplied tokens to the pool.
    /// - `params.liquidityDelta`: the amount of liquidity added in this call
    ///
    /// This function only emits an observation event and does not change the hook's own balances.
    function _afterAddLiquidity(
        address sender,
        PoolKey calldata key,
        IPoolManager.ModifyLiquidityParams calldata params,
        BalanceDelta delta,
        BalanceDelta, /* feesAccrued */
        bytes calldata hookData
    ) internal virtual override returns (bytes4, BalanceDelta) {
        address actualOwner = hookData.length == 32 ? abi.decode(hookData, (address)) : address(0);
        emit AddLiquidityObserved(
            sender, actualOwner, key.currency0, key.currency1, delta.amount0(), delta.amount1(), params.liquidityDelta
        );

        return (IHooks.afterAddLiquidity.selector, BalanceDelta.wrap(0));
    }

    /// @dev
    /// beforeSwap handles fees immediately only when the fee asset is the specified currency.
    /// - For exact input, the specified currency is the input.
    /// - For exact output, the specified currency is the output.
    ///
    /// If the configured fee currency is on the specified side, fees are collected and settled here.
    /// Otherwise, afterSwap handles them using the actual unspecified delta.
    function _beforeSwap(
        address, /* sender */
        PoolKey calldata key,
        IPoolManager.SwapParams calldata params,
        bytes calldata /* hookData */
    ) internal override returns (bytes4, BeforeSwapDelta, uint24) {
        PoolId poolId = key.toId();
        Currency feeCurrency = _poolFeeCurrency(poolId, key.currency0, key.currency1);
        // Add the override flag so core uses this LP fee for this swap only.
        uint24 lpFeeOverride =
            _lpFeePipsForSwap(poolId, key.currency0, key.currency1, params.zeroForOne) | LPFeeLibrary.OVERRIDE_FEE_FLAG;
        bool exactInput = params.amountSpecified < 0;
        Currency specifiedCurrency =
            params.zeroForOne == exactInput ? key.currency0 : key.currency1;

        if (!(feeCurrency == specifiedCurrency)) {
            return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, lpFeeOverride);
        }

        uint256 hookFee =
            exactInput ? quoteHookFeeFromGrossAmount(uint256(-params.amountSpecified)) : quoteHookFeeFromNetAmount(uint256(params.amountSpecified));
        if (hookFee == 0) {
            return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, lpFeeOverride);
        }

        _takeAndSplit(poolId, key.currency0, key.currency1, hookFee);

        return (IHooks.beforeSwap.selector, toBeforeSwapDelta(hookFee.toInt128(), 0), lpFeeOverride);
    }

    /// @dev
    /// afterSwap handles cases where the configured fee currency is the unspecified currency.
    /// - For exact input, fees are based on the actual gross output.
    /// - For exact output, fees are based on the actual net input.
    function _afterSwap(
        address, /* sender */
        PoolKey calldata key,
        IPoolManager.SwapParams calldata params,
        BalanceDelta delta,
        bytes calldata /* hookData */
    ) internal override returns (bytes4, int128) {
        PoolId poolId = key.toId();
        Currency feeCurrency = _poolFeeCurrency(poolId, key.currency0, key.currency1);
        bool exactInput = params.amountSpecified < 0;
        Currency specifiedCurrency =
            params.zeroForOne == exactInput ? key.currency0 : key.currency1;

        if (feeCurrency == specifiedCurrency) {
            return (IHooks.afterSwap.selector, 0);
        }

        uint256 hookFee =
            exactInput ? quoteHookFeeFromGrossAmount(_poolOutputFromDelta(params, delta)) : quoteHookFeeFromNetAmount(_poolInputFromDelta(params, delta));
        if (hookFee == 0) {
            return (IHooks.afterSwap.selector, 0);
        }

        _takeAndSplit(poolId, key.currency0, key.currency1, hookFee);

        return (IHooks.afterSwap.selector, hookFee.toInt128());
    }
}
