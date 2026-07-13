// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Errors} from "../../src/abstract/Errors.sol";
import {BaseTest} from "../BaseTest.sol";
import {PositionConfig} from "v4-periphery/test/shared/PositionConfig.sol";

contract ProtocolFeeTest is BaseTest {
    uint128 private constant BASE_SWAP_AMOUNT = 1e18;
    uint256 private constant PROTOCOL_LP_SHARES = 1666;
    uint256 private constant PROTOCOL_PROTOCOL_SHARES = 417;
    uint256 private constant PROTOCOL_OPERATOR_SHARES = 417;

    function test_protocolFee_accruesWithoutPush() public {
        _setupProtocolFeeHook();

        (SwapResult memory result, uint256 expectedOperatorFee) = _swapExactInFee(true, BASE_SWAP_AMOUNT);
        uint256 expectedProtocolFee = _assertProtocolAccrual(result, expectedOperatorFee);

        assertGt(expectedProtocolFee, 0, "protocol fee should accrue");
        assertEq(_feeTokenProtocolGain(result), 0, "protocol wallet should not receive during swap");
        assertApproxEqAbs(
            feeHook.protocolFeeAccrued(key.toId(), feeToken),
            expectedProtocolFee,
            TEST_FEE_TOLERANCE,
            "wrong protocol accrual"
        );
        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(key.toId(), feeToken),
            expectedOperatorFee,
            TEST_FEE_TOLERANCE,
            "wrong operator accrual"
        );
    }

    function test_claimProtocolFee_clearsAccrual() public {
        _setupProtocolFeeHook();

        (SwapResult memory result, uint256 expectedOperatorFee) = _swapExactInFee(true, BASE_SWAP_AMOUNT);
        uint256 expectedProtocolFee = _assertProtocolAccrual(result, expectedOperatorFee);
        uint256 operatorAccruedBefore = feeHook.operatorFeeAccrued(key.toId(), feeToken);

        uint256 claimed = _claimProtocolFee(feeToken);

        assertApproxEqAbs(claimed, expectedProtocolFee, TEST_FEE_TOLERANCE, "wrong claimed protocol fee");
        assertEq(feeHook.protocolFeeAccrued(key.toId(), feeToken), 0, "protocol fee should clear");
        assertEq(feeHook.operatorFeeAccrued(key.toId(), feeToken), operatorAccruedBefore, "operator accrual changed");
        assertEq(feeToken.balanceOf(hook), operatorAccruedBefore, "hook should retain only operator fee");
    }

    function test_claimProtocolFees_batch() public {
        _setupProtocolFeeHook();

        // Opposite exact-input swaps accrue protocol fees in different currencies.
        (SwapResult memory firstResult,) = _swapExactInFee(true, BASE_SWAP_AMOUNT); // fee in currency1
        uint256 firstHookFee = _feeTokenHookGain(firstResult);
        (uint256 currency1ProtocolFee,) = feeHook.splitHookFeeAmount(firstHookFee);

        (SwapResult memory secondResult,) = _swapExactInFee(false, BASE_SWAP_AMOUNT); // fee in currency0
        uint256 secondHookFee = _feeTokenHookGain(secondResult);
        (uint256 currency0ProtocolFee,) = feeHook.splitHookFeeAmount(secondHookFee);

        assertApproxEqAbs(
            feeHook.protocolFeeAccrued(key.toId(), currency1),
            currency1ProtocolFee,
            TEST_FEE_TOLERANCE,
            "wrong currency1 protocol accrual"
        );
        assertApproxEqAbs(
            feeHook.protocolFeeAccrued(key.toId(), currency0),
            currency0ProtocolFee,
            TEST_FEE_TOLERANCE,
            "wrong currency0 protocol accrual"
        );

        Currency[] memory currencies = new Currency[](2);
        currencies[0] = currency0;
        currencies[1] = currency1;
        uint256 currency0Before = currency0.balanceOf(admin);
        uint256 currency1Before = currency1.balanceOf(admin);

        uint256[] memory claimed = _claimProtocolFees(currencies);

        assertApproxEqAbs(claimed[0], currency0ProtocolFee, TEST_FEE_TOLERANCE, "wrong currency0 protocol claim");
        assertApproxEqAbs(claimed[1], currency1ProtocolFee, TEST_FEE_TOLERANCE, "wrong currency1 protocol claim");
        assertEq(currency0.balanceOf(admin) - currency0Before, claimed[0], "wrong admin currency0 balance");
        assertEq(currency1.balanceOf(admin) - currency1Before, claimed[1], "wrong admin currency1 balance");
        assertEq(feeHook.protocolFeeAccrued(key.toId(), currency0), 0, "currency0 protocol fee should clear");
        assertEq(feeHook.protocolFeeAccrued(key.toId(), currency1), 0, "currency1 protocol fee should clear");
    }

    function test_protocolFeesAccrued_batchRead() public {
        _setupProtocolFeeHook();

        (SwapResult memory result, uint256 expectedOperatorFee) = _swapExactInFee(true, BASE_SWAP_AMOUNT);
        uint256 expectedProtocolFee = _assertProtocolAccrual(result, expectedOperatorFee);

        Currency[] memory currencies = new Currency[](2);
        currencies[0] = feeToken;
        currencies[1] = nonFeeToken;

        uint256[] memory amounts = feeHook.protocolFeesAccrued(key.toId(), currencies);

        assertEq(amounts.length, 2, "wrong length");
        assertApproxEqAbs(amounts[0], expectedProtocolFee, TEST_FEE_TOLERANCE, "wrong protocol amount");
        assertEq(amounts[1], 0, "non-fee token accrued");
        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(key.toId(), feeToken),
            expectedOperatorFee,
            TEST_FEE_TOLERANCE,
            "wrong operator amount"
        );
    }

    function test_claimProtocolFee_onlyProtocol() public {
        _setupProtocolFeeHook();

        vm.expectRevert(Errors.Unauthorized.selector);
        vm.prank(operator);
        feeHook.claimProtocolFee(key.toId(), feeToken);

        vm.expectRevert(Errors.Unauthorized.selector);
        vm.prank(deployer);
        feeHook.claimProtocolFee(key.toId(), feeToken);
    }

    function test_claimProtocolFees_onlyProtocol() public {
        _setupProtocolFeeHook();

        Currency[] memory currencies = new Currency[](1);
        currencies[0] = feeToken;

        vm.expectRevert(Errors.Unauthorized.selector);
        vm.prank(makeAddr("notProtocol"));
        feeHook.claimProtocolFees(key.toId(), currencies);
    }

    function test_claimProtocolFee_noAccrual() public {
        _setupProtocolFeeHook();

        uint256 beforeBalance = feeToken.balanceOf(admin);

        vm.prank(admin);
        uint256 claimed = feeHook.claimProtocolFee(key.toId(), feeToken);

        assertEq(claimed, 0, "claim should return zero");
        assertEq(feeToken.balanceOf(admin), beforeBalance, "protocol balance should not change");
    }

    function test_setProtocol_redirectsProtocolClaim() public {
        _setupProtocolFeeHook();

        (SwapResult memory result, uint256 expectedOperatorFee) = _swapExactInFee(true, BASE_SWAP_AMOUNT);
        uint256 expectedProtocolFee = _assertProtocolAccrual(result, expectedOperatorFee);
        address oldProtocol = admin;
        address newProtocol = makeAddr("newProtocol");

        userSetProtocol(deployer, newProtocol);

        vm.expectRevert(Errors.Unauthorized.selector);
        vm.prank(oldProtocol);
        feeHook.claimProtocolFee(key.toId(), feeToken);

        uint256 beforeBalance = feeToken.balanceOf(newProtocol);
        vm.prank(newProtocol);
        uint256 claimed = feeHook.claimProtocolFee(key.toId(), feeToken);

        assertApproxEqAbs(claimed, expectedProtocolFee, TEST_FEE_TOLERANCE, "wrong redirected claim");
        assertEq(feeToken.balanceOf(newProtocol) - beforeBalance, claimed, "wrong new protocol balance");
        assertEq(feeHook.protocolFeeAccrued(key.toId(), feeToken), 0, "protocol fee should clear");
    }

    function test_protocolFee_exactOutputAccrues() public {
        _setupProtocolFeeHook();

        (SwapResult memory result,, uint256 expectedOperatorFee) = _swapExactOutFee(false, BASE_SWAP_AMOUNT);
        uint256 expectedProtocolFee = _assertProtocolAccrual(result, expectedOperatorFee);

        assertGt(expectedProtocolFee, 0, "protocol fee should accrue");
        assertApproxEqAbs(
            feeHook.protocolFeeAccrued(key.toId(), feeToken),
            expectedProtocolFee,
            TEST_FEE_TOLERANCE,
            "wrong exact-output protocol accrual"
        );
        assertApproxEqAbs(
            feeHook.operatorFeeAccrued(key.toId(), feeToken),
            expectedOperatorFee,
            TEST_FEE_TOLERANCE,
            "wrong exact-output operator accrual"
        );
    }

    function _setupProtocolFeeHook() internal {
        (feeHook, key) = deployHook(
            deployer,
            admin,
            operator,
            PROTOCOL_LP_SHARES,
            PROTOCOL_PROTOCOL_SHARES,
            PROTOCOL_OPERATOR_SHARES,
            INITIAL_TOTAL_FEE_PIPS
        );
        hook = address(feeHook);
        basePoolId = PoolId.unwrap(key.toId());
        basePoolTickSpacing = BASE_TICK_SPACING;
        basePoolUsesConfiguredEnv = false;
        basePoolSeedsBalances = true;
        basePoolLiveTick = 0;

        // Placeholders; the fee currency is derived per swap by the swap-fee helpers.
        feeToken = currency0;
        nonFeeToken = currency1;

        manager.initialize(key, SQRT_PRICE_600);

        positionConfig = PositionConfig({poolKey: key, tickLower: TICK_LOWER, tickUpper: TICK_UPPER});
        lpTokenId = posm.nextTokenId();

        deal(Currency.unwrap(currency0), lpUser, 12_000_000e18);
        deal(Currency.unwrap(currency1), lpUser, 20_000e18);
        deal(Currency.unwrap(currency0), swapper, 6_000_000e18);
        deal(Currency.unwrap(currency1), swapper, 10_000e18);

        _approve(lpUser, currency0, currency1);
        _approve(swapper, currency0, currency1);
        userMintPosition(lpUser, lpUser, TICK_LOWER, TICK_UPPER, MINT_LIQUIDITY);
    }

    function _assertProtocolAccrual(SwapResult memory result, uint256 expectedOperatorFee)
        internal
        view
        returns (uint256 expectedProtocolFee)
    {
        uint256 actualHookFee = _feeTokenHookGain(result);
        (uint256 splitProtocolFee, uint256 splitOperatorFee) = feeHook.splitHookFeeAmount(actualHookFee);
        expectedProtocolFee = splitProtocolFee;

        assertApproxEqAbs(splitOperatorFee, expectedOperatorFee, TEST_FEE_TOLERANCE, "wrong operator split");
        assertEq(feeHook.operatorFeeAccrued(key.toId(), nonFeeToken), 0, "non-fee operator accrual");
        assertEq(feeHook.protocolFeeAccrued(key.toId(), nonFeeToken), 0, "non-fee protocol accrual");
        assertApproxEqAbs(
            actualHookFee,
            expectedProtocolFee + splitOperatorFee,
            TEST_FEE_TOLERANCE,
            "hook did not receive full fee"
        );
        assertEq(_nonFeeTokenHookGain(result), 0, "hook should not receive non-fee token");
    }

    function _claimProtocolFee(Currency currency) internal returns (uint256 claimedAmount) {
        address protocolWallet = feeHook.PROTOCOL_WALLET();
        uint256 beforeBalance = currency.balanceOf(protocolWallet);

        vm.prank(protocolWallet);
        claimedAmount = feeHook.claimProtocolFee(key.toId(), currency);

        assertEq(currency.balanceOf(protocolWallet) - beforeBalance, claimedAmount, "single claim balance mismatch");
    }

    function _claimProtocolFees(Currency[] memory currencies) internal returns (uint256[] memory claimedAmounts) {
        vm.prank(feeHook.PROTOCOL_WALLET());
        claimedAmounts = feeHook.claimProtocolFees(key.toId(), currencies);
    }

    function _feeTokenHookGain(SwapResult memory result) internal view returns (uint256) {
        return feeToken == currency0 ? result.hookCurrency0Gain : result.hookCurrency1Gain;
    }

    function _nonFeeTokenHookGain(SwapResult memory result) internal view returns (uint256) {
        return feeToken == currency0 ? result.hookCurrency1Gain : result.hookCurrency0Gain;
    }

    function _feeTokenProtocolGain(SwapResult memory result) internal view returns (uint256) {
        return feeToken == currency0 ? result.adminCurrency0Gain : result.adminCurrency1Gain;
    }
}
