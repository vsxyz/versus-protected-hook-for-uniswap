// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {console2} from "forge-std/Test.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {CustomRevert} from "@uniswap/v4-core/src/libraries/CustomRevert.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Errors} from "../../src/abstract/Errors.sol";
import {BaseTest} from "../BaseTest.sol";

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
    // Fee configuration and directional LP fee overrides
    function test_directionalLpFees() public view {
        assertEq(feeHook.TOTAL_FEE_PIPS(), INITIAL_TOTAL_FEE_PIPS, "total fee should be 0.25%");
        assertEq(feeHook.lpFeePipsForSwap(key, true), getLpFeePips(true), "currency0 input LP fee mismatch");
        assertEq(feeHook.lpFeePipsForSwap(key, false), getLpFeePips(false), "currency1 input LP fee mismatch");
    }
    function test_invalidFeeCurrency_reverts() public {
        Currency invalidFeeCurrency = Currency.wrap(makeAddr("invalidFeeCurrency"));

        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.InvalidPoolFeeCurrency.selector, key.toId(), invalidFeeCurrency, key.currency0, key.currency1
            )
        );
        userSetPoolFeeCurrency(deployer, key.toId(), invalidFeeCurrency);
    }
    function test_feeCurrencySwitch_directionalFees() public {
        userSetPoolFeeCurrency(deployer, key.toId(), currency1);
        feeToken = currency1;
        nonFeeToken = currency0;

        assertEq(feeHook.lpFeePipsForSwap(key, true), getLpFeePips(true), "non-fee input should use LP share fee");
        assertEq(feeHook.lpFeePipsForSwap(key, false), getLpFeePips(false), "fee-token input should be adjusted");
        (SwapResult memory firstResult, uint256 firstFee) = _swapExactInFee(true, baseCurrency0SwapAmount);
        console2.log("[SwapFee: switched fee token output-side]");
        swapLog(firstResult, firstFee);
        assertFee(firstResult, firstFee);
        (SwapResult memory secondResult, uint256 secondFee) = _swapExactInFee(false, baseCurrency1SwapAmount);
        console2.log("[SwapFee: switched fee token input-side]");
        swapLog(secondResult, secondFee);
        assertFee(secondResult, secondFee);

        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(key.toId(), feeToken),
            firstFee + secondFee,
            MIXED_SWAP_FEE_TOLERANCE,
            "wrong switched fee token accrual"
        );
        assertEq(feeHook.operatorFeeAccrued(key.toId(), nonFeeToken), 0, "old fee token accrued");
    }
    // Exact input swaps
    function test_exactIn_currency0ToCurrency1() public {
        (SwapResult memory result, uint256 expectedOperatorFee) = _swapExactInFee(true, baseCurrency0SwapAmount);
        console2.log("[SwapFee: exact-in currency0 to currency1]");
        swapLog(result, expectedOperatorFee);

        assertEq(result.currency0Spent, baseCurrency0SwapAmount, "exact input should spend full currency0");
        assertGt(result.currency1Received, 0, "swapper should receive currency1");
        checkOperatorFee(result, expectedOperatorFee);
        checkLpFees(true);
    }
    function test_exactIn_currency1ToCurrency0() public {
        (SwapResult memory result, uint256 expectedOperatorFee) = _swapExactInFee(false, baseCurrency1SwapAmount);
        console2.log("[SwapFee: exact-in currency1 to currency0]");
        swapLog(result, expectedOperatorFee);

        assertEq(result.currency1Spent, baseCurrency1SwapAmount, "exact input should spend full currency1");
        assertGt(result.currency0Received, 0, "swapper should receive currency0");
        checkOperatorFee(result, expectedOperatorFee);
        checkLpFees(false);
    }
    // Exact output swaps
    function test_exactOut_currency0ToCurrency1() public {
        (SwapResult memory result,, uint256 expectedOperatorFee) = _swapExactOutFee(true, baseCurrency1SwapAmount);
        console2.log("[SwapFee: exact-out currency0 to currency1]");
        swapLog(result, expectedOperatorFee);

        assertEq(result.currency1Received, baseCurrency1SwapAmount, "exact output should receive requested currency1");
        assertGt(result.currency0Spent, 0, "swapper should spend currency0");
        checkOperatorFee(result, expectedOperatorFee);
        checkLpFees(true);
    }
    function test_exactOut_currency1ToCurrency0() public {
        (SwapResult memory result,, uint256 expectedOperatorFee) = _swapExactOutFee(false, baseCurrency0SwapAmount);
        console2.log("[SwapFee: exact-out currency1 to currency0]");
        swapLog(result, expectedOperatorFee);

        assertEq(result.currency0Received, baseCurrency0SwapAmount, "exact output should receive requested currency0");
        assertGt(result.currency1Spent, 0, "swapper should spend currency1");
        checkOperatorFee(result, expectedOperatorFee);
        checkLpFees(false);
    }
    // Accumulated operator fees
    function test_accumulatedFees_feeTokenOnly() public {
        uint256 expectedTotalOperatorFee;
        SwapResult memory result;
        uint256 expectedOperatorFee;
        (result, expectedOperatorFee) = _swapExactInFee(true, baseCurrency0SwapAmount);
        console2.log("[SwapFee: accumulated fees first exact-in]");
        swapLog(result, expectedOperatorFee);
        expectedTotalOperatorFee += expectedOperatorFee;
        assertFee(result, expectedOperatorFee);
        (result, expectedOperatorFee) = _swapExactInFee(false, baseCurrency1SwapAmount);
        console2.log("[SwapFee: accumulated fees second exact-in]");
        swapLog(result, expectedOperatorFee);
        expectedTotalOperatorFee += expectedOperatorFee;
        assertFee(result, expectedOperatorFee);
        (result,, expectedOperatorFee) = _swapExactOutFee(false, baseCurrency0SwapAmount);
        console2.log("[SwapFee: accumulated fees exact-out]");
        swapLog(result, expectedOperatorFee);
        expectedTotalOperatorFee += expectedOperatorFee;
        assertFee(result, expectedOperatorFee);

        uint256 accruedFeeToken = assertAccruedFee(expectedTotalOperatorFee, MIXED_SWAP_FEE_TOLERANCE);
        uint256 claimedFeeToken = claimOperatorFee(feeToken);
        uint256 claimedNonFeeToken = claimOperatorFee(nonFeeToken);

        assertEq(claimedFeeToken, accruedFeeToken, "wrong claimed accumulated fee token");
        assertEq(claimedNonFeeToken, 0, "operator should not claim non-fee token");
        assertNoAccrual();
    }
    function test_threePoolFees() public {
        Currency feeCurrency = feeToken;
        uint24 feeInputLpPips = feeHook.adjustedLPFeePips();
        uint24 feeOutputLpPips =
            uint24(uint256(feeHook.TOTAL_FEE_PIPS()) * feeHook.LP_SHARES() / feeHook.TOTAL_SHARES());
        {
            uint256 tokenId = posm.nextTokenId();
            PoolKey memory pool = createOrderedHookPool(
                Currency.wrap(BTCB),
                feeCurrency,
                int24(120),
                SQRT_PRICE_1_OVER_70000,
                BTC_STABLE_TICK_LOWER,
                BTC_STABLE_TICK_UPPER,
                MINT_LIQUIDITY,
                feeCurrency
            );
            bool zeroForOne = _zeroForOne(pool, Currency.wrap(BTCB));
            (SwapResult memory result, uint256 expectedFee) =
                _swapExactInFee(pool, feeCurrency, zeroForOne, 1e18);

            assertEq(feeHook.lpFeePipsForSwap(pool, zeroForOne), feeOutputLpPips, "wrong LP fee pips");
            console2.log("[SwapFee: three-pool case index]");
            console2.log(uint256(0));
            swapLog(result, expectedFee);
            assertApproxEqAbs(
                feeHook.operatorFeeAccrued(pool.toId(), feeCurrency),
                expectedFee,
                TEST_FEE_TOLERANCE,
                "wrong operator fee"
            );
            checkLpFees(pool, tokenId, BTC_STABLE_TICK_LOWER, BTC_STABLE_TICK_UPPER, zeroForOne);
        }
        {
            uint256 tokenId = posm.nextTokenId();
            PoolKey memory pool = createOrderedHookPool(
                Currency.wrap(ETH),
                feeCurrency,
                int24(120),
                SQRT_PRICE_2000,
                ETH_STABLE_TICK_LOWER,
                ETH_STABLE_TICK_UPPER,
                MINT_LIQUIDITY,
                feeCurrency
            );
            bool zeroForOne = _zeroForOne(pool, Currency.wrap(ETH));
            (SwapResult memory result,, uint256 expectedFee) =
                _swapExactOutFee(pool, feeCurrency, zeroForOne, 1000e18);

            assertEq(feeHook.lpFeePipsForSwap(pool, zeroForOne), feeOutputLpPips, "wrong LP fee pips");
            console2.log("[SwapFee: three-pool case index]");
            console2.log(uint256(1));
            swapLog(result, expectedFee);
            assertApproxEqAbs(
                feeHook.operatorFeeAccrued(pool.toId(), feeCurrency),
                expectedFee,
                TEST_FEE_TOLERANCE,
                "wrong operator fee"
            );
            checkLpFees(pool, tokenId, ETH_STABLE_TICK_LOWER, ETH_STABLE_TICK_UPPER, zeroForOne);
        }
        {
            uint256 tokenId = posm.nextTokenId();
            PoolKey memory pool = createOrderedHookPool(
                feeCurrency,
                Currency.wrap(USDC),
                int24(60),
                SQRT_PRICE_1_1,
                STABLE_TICK_LOWER,
                STABLE_TICK_UPPER,
                MINT_LIQUIDITY,
                feeCurrency
            );
            bool zeroForOne = _zeroForOne(pool, feeCurrency);
            uint256 expectedFee;
            SwapResult memory result;

            assertEq(feeHook.lpFeePipsForSwap(pool, zeroForOne), feeInputLpPips, "wrong LP fee pips");
            (result, expectedFee) = _swapExactInFee(pool, feeCurrency, zeroForOne, 1000e18);
            console2.log("[SwapFee: three-pool case index]");
            console2.log(uint256(2));
            swapLog(result, expectedFee);

            assertApproxEqAbs(
                feeHook.operatorFeeAccrued(pool.toId(), feeCurrency),
                expectedFee,
                TEST_FEE_TOLERANCE,
                "wrong operator fee"
            );
            checkLpFees(pool, tokenId, STABLE_TICK_LOWER, STABLE_TICK_UPPER, zeroForOne);
        }
    }
    function test_thinExactInFees() public {
        Currency feeCurrency = feeToken;
        Currency otherCurrency = nonFeeToken;
        uint256 tokenId = posm.nextTokenId();
        PoolKey memory pool = createOrderedHookPool(
            feeCurrency,
            otherCurrency,
            THIN_TICK_SPACING,
            SQRT_PRICE_600,
            THIN_TICK_LOWER,
            THIN_TICK_UPPER,
            THIN_LIQUIDITY,
            feeCurrency
        );
        bool zeroForOne = pool.currency0 == otherCurrency;

        (SwapResult memory result, uint256 expectedFee) = _swapExactInFee(pool, feeCurrency, zeroForOne, THIN_EXACT_IN_AMOUNT);
        console2.log("[SwapFee: thin liquidity exact-in]");
        swapLog(result, expectedFee);

        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(pool.toId(), feeCurrency), expectedFee, TEST_FEE_TOLERANCE, "wrong operator fee"
        );
        checkLpFees(pool, tokenId, THIN_TICK_LOWER, THIN_TICK_UPPER, zeroForOne);
    }
    function test_thinExactOutFees() public {
        Currency feeCurrency = feeToken;
        Currency otherCurrency = nonFeeToken;
        uint256 tokenId = posm.nextTokenId();
        PoolKey memory pool = createOrderedHookPool(
            feeCurrency,
            otherCurrency,
            THIN_TICK_SPACING,
            SQRT_PRICE_600,
            THIN_TICK_LOWER,
            THIN_TICK_UPPER,
            THIN_LIQUIDITY,
            feeCurrency
        );
        bool zeroForOne = pool.currency0 == otherCurrency;

        (SwapResult memory result,, uint256 expectedFee) =
            _swapExactOutFee(pool, feeCurrency, zeroForOne, THIN_EXACT_OUT_AMOUNT);
        console2.log("[SwapFee: thin liquidity exact-out]");
        swapLog(result, expectedFee);

        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(pool.toId(), feeCurrency), expectedFee, TEST_FEE_TOLERANCE, "wrong operator fee"
        );
        checkLpFees(pool, tokenId, THIN_TICK_LOWER, THIN_TICK_UPPER, zeroForOne);
    }
    function test_skewedExactInFees() public {
        Currency feeCurrency = feeToken;
        Currency otherCurrency = nonFeeToken;
        PoolKey memory pool = createOrderedHookPool(
            feeCurrency,
            otherCurrency,
            SKEW_TICK_SPACING,
            SQRT_PRICE_600,
            TICK_LOWER,
            TICK_UPPER,
            SKEW_BASE_LIQUIDITY,
            feeCurrency
        );
        uint256 tokenId = posm.nextTokenId();
        bool zeroForOne = _zeroForOne(pool, feeCurrency);
        userMintPosition(pool, lpUser, lpUser, SKEW_TICK_LOWER, SKEW_TICK_UPPER, MINT_LIQUIDITY);

        (SwapResult memory result, uint256 expectedFee) =
            _swapExactInFee(pool, feeCurrency, zeroForOne, SKEW_EXACT_IN_AMOUNT);
        console2.log("[SwapFee: skewed liquidity exact-in]");
        swapLog(result, expectedFee);

        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(pool.toId(), feeCurrency), expectedFee, TEST_FEE_TOLERANCE, "wrong operator fee"
        );
        checkLpFees(pool, tokenId, SKEW_TICK_LOWER, SKEW_TICK_UPPER, zeroForOne);
    }
    function test_skewedExactOutFees() public {
        Currency feeCurrency = feeToken;
        Currency otherCurrency = nonFeeToken;
        PoolKey memory pool = createOrderedHookPool(
            feeCurrency,
            otherCurrency,
            SKEW_TICK_SPACING,
            SQRT_PRICE_600,
            TICK_LOWER,
            TICK_UPPER,
            SKEW_BASE_LIQUIDITY,
            feeCurrency
        );
        uint256 tokenId = posm.nextTokenId();
        bool zeroForOne = _zeroForOne(pool, feeCurrency);
        userMintPosition(pool, lpUser, lpUser, SKEW_TICK_LOWER, SKEW_TICK_UPPER, MINT_LIQUIDITY);

        (SwapResult memory result,, uint256 expectedFee) =
            _swapExactOutFee(pool, feeCurrency, zeroForOne, SKEW_EXACT_OUT_AMOUNT);
        console2.log("[SwapFee: skewed liquidity exact-out]");
        swapLog(result, expectedFee);

        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(pool.toId(), feeCurrency), expectedFee, TEST_FEE_TOLERANCE, "wrong operator fee"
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
    // Round trip fee smoke test
    function test_roundTrip_accruesFees() public {
        Balances memory beforeRoundTrip = _balances();
        (SwapResult memory firstResult, uint256 firstExpectedOperatorFee) = _swapExactInFee(true, baseCurrency0SwapAmount);
        console2.log("[SwapFee: round trip first leg]");
        swapLog(firstResult, firstExpectedOperatorFee);
        assertFee(firstResult, firstExpectedOperatorFee);

        uint256 currency1Received = firstResult.currency1Received;
        (SwapResult memory secondResult, uint256 secondExpectedOperatorFee) =
            _swapExactInFee(false, uint128(currency1Received));
        console2.log("[SwapFee: round trip second leg]");
        swapLog(secondResult, secondExpectedOperatorFee);
        assertFee(secondResult, secondExpectedOperatorFee);

        Balances memory afterRoundTrip = _balances();
        uint256 currency0Loss = beforeRoundTrip.swapperCurrency0 - afterRoundTrip.swapperCurrency0;
        uint256 expectedTotalOperatorFee = firstExpectedOperatorFee + secondExpectedOperatorFee;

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
        assertAccruedFee(expectedTotalOperatorFee, MIXED_SWAP_FEE_TOLERANCE);
    }
}
