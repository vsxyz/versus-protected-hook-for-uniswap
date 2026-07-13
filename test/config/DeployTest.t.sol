// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;
import {Ownable} from "@openzeppelin-contracts/access/Ownable.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {VersusProtectedHook} from "../../src/VersusProtectedHook.sol";
import {Errors} from "../../src/abstract/Errors.sol";
import {BaseTest} from "../BaseTest.sol";
import {HookMiner} from "../utils/HookMiner.sol";

contract DeployTest is BaseTest {
    using StateLibrary for IPoolManager;

    address freshDeployer = makeAddr("freshDeployer");
    address freshOperator = makeAddr("freshOperator");
    address freshProtocol = makeAddr("freshProtocol");
    // A fresh pool initializes without any fee-currency configuration and seeds its stored LP fee.
    function test_initialize_storedLpFee() public {
        (VersusProtectedHook freshHook, PoolKey memory freshKey) = deployHook(freshDeployer, freshProtocol, freshOperator);
        PoolId freshPoolId = freshKey.toId();

        manager.initialize(freshKey, SQRT_PRICE_600);

        (,, uint24 protocolFeePacked, uint24 storedLpFee) = manager.getSlot0(freshPoolId);
        assertEq(protocolFeePacked, 0, "protocol fee should start at zero");
        assertEq(storedLpFee, freshHook.TOTAL_FEE_PIPS(), "stored LP fee should seed from hook total fee");
    }
    function test_basePool_initialFeeState() public view {
        (,, uint24 protocolFee, uint24 storedLpFee) = manager.getSlot0(key.toId());

        assertEq(feeHook.lpFeePipsForSwap(true), getLpFeePips(true), "exact-input LP fee mismatch");
        assertEq(feeHook.lpFeePipsForSwap(false), getLpFeePips(false), "exact-output LP fee mismatch");
        assertEq(protocolFee, 0, "protocol fee should start at zero");
        assertEq(storedLpFee, INITIAL_TOTAL_FEE_PIPS, "stored LP fee mismatch");
    }
    function test_ctor_zeroProtocol() public {
        (, bytes32 salt) = HookMiner.find(
            freshDeployer,
            HOOK_FLAGS,
            type(VersusProtectedHook).creationCode,
            abi.encode(
                address(manager),
                freshDeployer,
                address(0),
                freshOperator,
                DEFAULT_LP_SHARES,
                DEFAULT_PROTOCOL_SHARES,
                DEFAULT_OPERATOR_SHARES,
                INITIAL_TOTAL_FEE_PIPS
            )
        );

        vm.expectRevert(Errors.InvalidRecipient.selector);
        vm.prank(freshDeployer, freshDeployer);
        new VersusProtectedHook{salt: salt}(
            manager,
            freshDeployer,
            address(0),
            freshOperator,
            DEFAULT_LP_SHARES,
            DEFAULT_PROTOCOL_SHARES,
            DEFAULT_OPERATOR_SHARES,
            INITIAL_TOTAL_FEE_PIPS
        );
    }
    function test_ctor_zeroOperator() public {
        (, bytes32 salt) = HookMiner.find(
            freshDeployer,
            HOOK_FLAGS,
            type(VersusProtectedHook).creationCode,
            abi.encode(
                address(manager),
                freshDeployer,
                freshProtocol,
                address(0),
                DEFAULT_LP_SHARES,
                DEFAULT_PROTOCOL_SHARES,
                DEFAULT_OPERATOR_SHARES,
                INITIAL_TOTAL_FEE_PIPS
            )
        );

        vm.expectRevert(Errors.InvalidRecipient.selector);
        vm.prank(freshDeployer, freshDeployer);
        new VersusProtectedHook{salt: salt}(
            manager,
            freshDeployer,
            freshProtocol,
            address(0),
            DEFAULT_LP_SHARES,
            DEFAULT_PROTOCOL_SHARES,
            DEFAULT_OPERATOR_SHARES,
            INITIAL_TOTAL_FEE_PIPS
        );
    }
    function test_ctor_zeroOwner() public {
        (, bytes32 salt) = HookMiner.find(
            freshDeployer,
            HOOK_FLAGS,
            type(VersusProtectedHook).creationCode,
            abi.encode(
                address(manager),
                address(0),
                freshProtocol,
                freshOperator,
                DEFAULT_LP_SHARES,
                DEFAULT_PROTOCOL_SHARES,
                DEFAULT_OPERATOR_SHARES,
                INITIAL_TOTAL_FEE_PIPS
            )
        );

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableInvalidOwner.selector, address(0)));
        vm.prank(freshDeployer, freshDeployer);
        new VersusProtectedHook{salt: salt}(
            manager,
            address(0),
            freshProtocol,
            freshOperator,
            DEFAULT_LP_SHARES,
            DEFAULT_PROTOCOL_SHARES,
            DEFAULT_OPERATOR_SHARES,
            INITIAL_TOTAL_FEE_PIPS
        );
    }
    function test_ctor_totalFeePipsMismatch() public {
        uint24 mismatchedTotalFeePips = 3000; // default shares sum to 2500
        uint256 expectedTotalShares = DEFAULT_LP_SHARES + DEFAULT_PROTOCOL_SHARES + DEFAULT_OPERATOR_SHARES;

        (, bytes32 salt) = HookMiner.find(
            freshDeployer,
            HOOK_FLAGS,
            type(VersusProtectedHook).creationCode,
            abi.encode(
                address(manager),
                freshDeployer,
                freshProtocol,
                freshOperator,
                DEFAULT_LP_SHARES,
                DEFAULT_PROTOCOL_SHARES,
                DEFAULT_OPERATOR_SHARES,
                mismatchedTotalFeePips
            )
        );

        vm.expectRevert(
            abi.encodeWithSelector(Errors.TotalFeePipsMismatch.selector, mismatchedTotalFeePips, expectedTotalShares)
        );
        vm.prank(freshDeployer, freshDeployer);
        new VersusProtectedHook{salt: salt}(
            manager,
            freshDeployer,
            freshProtocol,
            freshOperator,
            DEFAULT_LP_SHARES,
            DEFAULT_PROTOCOL_SHARES,
            DEFAULT_OPERATOR_SHARES,
            mismatchedTotalFeePips
        );
    }
}
