// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {Ownable} from "@openzeppelin-contracts/access/Ownable.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {Errors} from "../../src/abstract/Errors.sol";
import {BaseTest} from "../BaseTest.sol";

contract ConfigTest is BaseTest {
    // The hook fee is charged on the unspecified currency, so the LP fee depends only on the swap
    // type: exact input -> hook fee on output -> simple LP share; exact output -> adjusted LP fee.
    function test_lpFeePips_byExactType() public view {
        assertEq(feeHook.lpFeePipsForSwap(true), getLpFeePips(true), "exact-input LP fee should use simple share");
        assertEq(feeHook.lpFeePipsForSwap(false), getLpFeePips(false), "exact-output LP fee should be adjusted");
    }
    function test_setProtocol() public {
        address newProtocol = makeAddr("newProtocol");

        userSetProtocol(deployer, newProtocol);

        assertEq(feeHook.PROTOCOL_WALLET(), newProtocol, "protocol wallet should update");
    }
    function test_setProtocol_zeroAddress() public {
        vm.expectRevert(Errors.InvalidRecipient.selector);
        userSetProtocol(deployer, address(0));
    }
    function test_setProtocol_onlyOwner() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, lpUser));
        userSetProtocol(lpUser, makeAddr("newProtocol"));
    }
    function test_setOperator() public {
        address newOperator = makeAddr("newOperator");

        userSetOperator(deployer, newOperator);

        assertEq(feeHook.OPERATOR_WALLET(), operator, "operator should remain until accept");
        assertEq(feeHook.PENDING_OPERATOR(), newOperator, "pending operator should be set");
    }
    function test_setOperator_requiresAcceptToRedirectClaim() public {
        address newOperator = makeAddr("newOperator");

        _swapExactInFee(true, 1e18);
        uint256 accrued = feeHook.operatorFeeAccrued(key.toId(), feeToken);
        assertGt(accrued, 0, "operator fee should accrue before operator change");

        userSetOperator(deployer, newOperator);

        vm.expectRevert(Errors.Unauthorized.selector);
        vm.prank(newOperator);
        feeHook.claimOperatorFee(key.toId(), feeToken);

        uint256 claimedAmount = claimOperatorFee(feeToken);

        assertApproxEqAbs(claimedAmount, accrued, TEST_FEE_TOLERANCE, "wrong claim before accept");
        assertNoAccrual();
    }
    function test_acceptOperator_redirectsClaim() public {
        address newOperator = makeAddr("newOperator");

        _swapExactInFee(true, 1e18);
        uint256 accrued = feeHook.operatorFeeAccrued(key.toId(), feeToken);
        assertGt(accrued, 0, "operator fee should accrue before operator change");

        userSetOperator(deployer, newOperator);
        userAcceptOperator(newOperator);

        assertEq(feeHook.OPERATOR_WALLET(), newOperator, "operator should switch after accept");
        assertEq(feeHook.PENDING_OPERATOR(), address(0), "pending operator should clear after accept");

        vm.expectRevert(Errors.Unauthorized.selector);
        vm.prank(operator);
        feeHook.claimOperatorFee(key.toId(), feeToken);

        uint256 claimedAmount = claimOperatorFee(feeToken);

        assertApproxEqAbs(claimedAmount, accrued, TEST_FEE_TOLERANCE, "wrong redirected claim");
        assertNoAccrual();
    }
    function test_acceptOperator_redirectsBatchClaims() public {
        address newOperator = makeAddr("newOperator");

        (, uint256 expectedFee) = _swapExactInFee(true, 1e18);
        Currency[] memory currencies = new Currency[](2);
        currencies[0] = feeToken;
        currencies[1] = nonFeeToken;

        userSetOperator(deployer, newOperator);
        userAcceptOperator(newOperator);

        vm.expectRevert(Errors.Unauthorized.selector);
        vm.prank(operator);
        feeHook.claimOperatorFees(key.toId(), currencies);

        uint256 newOperatorBefore = feeToken.balanceOf(newOperator);
        uint256[] memory claimed = claimOperatorFees(currencies);

        assertApproxEqAbs(claimed[0], expectedFee, TEST_FEE_TOLERANCE, "wrong redirected batch claim");
        assertEq(claimed[1], 0, "non-fee token batch claim should be zero");
        assertEq(feeToken.balanceOf(newOperator) - newOperatorBefore, claimed[0], "wrong new operator balance");
        assertNoAccrual();
    }
    function test_setOperator_zeroAddress() public {
        vm.expectRevert(Errors.InvalidRecipient.selector);
        userSetOperator(deployer, address(0));
    }
    function test_setOperator_onlyOwner() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, admin));
        userSetOperator(admin, makeAddr("newOperator"));
    }
    function test_acceptOperator_onlyPendingOperator() public {
        address newOperator = makeAddr("newOperator");
        address intruder = makeAddr("intruder");

        userSetOperator(deployer, newOperator);

        vm.expectRevert(Errors.UnauthorizedPendingOperator.selector);
        vm.prank(intruder);
        feeHook.acceptOperator();
    }
    function test_onlyOwner_operatorCannotCall() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, operator));
        userSetProtocol(operator, makeAddr("newProtocol"));

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, operator));
        userSetOperator(operator, makeAddr("newOperator"));
    }
    function test_claimOperatorFee_ownerCannotClaim() public {
        _swapExactInFee(true, 1e18);

        vm.expectRevert(Errors.Unauthorized.selector);
        vm.prank(deployer);
        feeHook.claimOperatorFee(key.toId(), feeToken);

        Currency[] memory currencies = new Currency[](1);
        currencies[0] = feeToken;

        vm.expectRevert(Errors.Unauthorized.selector);
        vm.prank(deployer);
        feeHook.claimOperatorFees(key.toId(), currencies);
    }
    function test_transferOwnership_twoStep() public {
        address newOwner = makeAddr("newOwner");

        vm.prank(deployer);
        feeHook.transferOwnership(newOwner);
        assertEq(feeHook.owner(), deployer, "owner should not change until accept");
        assertEq(feeHook.pendingOwner(), newOwner, "pending owner should be set");
        vm.prank(newOwner);
        feeHook.acceptOwnership();

        assertEq(feeHook.owner(), newOwner, "owner should switch after accept");
        assertEq(feeHook.pendingOwner(), address(0), "pending owner should clear after accept");
    }
    function test_acceptOwnership_onlyPendingOwner() public {
        address newOwner = makeAddr("newOwner");
        address intruder = makeAddr("intruder");

        vm.prank(deployer);
        feeHook.transferOwnership(newOwner);

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, intruder));
        vm.prank(intruder);
        feeHook.acceptOwnership();
    }
    function test_pendingOwner_hasNoPowerBeforeAccept() public {
        address newOwner = makeAddr("newOwner");

        vm.prank(deployer);
        feeHook.transferOwnership(newOwner);

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, newOwner));
        userSetProtocol(newOwner, makeAddr("newProtocol"));
    }
    function test_transferOwnership_cancelPending() public {
        address newOwner = makeAddr("newOwner");

        vm.prank(deployer);
        feeHook.transferOwnership(newOwner);
        assertEq(feeHook.pendingOwner(), newOwner, "pending owner should be set");

        vm.prank(deployer);
        feeHook.transferOwnership(address(0));
        assertEq(feeHook.pendingOwner(), address(0), "pending owner should clear");
        assertEq(feeHook.owner(), deployer, "owner should remain unchanged");
    }
}
