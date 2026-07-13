// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {console2} from "forge-std/Test.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Errors} from "../../src/abstract/Errors.sol";
import {BaseTest} from "../BaseTest.sol";

contract OperatorFeeTest is BaseTest {
    uint128 private constant BASE_SWAP_AMOUNT = 1e18;
    function test_operatorFee_accruesAndClears() public {
        (SwapResult memory result, uint256 expectedFee) = _swapExactInFee(true, 1e18);
        console2.log("[OperatorFee: single accrue and clear]");
        swapLog(result, expectedFee);

        assertApproxEqAbs(feeHook.operatorFeeAccrued(key.toId(), feeToken), expectedFee,TEST_FEE_TOLERANCE, "wrong accrued fee");
        claimOperatorFee(feeToken);
        assertEq(feeHook.operatorFeeAccrued(key.toId(), feeToken), 0, "fee should clear");
    }
    function test_operatorFeesAccrued_batch() public {
        // Exact-input in opposite directions accrues fees in different currencies:
        // zeroForOne -> fee in currency1 (output); oneForZero -> fee in currency0 (output).
        (SwapResult memory firstResult, uint256 currency1Fee) = _swapExactInFee(true, BASE_SWAP_AMOUNT);
        console2.log("[OperatorFee: batch accrued first swap]");
        swapLog(firstResult, currency1Fee);
        (SwapResult memory secondResult, uint256 currency0Fee) = _swapExactInFee(false, BASE_SWAP_AMOUNT);
        console2.log("[OperatorFee: batch accrued second swap]");
        swapLog(secondResult, currency0Fee);

        Currency[] memory currencies = new Currency[](2);
        currencies[0] = currency0;
        currencies[1] = currency1;

        uint256[] memory amounts = feeHook.operatorFeesAccrued(key.toId(), currencies);

        assertEq(amounts.length, 2, "wrong length");
        assertApproxEqAbs(amounts[0], currency0Fee, TEST_FEE_TOLERANCE, "wrong currency0 accrual");
        assertApproxEqAbs(amounts[1], currency1Fee, TEST_FEE_TOLERANCE, "wrong currency1 accrual");
    }
    function test_claimOperatorFees_batch() public {
        (SwapResult memory firstResult, uint256 currency1Fee) = _swapExactInFee(true, BASE_SWAP_AMOUNT);
        console2.log("[OperatorFee: batch claim first swap]");
        swapLog(firstResult, currency1Fee);
        (SwapResult memory secondResult, uint256 currency0Fee) = _swapExactInFee(false, BASE_SWAP_AMOUNT);
        console2.log("[OperatorFee: batch claim second swap]");
        swapLog(secondResult, currency0Fee);

        uint256 currency0Before = currency0.balanceOf(operator);
        uint256 currency1Before = currency1.balanceOf(operator);
        Currency[] memory currencies = new Currency[](2);
        currencies[0] = currency0;
        currencies[1] = currency1;

        uint256[] memory claimed = claimOperatorFees(currencies);

        assertApproxEqAbs(claimed[0], currency0Fee, TEST_FEE_TOLERANCE, "wrong currency0 claim");
        assertApproxEqAbs(claimed[1], currency1Fee, TEST_FEE_TOLERANCE, "wrong currency1 claim");
        assertEq(currency0.balanceOf(operator) - currency0Before, claimed[0], "wrong operator currency0 balance");
        assertEq(currency1.balanceOf(operator) - currency1Before, claimed[1], "wrong operator currency1 balance");
        assertNoAccrual();
    }
    function test_accrued_duplicateCurrency() public {
        (SwapResult memory result, uint256 expectedFee) = _swapExactInFee(true, 1e18);
        console2.log("[OperatorFee: duplicate accrued currency]");
        swapLog(result, expectedFee);

        Currency[] memory currencies = new Currency[](2);
        currencies[0] = feeToken;
        currencies[1] = feeToken;

        uint256[] memory amounts = feeHook.operatorFeesAccrued(key.toId(), currencies);

        assertEq(amounts.length, 2, "wrong length");
        assertApproxEqAbs(amounts[0], expectedFee, TEST_FEE_TOLERANCE, "wrong first duplicate amount");
        assertApproxEqAbs(amounts[1], expectedFee, TEST_FEE_TOLERANCE, "wrong second duplicate amount");
    }
    function test_claim_duplicateCurrency() public {
        (SwapResult memory result, uint256 expectedFee) = _swapExactInFee(true, 1e18);
        console2.log("[OperatorFee: duplicate claim currency]");
        swapLog(result, expectedFee);

        uint256 beforeBalance = feeToken.balanceOf(operator);
        Currency[] memory currencies = new Currency[](2);
        currencies[0] = feeToken;
        currencies[1] = feeToken;

        uint256[] memory claimed = claimOperatorFees(currencies);

        assertApproxEqAbs(claimed[0], expectedFee, TEST_FEE_TOLERANCE, "wrong first duplicate claim");
        assertEq(claimed[1], 0, "second duplicate claim should be zero");
        assertEq(feeToken.balanceOf(operator) - beforeBalance, claimed[0], "wrong operator balance");
        assertNoAccrual();
    }
    function test_threePoolClaim() public {
        Currency btcb = Currency.wrap(BTCB);
        Currency eth = Currency.wrap(ETH);
        Currency usdc = Currency.wrap(USDC);
        Currency stable = currency0; // USDT on the default fork
        PoolKey[3] memory pools;
        uint256[3] memory fees;
        Currency[3] memory feeCurrencies;
        pools[0] = createOrderedHookPool(
            btcb, stable, int24(120), SQRT_PRICE_1_OVER_70000, BTC_STABLE_TICK_LOWER, BTC_STABLE_TICK_UPPER, MINT_LIQUIDITY
        );
        pools[1] = createOrderedHookPool(
            eth, stable, int24(120), SQRT_PRICE_2000, ETH_STABLE_TICK_LOWER, ETH_STABLE_TICK_UPPER, MINT_LIQUIDITY
        );
        pools[2] = createOrderedHookPool(
            usdc, stable, int24(60), SQRT_PRICE_1_1, STABLE_TICK_LOWER, STABLE_TICK_UPPER, MINT_LIQUIDITY
        );
        {
            (SwapResult memory result, uint256 fee) = _swapExactInFee(pools[0], _zeroForOne(pools[0], btcb), 1e18);
            fees[0] = fee;
            feeCurrencies[0] = feeToken;
            console2.log("[OperatorFee: pool A exact-in claim]");
            swapLog(result, fee);
        }
        {
            (SwapResult memory result,, uint256 fee) =
                _swapExactOutFee(pools[1], _zeroForOne(pools[1], eth), 1000e18);
            fees[1] = fee;
            feeCurrencies[1] = feeToken;
            console2.log("[OperatorFee: pool B exact-out claim]");
            swapLog(result, fee);
        }
        {
            (SwapResult memory result, uint256 fee) =
                _swapExactInFee(pools[2], _zeroForOne(pools[2], stable), 1000e18);
            fees[2] = fee;
            feeCurrencies[2] = feeToken;
            console2.log("[OperatorFee: pool C exact-in claim]");
            swapLog(result, fee);
        }
        assertApproxEqAbs(
            claimOperatorFee(pools[0].toId(), feeCurrencies[0]), fees[0], TEST_FEE_TOLERANCE, "wrong pool A claim"
        );
        assertApproxEqAbs(
            claimOperatorFee(pools[1].toId(), feeCurrencies[1]), fees[1], TEST_FEE_TOLERANCE, "wrong pool B claim"
        );
        assertApproxEqAbs(
            claimOperatorFee(pools[2].toId(), feeCurrencies[2]), fees[2], TEST_FEE_TOLERANCE, "wrong pool C claim"
        );
        assertEq(feeHook.operatorFeeAccrued(pools[0].toId(), feeCurrencies[0]), 0, "pool A fee should clear");
        assertEq(feeHook.operatorFeeAccrued(pools[1].toId(), feeCurrencies[1]), 0, "pool B fee should clear");
        assertEq(feeHook.operatorFeeAccrued(pools[2].toId(), feeCurrencies[2]), 0, "pool C fee should clear");
    }
    // Fees accrue independently per currency; accruing in one currency never disturbs the other.
    function test_multiCurrencyAccrual_preserved() public {
        (SwapResult memory firstResult, uint256 currency1Fee) = _swapExactInFee(true, BASE_SWAP_AMOUNT);
        console2.log("[OperatorFee: multi-currency first (currency1)]");
        swapLog(firstResult, currency1Fee);

        uint256 currency1Accrued = feeHook.operatorFeeAccrued(key.toId(), currency1);
        assertApproxEqAbs(currency1Accrued, currency1Fee, TEST_FEE_TOLERANCE, "wrong currency1 accrual");

        (SwapResult memory secondResult, uint256 currency0Fee) = _swapExactInFee(false, BASE_SWAP_AMOUNT);
        console2.log("[OperatorFee: multi-currency second (currency0)]");
        swapLog(secondResult, currency0Fee);

        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(key.toId(), currency1), currency1Accrued, TEST_FEE_TOLERANCE, "currency1 changed"
        );
        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(key.toId(), currency0), currency0Fee, TEST_FEE_TOLERANCE, "wrong currency0 accrual"
        );

        Currency[] memory currencies = new Currency[](2);
        currencies[0] = currency1;
        currencies[1] = currency0;
        uint256[] memory claimed = claimOperatorFees(currencies);

        assertApproxEqAbs(claimed[0], currency1Fee, TEST_FEE_TOLERANCE, "wrong currency1 claim");
        assertApproxEqAbs(claimed[1], currency0Fee, TEST_FEE_TOLERANCE, "wrong currency0 claim");
        assertNoAccrual();
    }
    function test_claimOperatorFee_noAccrual() public {
        uint256 operatorBefore = feeToken.balanceOf(operator);

        vm.prank(operator);
        uint256 claimed = feeHook.claimOperatorFee(key.toId(), feeToken);

        assertEq(claimed, 0, "claim should return zero");
        assertEq(feeToken.balanceOf(operator), operatorBefore, "operator balance should not change");
    }
    function test_claimOperatorFee_onlyOperator() public {
        vm.expectRevert(Errors.Unauthorized.selector);
        vm.prank(admin);
        feeHook.claimOperatorFee(key.toId(), feeToken);
    }
    function test_claimOperatorFees_onlyOperator() public {
        address unknownOperator = makeAddr("unknownOperator");
        Currency[] memory currencies = new Currency[](1);
        currencies[0] = feeToken;

        vm.expectRevert(Errors.Unauthorized.selector);
        vm.prank(unknownOperator);
        feeHook.claimOperatorFees(key.toId(), currencies);
    }
    function test_operatorFeesAccrued_emptyArray() public view {
        Currency[] memory currencies = new Currency[](0);
        uint256[] memory amounts = feeHook.operatorFeesAccrued(key.toId(), currencies);

        assertEq(amounts.length, 0, "empty accrued query should return empty array");
    }
    function test_claimOperatorFees_emptyArray() public {
        Currency[] memory currencies = new Currency[](0);
        uint256[] memory claimed = claimOperatorFees(currencies);

        assertEq(claimed.length, 0, "empty claim should return empty array");
    }
}
