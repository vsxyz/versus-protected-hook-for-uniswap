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
        (SwapResult memory firstResult, uint256 firstFee) = _swapExactInFee(true, BASE_SWAP_AMOUNT);
        console2.log("[OperatorFee: batch accrued first swap]");
        swapLog(firstResult, firstFee);
        (SwapResult memory secondResult, uint256 secondFee) = _swapExactInFee(false, BASE_SWAP_AMOUNT);
        console2.log("[OperatorFee: batch accrued second swap]");
        swapLog(secondResult, secondFee);

        Currency[] memory currencies = new Currency[](2);
        currencies[0] = feeToken;
        currencies[1] = nonFeeToken;

        uint256[] memory amounts = feeHook.operatorFeesAccrued(key.toId(), currencies);

        assertEq(amounts.length, 2, "wrong length");
        assertApproxEqAbs(amounts[0], firstFee + secondFee, TEST_FEE_TOLERANCE, "wrong fee accrual");
        assertEq(amounts[1], 0, "non-fee token accrued");
    }
    function test_claimOperatorFees_batch() public {
        (SwapResult memory firstResult, uint256 firstFee) = _swapExactInFee(true, BASE_SWAP_AMOUNT);
        console2.log("[OperatorFee: batch claim first swap]");
        swapLog(firstResult, firstFee);
        (SwapResult memory secondResult, uint256 secondFee) = _swapExactInFee(false, BASE_SWAP_AMOUNT);
        console2.log("[OperatorFee: batch claim second swap]");
        swapLog(secondResult, secondFee);

        uint256 beforeBalance = feeToken.balanceOf(operator);
        Currency[] memory currencies = new Currency[](2);
        currencies[0] = feeToken;
        currencies[1] = nonFeeToken;

        uint256[] memory claimed = claimOperatorFees(currencies);

        assertApproxEqAbs(claimed[0], firstFee + secondFee, TEST_FEE_TOLERANCE, "wrong claimed fee");
        assertEq(claimed[1], 0, "non-fee token claimed");
        assertEq(feeToken.balanceOf(operator) - beforeBalance, claimed[0], "wrong operator balance");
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
        Currency feeCurrency = feeToken;
        Currency btcb = Currency.wrap(BTCB);
        Currency eth = Currency.wrap(ETH);
        Currency usdc = Currency.wrap(USDC);
        PoolKey[3] memory pools;
        uint256[3] memory fees;
        pools[0] = createOrderedHookPool(
            btcb,
            feeCurrency,
            int24(120),
            SQRT_PRICE_1_OVER_70000,
            BTC_STABLE_TICK_LOWER,
            BTC_STABLE_TICK_UPPER,
            MINT_LIQUIDITY,
            feeCurrency
        );
        pools[1] = createOrderedHookPool(
            eth,
            feeCurrency,
            int24(120),
            SQRT_PRICE_2000,
            ETH_STABLE_TICK_LOWER,
            ETH_STABLE_TICK_UPPER,
            MINT_LIQUIDITY,
            feeCurrency
        );
        pools[2] = createOrderedHookPool(
            usdc,
            feeCurrency,
            int24(60),
            SQRT_PRICE_1_1,
            STABLE_TICK_LOWER,
            STABLE_TICK_UPPER,
            MINT_LIQUIDITY,
            feeCurrency
        );
        {
            (SwapResult memory result, uint256 fee) = _swapExactInFee(pools[0], feeCurrency, _zeroForOne(pools[0], btcb), 1e18);
            fees[0] = fee;
            console2.log("[OperatorFee: pool A exact-in claim]");
            swapLog(result, fee);
        }
        {
            (SwapResult memory result,, uint256 fee) =
                _swapExactOutFee(pools[1], feeCurrency, _zeroForOne(pools[1], eth), 1000e18);
            fees[1] = fee;
            console2.log("[OperatorFee: pool B exact-out claim]");
            swapLog(result, fee);
        }
        {
            (SwapResult memory result, uint256 fee) =
                _swapExactInFee(pools[2], feeCurrency, _zeroForOne(pools[2], feeCurrency), 1000e18);
            fees[2] = fee;
            console2.log("[OperatorFee: pool C exact-in claim]");
            swapLog(result, fee);
        }
        assertApproxEqAbs(
            claimOperatorFee(pools[0].toId(), feeCurrency), fees[0], TEST_FEE_TOLERANCE, "wrong pool A claim"
        );
        assertApproxEqAbs(
            claimOperatorFee(pools[1].toId(), feeCurrency), fees[1], TEST_FEE_TOLERANCE, "wrong pool B claim"
        );
        assertApproxEqAbs(
            claimOperatorFee(pools[2].toId(), feeCurrency), fees[2], TEST_FEE_TOLERANCE, "wrong pool C claim"
        );
        assertEq(feeHook.operatorFeeAccrued(pools[0].toId(), feeCurrency), 0, "pool A fee should clear");
        assertEq(feeHook.operatorFeeAccrued(pools[1].toId(), feeCurrency), 0, "pool B fee should clear");
        assertEq(feeHook.operatorFeeAccrued(pools[2].toId(), feeCurrency), 0, "pool C fee should clear");
    }
    function test_feeCurrencySwitch_preserves() public {
        Currency oldFeeToken = feeToken;
        (SwapResult memory firstResult, uint256 firstFee) = _swapExactInFee(true, BASE_SWAP_AMOUNT);
        console2.log("[OperatorFee: fee currency switch old token]");
        swapLog(firstResult, firstFee);

        uint256 firstAccrued = feeHook.operatorFeeAccrued(key.toId(), oldFeeToken);
        assertApproxEqAbs(firstAccrued, firstFee, TEST_FEE_TOLERANCE, "wrong first accrual");
        Currency newFeeToken = oldFeeToken == currency0 ? currency1 : currency0;
        bool newFeeTokenIsInput = newFeeToken == currency0;
        userSetPoolFeeCurrency(deployer, key.toId(), newFeeToken);
        feeToken = newFeeToken;
        nonFeeToken = newFeeToken == currency0 ? currency1 : currency0;

        (SwapResult memory secondResult, uint256 secondFee) = _swapExactInFee(newFeeTokenIsInput, BASE_SWAP_AMOUNT);
        console2.log("[OperatorFee: fee currency switch new token]");
        swapLog(secondResult, secondFee);

        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(key.toId(), oldFeeToken), firstAccrued, TEST_FEE_TOLERANCE, "old fee changed"
        );
        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(key.toId(), newFeeToken), secondFee, TEST_FEE_TOLERANCE, "new fee wrong"
        );

        Currency[] memory currencies = new Currency[](2);
        currencies[0] = oldFeeToken;
        currencies[1] = newFeeToken;
        uint256[] memory claimed = claimOperatorFees(currencies);

        assertApproxEqAbs(claimed[0], firstAccrued, TEST_FEE_TOLERANCE, "wrong old fee claim");
        assertApproxEqAbs(claimed[1], secondFee, TEST_FEE_TOLERANCE, "wrong new fee claim");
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
