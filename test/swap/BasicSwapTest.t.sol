// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {BaseTest} from "../BaseTest.sol";

contract BasicSwapTest is BaseTest {
    uint128 private constant MIN_CURRENCY0 = 1e18;
    uint128 private constant MAX_CURRENCY0 = 5_000e18;
    uint128 private constant MIN_CURRENCY1 = 1e15;
    uint128 private constant MAX_CURRENCY1 = 10e18;
    function test_exactInput_zeroForOne() public {
        uint128 amountIn = baseCurrency0SwapAmount;
        uint256 snapshot = vm.snapshotState();

        Balances memory beforeQuote = _balances();
        _swapExactIn(true, amountIn, 0);
        uint128 expectedOut = uint128(swapState(beforeQuote).currency1Received);

        require(vm.revertToState(snapshot), "snapshot revert failed");

        Balances memory beforeSwap = _balances();
        _swapExactIn(true, amountIn, 0);

        SwapResult memory result = swapState(beforeSwap);
        assertEq(result.currency0Spent, amountIn, "exact input should spend full input");
        assertEq(result.currency1Received, expectedOut, "exact input should match quoted output");

        if (!basePoolUsesConfiguredEnv) {
            assertGt(result.currency1Received, 0.9e18, "expected ~1 currency1");
            assertLt(result.currency1Received, 1.1e18, "expected ~1 currency1");
        }
    }
    function test_exactInput_oneForZero() public {
        uint128 amountIn = baseCurrency1SwapAmount;
        uint256 snapshot = vm.snapshotState();

        Balances memory beforeQuote = _balances();
        _swapExactIn(false, amountIn, 0);
        uint128 expectedOut = uint128(swapState(beforeQuote).currency0Received);

        require(vm.revertToState(snapshot), "snapshot revert failed");

        Balances memory beforeSwap = _balances();
        _swapExactIn(false, amountIn, 0);

        SwapResult memory result = swapState(beforeSwap);
        assertEq(result.currency1Spent, amountIn, "exact input should spend full input");
        assertEq(result.currency0Received, expectedOut, "exact input should match quoted output");

        if (!basePoolUsesConfiguredEnv) {
            assertGt(result.currency0Received, 500e18, "expected ~600 currency0");
            assertLt(result.currency0Received, 700e18, "expected ~600 currency0");
        }
    }
    function test_exactOutput_zeroForOne() public {
        uint128 seedAmountIn = baseCurrency0SwapAmount;
        uint256 snapshot = vm.snapshotState();

        Balances memory beforeQuote = _balances();
        _swapExactIn(true, seedAmountIn, 0);
        uint128 amountOut = uint128(swapState(beforeQuote).currency1Received);

        require(vm.revertToState(snapshot), "snapshot revert failed");

        snapshot = vm.snapshotState();

        beforeQuote = _balances();
        _swapExactOut(true, amountOut, type(uint128).max);
        uint128 expectedIn = uint128(swapState(beforeQuote).currency0Spent);

        require(vm.revertToState(snapshot), "snapshot revert failed");

        Balances memory beforeSwap = _balances();
        _swapExactOut(true, amountOut, type(uint128).max);

        SwapResult memory result = swapState(beforeSwap);
        assertEq(result.currency1Received, amountOut, "exact output should receive full output");
        assertApproxEqAbs(result.currency0Spent, expectedIn, TEST_FEE_TOLERANCE, "exact output should match quoted input");

        if (!basePoolUsesConfiguredEnv) {
            assertGt(result.currency0Spent, 500e18, "expected ~600 currency0");
            assertLt(result.currency0Spent, 700e18, "expected ~600 currency0");
        }
    }
    function test_exactOutput_oneForZero() public {
        uint128 seedAmountIn = baseCurrency1SwapAmount;
        uint256 snapshot = vm.snapshotState();

        Balances memory beforeQuote = _balances();
        _swapExactIn(false, seedAmountIn, 0);
        uint128 amountOut = uint128(swapState(beforeQuote).currency0Received);

        require(vm.revertToState(snapshot), "snapshot revert failed");

        snapshot = vm.snapshotState();

        beforeQuote = _balances();
        _swapExactOut(false, amountOut, type(uint128).max);
        uint128 expectedIn = uint128(swapState(beforeQuote).currency1Spent);

        require(vm.revertToState(snapshot), "snapshot revert failed");

        Balances memory beforeSwap = _balances();
        _swapExactOut(false, amountOut, type(uint128).max);

        SwapResult memory result = swapState(beforeSwap);
        assertEq(result.currency0Received, amountOut, "exact output should receive requested output");
        assertApproxEqAbs(result.currency1Spent, expectedIn, TEST_FEE_TOLERANCE, "exact output should match quoted input");

        if (!basePoolUsesConfiguredEnv) {
            assertGt(result.currency1Spent, 0.9e18, "expected ~1 currency1");
            assertLt(result.currency1Spent, 1.1e18, "expected ~1 currency1");
        }
    }
    function test_exactInput_minOutBounds() public {
        for (uint256 i; i < 2; ++i) {
            bool zeroForOne = i == 0;
            uint128 amountIn = zeroForOne ? baseCurrency0SwapAmount : baseCurrency1SwapAmount;
            uint256 snapshot = vm.snapshotState();

            // Quote mutates pool state, so keep only the value and restore the snapshot.
            Balances memory beforeQuote = _balances();
            _swapExactIn(zeroForOne, amountIn, 0);
            SwapResult memory quote = swapState(beforeQuote);
            uint128 amountOut = uint128(zeroForOne ? quote.currency1Received : quote.currency0Received);

            require(vm.revertToState(snapshot), "snapshot revert failed");
            Balances memory beforeSwap = _balances();
            _swapExactIn(zeroForOne, amountIn, amountOut);
            SwapResult memory result = swapState(beforeSwap);
            assertGe(
                zeroForOne ? result.currency1Received : result.currency0Received,
                amountOut,
                "exact input should satisfy min output"
            );

            require(vm.revertToState(snapshot), "snapshot revert failed");
            beforeSwap = _balances();
            vm.expectRevert();
            _swapExactIn(zeroForOne, amountIn, amountOut + 1);
            assertCleanRevert(beforeSwap);
        }
    }
    function test_exactOutput_maxInBounds() public {
        for (uint256 i; i < 2; ++i) {
            bool zeroForOne = i == 0;
            uint128 seedAmountIn = zeroForOne ? baseCurrency0SwapAmount : baseCurrency1SwapAmount;
            uint256 snapshot = vm.snapshotState();

            Balances memory beforeSeedQuote = _balances();
            _swapExactIn(zeroForOne, seedAmountIn, 0);
            SwapResult memory seedQuote = swapState(beforeSeedQuote);
            uint128 amountOut = uint128(zeroForOne ? seedQuote.currency1Received : seedQuote.currency0Received);

            require(vm.revertToState(snapshot), "snapshot revert failed");

            snapshot = vm.snapshotState();

            // Quote the required input, then restore because the quote mutates pool state.
            Balances memory beforeQuote = _balances();
            _swapExactOut(zeroForOne, amountOut, type(uint128).max);
            SwapResult memory quote = swapState(beforeQuote);
            uint128 amountIn = uint128(zeroForOne ? quote.currency0Spent : quote.currency1Spent);

            require(vm.revertToState(snapshot), "snapshot revert failed");
            Balances memory beforeSwap = _balances();
            _swapExactOut(zeroForOne, amountOut, amountIn);
            SwapResult memory result = swapState(beforeSwap);
            assertLe(
                zeroForOne ? result.currency0Spent : result.currency1Spent,
                amountIn,
                "exact output should respect max input"
            );

            require(vm.revertToState(snapshot), "snapshot revert failed");
            beforeSwap = _balances();
            vm.expectRevert();
            _swapExactOut(zeroForOne, amountOut, amountIn - 1);
            assertCleanRevert(beforeSwap);
        }
    }
    function testFuzz_exactInputFeeBound(bool useCurrency1Fee, bool zeroForOne, uint256 seed) public {
        feeToken = useCurrency1Fee ? currency1 : currency0;
        nonFeeToken = useCurrency1Fee ? currency0 : currency1;
        userSetPoolFeeCurrency(deployer, key.toId(), feeToken);

        uint128 amountIn = basePoolUsesConfiguredEnv
            ? uint128(bound(seed, 1e15, zeroForOne ? baseCurrency0SwapAmount : baseCurrency1SwapAmount))
            : (
                zeroForOne
                    ? uint128(bound(seed, MIN_CURRENCY0, MAX_CURRENCY0))
                    : uint128(bound(seed, MIN_CURRENCY1, MAX_CURRENCY1))
            );

        (SwapResult memory result, uint256 expectedFee) = _swapExactInFee(zeroForOne, amountIn);

        assertFee(result, expectedFee);
    }
    function testFuzz_exactOutputFeeBound(bool useCurrency1Fee, bool zeroForOne, uint256 seed) public {
        feeToken = useCurrency1Fee ? currency1 : currency0;
        nonFeeToken = useCurrency1Fee ? currency0 : currency1;
        userSetPoolFeeCurrency(deployer, key.toId(), feeToken);

        uint128 seedAmountIn = basePoolUsesConfiguredEnv
            ? uint128(bound(seed, 1e15, zeroForOne ? baseCurrency0SwapAmount : baseCurrency1SwapAmount))
            : (
                zeroForOne
                    ? uint128(bound(seed, MIN_CURRENCY0, MAX_CURRENCY0))
                    : uint128(bound(seed, MIN_CURRENCY1, MAX_CURRENCY1))
            );
        uint256 snapshot = vm.snapshotState();

        Balances memory beforeQuote = _balances();
        _swapExactIn(zeroForOne, seedAmountIn, 0);
        SwapResult memory quote = swapState(beforeQuote);
        uint128 amountOut = uint128(zeroForOne ? quote.currency1Received : quote.currency0Received);

        require(vm.revertToState(snapshot), "snapshot revert failed");

        (SwapResult memory result,, uint256 expectedFee) = _swapExactOutFee(zeroForOne, amountOut);

        assertFee(result, expectedFee);
    }
}
