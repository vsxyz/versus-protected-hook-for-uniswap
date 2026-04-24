// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;
import {Ownable} from "@openzeppelin-contracts/access/Ownable.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {CustomRevert} from "@uniswap/v4-core/src/libraries/CustomRevert.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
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
    function test_initialize_missingFeeCurrency() public {
        (VersusProtectedHook freshHook, PoolKey memory freshKey) = deployHook(freshDeployer, freshProtocol, freshOperator);
        PoolId freshPoolId = freshKey.toId();

        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(freshHook),
                IHooks.afterInitialize.selector,
                abi.encodeWithSelector(Errors.PoolFeeCurrencyNotConfigured.selector, freshPoolId),
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
        manager.initialize(freshKey, SQRT_PRICE_600);

        (Currency configuredFeeCurrency, bool isConfigured) = freshHook.poolFeeCurrency(freshPoolId);
        assertFalse(isConfigured, "fee currency should remain unconfigured");
        assertTrue(configuredFeeCurrency == Currency.wrap(address(0)), "unconfigured fee currency should be zero");
    }
    function test_initialize_invalidFeeCurrency() public {
        (VersusProtectedHook freshHook, PoolKey memory freshKey) = deployHook(freshDeployer, freshProtocol, freshOperator);
        Currency invalidFeeCurrency = Currency.wrap(makeAddr("invalidFeeCurrency"));
        PoolId freshPoolId = freshKey.toId();

        vm.prank(freshHook.owner());
        freshHook.setPoolFeeCurrency(freshPoolId, invalidFeeCurrency);

        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(freshHook),
                IHooks.afterInitialize.selector,
                abi.encodeWithSelector(
                    Errors.InvalidPoolFeeCurrency.selector,
                    freshPoolId,
                    invalidFeeCurrency,
                    freshKey.currency0,
                    freshKey.currency1
                ),
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
        manager.initialize(freshKey, SQRT_PRICE_600);
    }
    function test_initialize_canRecoverPreInitFeeCurrency() public {
        (VersusProtectedHook freshHook, PoolKey memory freshKey) = deployHook(freshDeployer, freshProtocol, freshOperator);
        Currency invalidFeeCurrency = Currency.wrap(makeAddr("invalidFeeCurrency"));
        PoolId freshPoolId = freshKey.toId();

        vm.startPrank(freshHook.owner());
        freshHook.setPoolFeeCurrency(freshPoolId, invalidFeeCurrency);
        freshHook.setPoolFeeCurrency(freshPoolId, freshKey.currency0);
        vm.stopPrank();

        (Currency configuredFeeCurrency, bool isConfigured) = freshHook.poolFeeCurrency(freshPoolId);
        assertTrue(isConfigured, "fee currency should remain configured");
        assertTrue(configuredFeeCurrency == freshKey.currency0, "fee currency should be recoverable before initialize");

        manager.initialize(freshKey, SQRT_PRICE_600);
    }
    function test_initialize_storedLpFee() public {
        (VersusProtectedHook freshHook, PoolKey memory freshKey) = deployHook(freshDeployer, freshProtocol, freshOperator);
        PoolId freshPoolId = freshKey.toId();

        vm.prank(freshHook.owner());
        freshHook.setPoolFeeCurrency(freshPoolId, freshKey.currency0);

        manager.initialize(freshKey, SQRT_PRICE_600);

        (,, uint24 protocolFeePacked, uint24 storedLpFee) = manager.getSlot0(freshPoolId);
        assertEq(protocolFeePacked, 0, "protocol fee should start at zero");
        assertEq(storedLpFee, freshHook.TOTAL_FEE_PIPS(), "stored LP fee should seed from hook total fee");
    }
    function test_basePool_initialFeeState() public view {
        (,, uint24 protocolFee, uint24 storedLpFee) = manager.getSlot0(key.toId());
        (Currency configuredFeeToken, bool isConfigured) = feeHook.FEE_TOKEN(key.toId());

        assertTrue(isConfigured, "fee token should be configured");
        assertTrue(configuredFeeToken == feeToken, "fee token mismatch");
        assertEq(feeHook.lpFeePipsForSwap(key, true), getLpFeePips(true), "input-side LP fee mismatch");
        assertEq(feeHook.lpFeePipsForSwap(key, false), getLpFeePips(false), "output-side LP fee mismatch");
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
