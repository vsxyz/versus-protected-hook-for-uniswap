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
    BeforeSwapDeltaLibrary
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
        poolManager.updateDynamicLPFee(key, totalFeePips);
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
    /// beforeSwap no longer collects fees. The hook fee is always charged on the swap's unspecified
    /// currency and settled in afterSwap from the realized swap delta, so it can never be pre-charged
    /// on a requested amount that only partially fills. beforeSwap only sets the LP fee override for
    /// this swap, which depends on whether the hook fee will land on the input side (exact output) or
    /// the output side (exact input).
    function _beforeSwap(
        address, /* sender */
        PoolKey calldata, /* key */
        IPoolManager.SwapParams calldata params,
        bytes calldata /* hookData */
    ) internal override returns (bytes4, BeforeSwapDelta, uint24) {
        bool exactInput = params.amountSpecified < 0;
        // Add the override flag so core uses this LP fee for this swap only.
        uint24 lpFeeOverride = _lpFeePipsForSwap(exactInput) | LPFeeLibrary.OVERRIDE_FEE_FLAG;

        return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, lpFeeOverride);
    }

    /// @dev
    /// afterSwap collects the hook fee on the unspecified currency using the realized swap delta.
    /// - For exact input, the fee is the gross-based share of the actual output.
    /// - For exact output, the fee is the net-based share of the actual input.
    /// Because the fee is derived from what actually traded, a partial fill can never overcharge the
    /// swapper or invert the sign of their output.
    function _afterSwap(
        address, /* sender */
        PoolKey calldata key,
        IPoolManager.SwapParams calldata params,
        BalanceDelta delta,
        bytes calldata /* hookData */
    ) internal override returns (bytes4, int128) {
        PoolId poolId = key.toId();
        bool exactInput = params.amountSpecified < 0;
        Currency feeCurrency = _unspecifiedCurrency(key.currency0, key.currency1, params.zeroForOne, exactInput);

        uint256 hookFee =
            exactInput ? quoteHookFeeFromGrossAmount(_poolOutputFromDelta(params, delta)) : quoteHookFeeFromNetAmount(_poolInputFromDelta(params, delta));
        if (hookFee == 0) {
            return (IHooks.afterSwap.selector, 0);
        }

        _takeAndSplit(poolId, feeCurrency, hookFee);

        return (IHooks.afterSwap.selector, hookFee.toInt128());
    }
}
