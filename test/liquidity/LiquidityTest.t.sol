// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {BaseTest} from "../BaseTest.sol";

contract LiquidityTest is BaseTest {
    using PoolIdLibrary for PoolKey;
    function test_afterAddLiquidity() public {
        uint256 currency0Before = currency0.balanceOf(lpUser);
        uint256 currency1Before = currency1.balanceOf(lpUser);
        vm.recordLogs();

        userMintPosition(lpUser, lpUser, baseTickLower, baseTickUpper, MINT_LIQUIDITY);
        (
            address observedSender,
            address observedActualOwner,
            address observedCurrency0,
            address observedCurrency1,
            int128 amount0,
            int128 amount1,
            int256 liquidityDelta
        ) = _decodeAddLiquidityObserved(vm.getRecordedLogs());

        // Add-liquidity deltas are negative from PoolManager's perspective; compare as positive inputs.
        uint256 currency0Spent = currency0Before - currency0.balanceOf(lpUser);
        uint256 currency1Spent = currency1Before - currency1.balanceOf(lpUser);
        uint256 observedAmount0In = _inputAmount(amount0);
        uint256 observedAmount1In = _inputAmount(amount1);

        assertEq(observedSender, address(posm), "sender should be position manager");
        assertEq(observedActualOwner, lpUser, "actual owner mismatch");
        assertEq(observedCurrency0, Currency.unwrap(currency0), "currency0 mismatch");
        assertEq(observedCurrency1, Currency.unwrap(currency1), "currency1 mismatch");
        assertEq(liquidityDelta, int256(MINT_LIQUIDITY), "liquidity delta mismatch");
        assertEq(observedAmount0In, currency0Spent, "currency0 input mismatch");
        assertEq(observedAmount1In, currency1Spent, "currency1 input mismatch");
        assertLe(amount0, 0, "amount0 should not be positive on add liquidity");
        assertLe(amount1, 0, "amount1 should not be positive on add liquidity");
        assertTrue(amount0 < 0 || amount1 < 0, "at least one token should be spent on add liquidity");
    }
    function test_spoofedHookData_eventOnly() public {
        address fakeOwner = makeAddr("fakeOwner");
        uint256 tokenId = posm.nextTokenId();
        Balances memory beforeAdd = _balances();
        vm.recordLogs();

        userMintPositionWithHookData(lpUser, lpUser, baseTickLower, baseTickUpper, MINT_LIQUIDITY, abi.encode(fakeOwner));

        (, address actualOwner,,,,,) = _decodeAddLiquidityObserved(vm.getRecordedLogs());

        assertEq(actualOwner, fakeOwner, "event should surface raw hookData owner");
        assertEq(posm.getPositionLiquidity(tokenId), uint128(MINT_LIQUIDITY), "position should still mint normally");
        checkBalances(beforeAdd);
        assertNoAccrual();
    }
    function test_malformedHookData_eventOnly() public {
        bytes memory badData = hex"1234";
        uint256 tokenId = posm.nextTokenId();
        Balances memory beforeAdd = _balances();
        vm.recordLogs();

        userMintPositionWithHookData(lpUser, lpUser, baseTickLower, baseTickUpper, MINT_LIQUIDITY, badData);

        (, address actualOwner,,,,,) = _decodeAddLiquidityObserved(vm.getRecordedLogs());

        assertEq(actualOwner, address(0), "malformed hookData should decode to zero owner");
        assertEq(posm.getPositionLiquidity(tokenId), uint128(MINT_LIQUIDITY), "position should still mint normally");
        checkBalances(beforeAdd);
        assertNoAccrual();
    }
    function test_emptyHookData_eventOnly() public {
        uint256 tokenId = posm.nextTokenId();
        Balances memory beforeAdd = _balances();
        vm.recordLogs();

        userMintPositionWithHookData(lpUser, lpUser, baseTickLower, baseTickUpper, MINT_LIQUIDITY, bytes(""));

        (, address actualOwner,,,,,) = _decodeAddLiquidityObserved(vm.getRecordedLogs());

        assertEq(actualOwner, address(0), "empty hookData should decode to zero owner");
        assertEq(posm.getPositionLiquidity(tokenId), uint128(MINT_LIQUIDITY), "position should still mint normally");
        checkBalances(beforeAdd);
        assertNoAccrual();
    }
}
