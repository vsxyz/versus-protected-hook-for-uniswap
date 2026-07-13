// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ImmutableState} from "v4-periphery/src/base/ImmutableState.sol";
import {BaseHook} from "v4-periphery/src/utils/BaseHook.sol";
import {BaseTest} from "../BaseTest.sol";

contract HookCallTest is BaseTest {
    address alice;

    function setUp() public override {
        super.setUp();
        alice = makeAddr("alice");
    }
    function test_afterInitialize_notPoolManager() public {
        vm.prank(alice);
        vm.expectRevert(ImmutableState.NotPoolManager.selector);
        IHooks(hook).afterInitialize(alice, key, 0, 0);
    }
    function test_afterAddLiquidity_notPoolManager() public {
        vm.prank(alice);
        vm.expectRevert(ImmutableState.NotPoolManager.selector);
        IHooks(hook)
            .afterAddLiquidity(
                alice,
                key,
                IPoolManager.ModifyLiquidityParams({
                    tickLower: TICK_LOWER, tickUpper: TICK_UPPER, liquidityDelta: 1000, salt: bytes32(0)
                }),
                BalanceDelta.wrap(0),
                BalanceDelta.wrap(0),
                ""
            );
    }
    function test_beforeSwap_notPoolManager() public {
        vm.prank(alice);
        vm.expectRevert(ImmutableState.NotPoolManager.selector);
        IHooks(hook)
            .beforeSwap(
                alice,
                key,
                IPoolManager.SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}),
                ""
            );
    }
    function test_afterSwap_notPoolManager() public {
        vm.prank(alice);
        vm.expectRevert(ImmutableState.NotPoolManager.selector);
        IHooks(hook)
            .afterSwap(
                alice,
                key,
                IPoolManager.SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0}),
                BalanceDelta.wrap(0),
                ""
            );
    }
    function test_beforeInitialize_notImplemented() public {
        vm.prank(address(manager));
        vm.expectRevert(BaseHook.HookNotImplemented.selector);
        IHooks(hook).beforeInitialize(address(manager), key, 0);
    }
    function test_beforeAddLiquidity_notImplemented() public {
        vm.prank(address(manager));
        vm.expectRevert(BaseHook.HookNotImplemented.selector);
        IHooks(hook)
            .beforeAddLiquidity(
                address(manager),
                key,
                IPoolManager.ModifyLiquidityParams({
                    tickLower: TICK_LOWER, tickUpper: TICK_UPPER, liquidityDelta: 1000, salt: bytes32(0)
                }),
                ""
            );
    }
    function test_afterAddLiquidity_notImplemented() public {
        vm.prank(address(manager));
        vm.expectRevert(BaseHook.HookNotImplemented.selector);
        IHooks(hook)
            .afterAddLiquidity(
                address(manager),
                key,
                IPoolManager.ModifyLiquidityParams({
                    tickLower: TICK_LOWER, tickUpper: TICK_UPPER, liquidityDelta: 1000, salt: bytes32(0)
                }),
                BalanceDelta.wrap(0),
                BalanceDelta.wrap(0),
                ""
            );
    }
    function test_beforeRemoveLiquidity_notImplemented() public {
        vm.prank(address(manager));
        vm.expectRevert(BaseHook.HookNotImplemented.selector);
        IHooks(hook)
            .beforeRemoveLiquidity(
                address(manager),
                key,
                IPoolManager.ModifyLiquidityParams({
                    tickLower: TICK_LOWER, tickUpper: TICK_UPPER, liquidityDelta: -1000, salt: bytes32(0)
                }),
                ""
            );
    }
    function test_afterRemoveLiquidity_notImplemented() public {
        vm.prank(address(manager));
        vm.expectRevert(BaseHook.HookNotImplemented.selector);
        IHooks(hook)
            .afterRemoveLiquidity(
                address(manager),
                key,
                IPoolManager.ModifyLiquidityParams({
                    tickLower: TICK_LOWER, tickUpper: TICK_UPPER, liquidityDelta: -1000, salt: bytes32(0)
                }),
                BalanceDelta.wrap(0),
                BalanceDelta.wrap(0),
                ""
            );
    }
    function test_beforeDonate_notImplemented() public {
        vm.prank(address(manager));
        vm.expectRevert(BaseHook.HookNotImplemented.selector);
        IHooks(hook).beforeDonate(address(manager), key, 0, 0, "");
    }
    function test_afterDonate_notImplemented() public {
        vm.prank(address(manager));
        vm.expectRevert(BaseHook.HookNotImplemented.selector);
        IHooks(hook).afterDonate(address(manager), key, 0, 0, "");
    }
    function test_beforeInitialize_notPoolManager() public {
        vm.prank(alice);
        vm.expectRevert(ImmutableState.NotPoolManager.selector);
        IHooks(hook).beforeInitialize(alice, key, 0);
    }
    function test_beforeAddLiquidity_notPoolManager() public {
        vm.prank(alice);
        vm.expectRevert(ImmutableState.NotPoolManager.selector);
        IHooks(hook)
            .beforeAddLiquidity(
                alice,
                key,
                IPoolManager.ModifyLiquidityParams({
                    tickLower: TICK_LOWER, tickUpper: TICK_UPPER, liquidityDelta: 1000, salt: bytes32(0)
                }),
                ""
            );
    }
    function test_beforeRemoveLiquidity_notPoolManager() public {
        vm.prank(alice);
        vm.expectRevert(ImmutableState.NotPoolManager.selector);
        IHooks(hook)
            .beforeRemoveLiquidity(
                alice,
                key,
                IPoolManager.ModifyLiquidityParams({
                    tickLower: TICK_LOWER, tickUpper: TICK_UPPER, liquidityDelta: -1000, salt: bytes32(0)
                }),
                ""
            );
    }
    function test_afterRemoveLiquidity_notPoolManager() public {
        vm.prank(alice);
        vm.expectRevert(ImmutableState.NotPoolManager.selector);
        IHooks(hook)
            .afterRemoveLiquidity(
                alice,
                key,
                IPoolManager.ModifyLiquidityParams({
                    tickLower: TICK_LOWER, tickUpper: TICK_UPPER, liquidityDelta: -1000, salt: bytes32(0)
                }),
                BalanceDelta.wrap(0),
                BalanceDelta.wrap(0),
                ""
            );
    }
    function test_beforeDonate_notPoolManager() public {
        vm.prank(alice);
        vm.expectRevert(ImmutableState.NotPoolManager.selector);
        IHooks(hook).beforeDonate(alice, key, 0, 0, "");
    }
    function test_afterDonate_notPoolManager() public {
        vm.prank(alice);
        vm.expectRevert(ImmutableState.NotPoolManager.selector);
        IHooks(hook).afterDonate(alice, key, 0, 0, "");
    }
    function test_getHookPermissions() public view {
        Hooks.Permissions memory permissions = feeHook.getHookPermissions();

        assertFalse(permissions.beforeInitialize, "beforeInitialize should be disabled");
        assertTrue(permissions.afterInitialize, "afterInitialize should be enabled");
        assertFalse(permissions.beforeAddLiquidity, "beforeAddLiquidity should be disabled");
        assertFalse(permissions.afterAddLiquidity, "afterAddLiquidity should be disabled");
        assertFalse(permissions.beforeRemoveLiquidity, "beforeRemoveLiquidity should be disabled");
        assertFalse(permissions.afterRemoveLiquidity, "afterRemoveLiquidity should be disabled");
        assertTrue(permissions.beforeSwap, "beforeSwap should be enabled");
        assertTrue(permissions.afterSwap, "afterSwap should be enabled");
        assertFalse(permissions.beforeDonate, "beforeDonate should be disabled");
        assertFalse(permissions.afterDonate, "afterDonate should be disabled");
        assertTrue(permissions.beforeSwapReturnDelta, "beforeSwapReturnDelta should be enabled");
        assertTrue(permissions.afterSwapReturnDelta, "afterSwapReturnDelta should be enabled");
        assertFalse(permissions.afterAddLiquidityReturnDelta, "afterAddLiquidityReturnDelta should be disabled");
        assertFalse(permissions.afterRemoveLiquidityReturnDelta, "afterRemoveLiquidityReturnDelta should be disabled");
    }
    function test_hookPermissionBits() public view {
        assertEq(uint160(hook) & Hooks.ALL_HOOK_MASK, HOOK_FLAGS, "hook address must encode expected permissions");
    }
}
