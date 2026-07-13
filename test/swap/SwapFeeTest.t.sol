// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {console2} from "forge-std/Test.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {BaseTest} from "../BaseTest.sol";

// The hook fee is always charged on the swap's unspecified currency and settled in afterSwap from the
// realized delta:
//   - exact input  -> fee on the OUTPUT currency
//   - exact output -> fee on the INPUT currency
// So the currency a fee accrues in depends on the swap type/direction, not on a fixed configuration.
contract SwapFeeTest is BaseTest {
    uint128 private constant THIN_EXACT_IN_AMOUNT = 1e15;
    uint128 private constant THIN_EXACT_OUT_AMOUNT = 1e18;
    uint128 private constant SKEW_EXACT_IN_AMOUNT = 100e18;
    uint128 private constant SKEW_EXACT_OUT_AMOUNT = 1e18;
    uint256 private constant THIN_LIQUIDITY = 1000e18;
    uint256 private constant SKEW_BASE_LIQUIDITY = 1000e18;
    int24 private constant THIN_TICK_SPACING = 120;
    int24 private constant THIN_TICK_LOWER = -64080;
    int24 private constant THIN_TICK_UPPER = -63960;
    int24 private constant SKEW_TICK_SPACING = 120;
    int24 private constant SKEW_TICK_LOWER = -64080;
    int24 private constant SKEW_TICK_UPPER = -60000;
    // Max swap-fee tolerance: 3 wei.
    uint256 private constant MIXED_SWAP_FEE_TOLERANCE = 3;

    // The LP fee depends only on the swap type: exact input -> simple LP share (hook fee on output),
    // exact output -> adjusted LP fee (hook fee shares the input side).
    function test_directionalLpFees() public view {
        assertEq(feeHook.TOTAL_FEE_PIPS(), INITIAL_TOTAL_FEE_PIPS, "total fee should be 0.25%");
        assertEq(feeHook.lpFeePipsForSwap(true), getLpFeePips(true), "exact-input LP fee mismatch");
        assertEq(feeHook.lpFeePipsForSwap(false), getLpFeePips(false), "exact-output LP fee mismatch");
    }

    // Exact input swaps: fee accrues in the output currency.
    function test_exactIn_currency0ToCurrency1() public {
        (SwapResult memory result, uint256 expectedOperatorFee) = _swapExactInFee(true, baseCurrency0SwapAmount);
        console2.log("[SwapFee: exact-in currency0 to currency1]");
        swapLog(result, expectedOperatorFee);

        assertEq(result.currency0Spent, baseCurrency0SwapAmount, "exact input should spend full currency0");
        assertGt(result.currency1Received, 0, "swapper should receive currency1");
        assertTrue(feeToken == currency1, "exact-in zeroForOne fee should be currency1");
        checkOperatorFee(result, expectedOperatorFee);
        checkLpFees(true);
    }
    function test_exactIn_currency1ToCurrency0() public {
        (SwapResult memory result, uint256 expectedOperatorFee) = _swapExactInFee(false, baseCurrency1SwapAmount);
        console2.log("[SwapFee: exact-in currency1 to currency0]");
        swapLog(result, expectedOperatorFee);

        assertEq(result.currency1Spent, baseCurrency1SwapAmount, "exact input should spend full currency1");
        assertGt(result.currency0Received, 0, "swapper should receive currency0");
        assertTrue(feeToken == currency0, "exact-in oneForZero fee should be currency0");
        checkOperatorFee(result, expectedOperatorFee);
        checkLpFees(false);
    }
    // Exact output swaps: fee accrues in the input currency.
    function test_exactOut_currency0ToCurrency1() public {
        (SwapResult memory result,, uint256 expectedOperatorFee) = _swapExactOutFee(true, baseCurrency1SwapAmount);
        console2.log("[SwapFee: exact-out currency0 to currency1]");
        swapLog(result, expectedOperatorFee);

        assertEq(result.currency1Received, baseCurrency1SwapAmount, "exact output should receive requested currency1");
        assertGt(result.currency0Spent, 0, "swapper should spend currency0");
        assertTrue(feeToken == currency0, "exact-out zeroForOne fee should be currency0");
        checkOperatorFee(result, expectedOperatorFee);
        checkLpFees(true);
    }
    function test_exactOut_currency1ToCurrency0() public {
        (SwapResult memory result,, uint256 expectedOperatorFee) = _swapExactOutFee(false, baseCurrency0SwapAmount);
        console2.log("[SwapFee: exact-out currency1 to currency0]");
        swapLog(result, expectedOperatorFee);

        assertEq(result.currency0Received, baseCurrency0SwapAmount, "exact output should receive requested currency0");
        assertGt(result.currency1Spent, 0, "swapper should spend currency1");
        assertTrue(feeToken == currency1, "exact-out oneForZero fee should be currency1");
        checkOperatorFee(result, expectedOperatorFee);
        checkLpFees(false);
    }
    // Accumulated operator fees across swap types accrue per currency.
    function test_accumulatedFees_perCurrency() public {
        // exact-in zeroForOne -> currency1
        (SwapResult memory r1, uint256 fee1) = _swapExactInFee(true, baseCurrency0SwapAmount);
        console2.log("[SwapFee: accumulated fees exact-in zeroForOne]");
        swapLog(r1, fee1);
        assertFee(r1, fee1);
        // exact-in oneForZero -> currency0
        (SwapResult memory r2, uint256 fee2) = _swapExactInFee(false, baseCurrency1SwapAmount);
        console2.log("[SwapFee: accumulated fees exact-in oneForZero]");
        swapLog(r2, fee2);
        assertFee(r2, fee2);
        // exact-out oneForZero -> currency1
        (SwapResult memory r3,, uint256 fee3) = _swapExactOutFee(false, baseCurrency0SwapAmount);
        console2.log("[SwapFee: accumulated fees exact-out oneForZero]");
        swapLog(r3, fee3);
        assertFee(r3, fee3);

        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(key.toId(), currency1),
            fee1 + fee3,
            MIXED_SWAP_FEE_TOLERANCE,
            "wrong currency1 accrual"
        );
        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(key.toId(), currency0), fee2, MIXED_SWAP_FEE_TOLERANCE, "wrong currency0 accrual"
        );

        assertApproxEqAbs(claimOperatorFee(currency0), fee2, MIXED_SWAP_FEE_TOLERANCE, "wrong currency0 claim");
        assertApproxEqAbs(claimOperatorFee(currency1), fee1 + fee3, MIXED_SWAP_FEE_TOLERANCE, "wrong currency1 claim");
    }
    function test_threePoolFees() public {
        Currency stable = currency0; // USDT on the default fork
        uint24 feeInputLpPips = feeHook.adjustedLPFeePips();
        uint24 feeOutputLpPips =
            uint24(uint256(feeHook.TOTAL_FEE_PIPS()) * feeHook.LP_SHARES() / feeHook.TOTAL_SHARES());
        {
            uint256 tokenId = posm.nextTokenId();
            PoolKey memory pool = createOrderedHookPool(
                Currency.wrap(BTCB),
                stable,
                int24(120),
                SQRT_PRICE_1_OVER_70000,
                BTC_STABLE_TICK_LOWER,
                BTC_STABLE_TICK_UPPER,
                MINT_LIQUIDITY
            );
            bool zeroForOne = _zeroForOne(pool, Currency.wrap(BTCB));
            (SwapResult memory result, uint256 expectedFee) = _swapExactInFee(pool, zeroForOne, 1e18);

            // exact input -> simple LP share.
            assertEq(feeHook.lpFeePipsForSwap(true), feeOutputLpPips, "wrong LP fee pips");
            console2.log("[SwapFee: three-pool case index]");
            console2.log(uint256(0));
            swapLog(result, expectedFee);
            assertApproxEqAbs(
                feeHook.operatorFeeAccrued(pool.toId(), feeToken), expectedFee, TEST_FEE_TOLERANCE, "wrong operator fee"
            );
            checkLpFees(pool, tokenId, BTC_STABLE_TICK_LOWER, BTC_STABLE_TICK_UPPER, zeroForOne);
        }
        {
            uint256 tokenId = posm.nextTokenId();
            PoolKey memory pool = createOrderedHookPool(
                Currency.wrap(ETH),
                stable,
                int24(120),
                SQRT_PRICE_2000,
                ETH_STABLE_TICK_LOWER,
                ETH_STABLE_TICK_UPPER,
                MINT_LIQUIDITY
            );
            bool zeroForOne = _zeroForOne(pool, Currency.wrap(ETH));
            (SwapResult memory result,, uint256 expectedFee) = _swapExactOutFee(pool, zeroForOne, 1000e18);

            // exact output -> adjusted LP fee.
            assertEq(feeHook.lpFeePipsForSwap(false), feeInputLpPips, "wrong LP fee pips");
            console2.log("[SwapFee: three-pool case index]");
            console2.log(uint256(1));
            swapLog(result, expectedFee);
            assertApproxEqAbs(
                feeHook.operatorFeeAccrued(pool.toId(), feeToken), expectedFee, TEST_FEE_TOLERANCE, "wrong operator fee"
            );
            checkLpFees(pool, tokenId, ETH_STABLE_TICK_LOWER, ETH_STABLE_TICK_UPPER, zeroForOne);
        }
        {
            uint256 tokenId = posm.nextTokenId();
            PoolKey memory pool = createOrderedHookPool(
                stable,
                Currency.wrap(USDC),
                int24(60),
                SQRT_PRICE_1_1,
                STABLE_TICK_LOWER,
                STABLE_TICK_UPPER,
                MINT_LIQUIDITY
            );
            bool zeroForOne = _zeroForOne(pool, stable);

            assertEq(feeHook.lpFeePipsForSwap(true), feeOutputLpPips, "wrong LP fee pips");
            (SwapResult memory result, uint256 expectedFee) = _swapExactInFee(pool, zeroForOne, 1000e18);
            console2.log("[SwapFee: three-pool case index]");
            console2.log(uint256(2));
            swapLog(result, expectedFee);

            assertApproxEqAbs(
                feeHook.operatorFeeAccrued(pool.toId(), feeToken), expectedFee, TEST_FEE_TOLERANCE, "wrong operator fee"
            );
            checkLpFees(pool, tokenId, STABLE_TICK_LOWER, STABLE_TICK_UPPER, zeroForOne);
        }
    }
    function test_thinExactInFees() public {
        uint256 tokenId = posm.nextTokenId();
        PoolKey memory pool = createOrderedHookPool(
            currency0, currency1, THIN_TICK_SPACING, SQRT_PRICE_600, THIN_TICK_LOWER, THIN_TICK_UPPER, THIN_LIQUIDITY
        );
        bool zeroForOne = true;

        (SwapResult memory result, uint256 expectedFee) = _swapExactInFee(pool, zeroForOne, THIN_EXACT_IN_AMOUNT);
        console2.log("[SwapFee: thin liquidity exact-in]");
        swapLog(result, expectedFee);

        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(pool.toId(), feeToken), expectedFee, TEST_FEE_TOLERANCE, "wrong operator fee"
        );
        checkLpFees(pool, tokenId, THIN_TICK_LOWER, THIN_TICK_UPPER, zeroForOne);
    }
    function test_thinExactOutFees() public {
        uint256 tokenId = posm.nextTokenId();
        PoolKey memory pool = createOrderedHookPool(
            currency0, currency1, THIN_TICK_SPACING, SQRT_PRICE_600, THIN_TICK_LOWER, THIN_TICK_UPPER, THIN_LIQUIDITY
        );
        bool zeroForOne = true;

        (SwapResult memory result,, uint256 expectedFee) = _swapExactOutFee(pool, zeroForOne, THIN_EXACT_OUT_AMOUNT);
        console2.log("[SwapFee: thin liquidity exact-out]");
        swapLog(result, expectedFee);

        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(pool.toId(), feeToken), expectedFee, TEST_FEE_TOLERANCE, "wrong operator fee"
        );
        checkLpFees(pool, tokenId, THIN_TICK_LOWER, THIN_TICK_UPPER, zeroForOne);
    }
    function test_skewedExactInFees() public {
        PoolKey memory pool = createOrderedHookPool(
            currency0, currency1, SKEW_TICK_SPACING, SQRT_PRICE_600, TICK_LOWER, TICK_UPPER, SKEW_BASE_LIQUIDITY
        );
        uint256 tokenId = posm.nextTokenId();
        bool zeroForOne = true;
        userMintPosition(pool, lpUser, lpUser, SKEW_TICK_LOWER, SKEW_TICK_UPPER, MINT_LIQUIDITY);

        (SwapResult memory result, uint256 expectedFee) = _swapExactInFee(pool, zeroForOne, SKEW_EXACT_IN_AMOUNT);
        console2.log("[SwapFee: skewed liquidity exact-in]");
        swapLog(result, expectedFee);

        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(pool.toId(), feeToken), expectedFee, TEST_FEE_TOLERANCE, "wrong operator fee"
        );
        checkLpFees(pool, tokenId, SKEW_TICK_LOWER, SKEW_TICK_UPPER, zeroForOne);
    }
    function test_skewedExactOutFees() public {
        PoolKey memory pool = createOrderedHookPool(
            currency0, currency1, SKEW_TICK_SPACING, SQRT_PRICE_600, TICK_LOWER, TICK_UPPER, SKEW_BASE_LIQUIDITY
        );
        uint256 tokenId = posm.nextTokenId();
        bool zeroForOne = true;
        userMintPosition(pool, lpUser, lpUser, SKEW_TICK_LOWER, SKEW_TICK_UPPER, MINT_LIQUIDITY);

        (SwapResult memory result,, uint256 expectedFee) = _swapExactOutFee(pool, zeroForOne, SKEW_EXACT_OUT_AMOUNT);
        console2.log("[SwapFee: skewed liquidity exact-out]");
        swapLog(result, expectedFee);

        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(pool.toId(), feeToken), expectedFee, TEST_FEE_TOLERANCE, "wrong operator fee"
        );
        checkLpFees(pool, tokenId, SKEW_TICK_LOWER, SKEW_TICK_UPPER, zeroForOne);
    }
    // Slippage reverts
    function test_exactIn_revertsOnHighMinOut() public {
        Balances memory beforeSwap = _balances();

        vm.expectRevert();
        _swapExactIn(true, baseCurrency0SwapAmount, type(uint128).max);

        assertCleanRevert(beforeSwap);
    }
    function test_exactOut_revertsOnLowMaxIn() public {
        Balances memory beforeSwap = _balances();

        vm.expectRevert();
        _swapExactOut(true, baseCurrency1SwapAmount, 1);

        assertCleanRevert(beforeSwap);
    }
    // Round trip fee smoke test: legs accrue in opposite currencies.
    function test_roundTrip_accruesFees() public {
        Balances memory beforeRoundTrip = _balances();
        (SwapResult memory firstResult, uint256 firstFee) = _swapExactInFee(true, baseCurrency0SwapAmount);
        console2.log("[SwapFee: round trip first leg]");
        swapLog(firstResult, firstFee);
        assertFee(firstResult, firstFee); // fee in currency1

        uint256 currency1Received = firstResult.currency1Received;
        (SwapResult memory secondResult, uint256 secondFee) = _swapExactInFee(false, uint128(currency1Received));
        console2.log("[SwapFee: round trip second leg]");
        swapLog(secondResult, secondFee);
        assertFee(secondResult, secondFee); // fee in currency0

        Balances memory afterRoundTrip = _balances();
        uint256 currency0Loss = beforeRoundTrip.swapperCurrency0 - afterRoundTrip.swapperCurrency0;

        assertGt(currency1Received, 0, "first swap should receive currency1");
        assertEq(
            afterRoundTrip.swapperCurrency1,
            beforeRoundTrip.swapperCurrency1,
            "round trip should spend received currency1"
        );
        assertLt(
            afterRoundTrip.swapperCurrency0,
            beforeRoundTrip.swapperCurrency0,
            "round trip should lose currency0 to fees"
        );
        assertGt(currency0Loss, 0, "currency0 loss should be positive");
        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(key.toId(), currency1), firstFee, MIXED_SWAP_FEE_TOLERANCE, "wrong currency1 accrual"
        );
        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(key.toId(), currency0), secondFee, MIXED_SWAP_FEE_TOLERANCE, "wrong currency0 accrual"
        );
    }
}
