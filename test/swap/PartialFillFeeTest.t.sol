// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {console2} from "forge-std/Test.sol";
import {BaseTest} from "../BaseTest.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TransientStateLibrary} from "@uniswap/v4-core/src/libraries/TransientStateLibrary.sol";
import {IERC20} from "@openzeppelin-contracts/token/ERC20/IERC20.sol";

// Minimal router that calls PoolManager directly so it can supply a tight sqrtPriceLimit and settle
// its own deltas. This is the integration path from the issue #1 PoC that forces a partial fill.
contract DirectRouter is IUnlockCallback {
    using StateLibrary for IPoolManager;
    using TransientStateLibrary for IPoolManager;

    IPoolManager public immutable pm;

    constructor(IPoolManager _pm) {
        pm = _pm;
    }

    struct Call {
        PoolKey key;
        bool zeroForOne;
        int256 amountSpecified;
        uint160 limit;
    }

    function doSwap(PoolKey memory key, bool z, int256 amt, uint160 limit) external returns (bytes memory) {
        return pm.unlock(abi.encode(Call(key, z, amt, limit)));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(pm), "only pm");
        Call memory c = abi.decode(data, (Call));
        pm.swap(c.key, IPoolManager.SwapParams(c.zeroForOne, c.amountSpecified, c.limit), "");
        _settle(c.key.currency0);
        _settle(c.key.currency1);
        return "";
    }

    function _settle(Currency cur) internal {
        int256 d = pm.currencyDelta(address(this), cur);
        if (d < 0) {
            uint256 owe = uint256(-d);
            pm.sync(cur);
            IERC20(Currency.unwrap(cur)).transfer(address(pm), owe);
            pm.settle();
        } else if (d > 0) {
            pm.take(cur, address(this), uint256(d));
        }
    }
}

// Regression tests for issue #1: the hook fee is now settled in afterSwap from the realized swap
// delta, so a partial fill (tight price limit or exhausted liquidity) can no longer overcharge the
// swapper or invert the sign of their output.
contract PartialFillFeeTest is BaseTest {
    using StateLibrary for IPoolManager;

    DirectRouter router;

    function _deployRouter() internal {
        router = new DirectRouter(manager);
        deal(Currency.unwrap(currency0), address(router), 5_000_000e18);
        deal(Currency.unwrap(currency1), address(router), 5_000_000e18);
    }

    // Case A: exact input with a tight limit -> partial fill. The fee is on the OUTPUT and is
    // proportional to the realized output, not to the (much larger) requested input.
    function test_partialFill_exactInput_noOvercharge() public {
        _deployRouter();
        (uint160 sp0,,,) = manager.getSlot0(key.toId());

        uint256 input0 = currency0.balanceOf(address(router));
        uint256 output0 = currency1.balanceOf(address(router));
        uint256 hookOut0 = currency1.balanceOf(address(feeHook));

        int256 amt = -1_000_000e18; // request an exact input of 1,000,000 currency0
        uint160 limit = sp0 - (sp0 / 100000); // allow only a tiny price move -> partial fill
        router.doSwap(key, true, amt, limit);

        uint256 inputPaid = input0 - currency0.balanceOf(address(router));
        uint256 outputReceived = currency1.balanceOf(address(router)) - output0;
        uint256 hookFee = currency1.balanceOf(address(feeHook)) - hookOut0; // fee is on the output currency
        uint256 grossOutput = outputReceived + hookFee;

        console2.log("[PartialFill A] input paid", inputPaid);
        console2.log("[PartialFill A] output received", outputReceived);
        console2.log("[PartialFill A] hook fee (output currency)", hookFee);

        // The swap only partially fills, far below the requested one million.
        assertLt(inputPaid, uint256(500_000e18), "expected a partial fill");
        assertGt(outputReceived, 0, "swapper should receive output");
        // Fee accrues on the output side, from the realized amount.
        assertEq(currency0.balanceOf(address(feeHook)), 0, "no fee should be taken on the input side");
        // Fee is proportional to what actually traded (~0.0834% of gross output), not to the request.
        uint256 expectedFee = getHookFee({amount: grossOutput, feeIncluded: true});
        assertApproxEqAbs(hookFee, expectedFee, TEST_FEE_TOLERANCE, "hook fee should match the realized-output share");
        // Effective fee rate on the realized trade stays tiny (the old bug inflated it to hundreds of %).
        assertLt(hookFee, grossOutput / 100, "hook fee must stay a small fraction of the realized output");
    }

    // Case B: exact output with a tight limit -> tiny output produced. The fee is on the INPUT, so
    // the swapper still receives a positive output (no sign flip) and pays a proportional fee.
    function test_partialFill_exactOutput_noSignFlip() public {
        _deployRouter();
        (uint160 sp0,,,) = manager.getSlot0(key.toId());

        int256 usdt0 = int256(currency0.balanceOf(address(router)));
        int256 wbnb0 = int256(currency1.balanceOf(address(router)));
        uint256 hookIn0 = currency1.balanceOf(address(feeHook));

        int256 amt = int256(1_000_000e18); // request to receive 1,000,000 currency0 (exact output)
        uint160 limit = sp0 + (sp0 / 100000); // oneForZero, tiny allowed price move -> tiny output
        router.doSwap(key, false, amt, limit);

        int256 usdtDelta = int256(currency0.balanceOf(address(router))) - usdt0; // output side
        int256 wbnbDelta = int256(currency1.balanceOf(address(router))) - wbnb0; // input side
        uint256 hookFee = currency1.balanceOf(address(feeHook)) - hookIn0; // fee is on the input currency

        console2.log("[PartialFill B] output (currency0) net", usdtDelta);
        console2.log("[PartialFill B] input (currency1) net", wbnbDelta);
        console2.log("[PartialFill B] hook fee (input currency)", hookFee);

        // No sign flip: the swapper receives a positive output and pays input, never paying on both sides.
        assertGt(usdtDelta, int256(0), "swapper should receive output (no sign flip)");
        assertLt(wbnbDelta, int256(0), "swapper should pay input");
        // Fee accrues on the input side only.
        assertEq(currency0.balanceOf(address(feeHook)), 0, "no fee should be taken on the output side");
        assertGt(hookFee, 0, "hook fee should accrue on the realized input");
        // Fee is a small fraction of the input actually paid.
        uint256 inputPaid = uint256(-wbnbDelta);
        assertLt(hookFee, inputPaid / 100, "hook fee must stay a small fraction of the realized input");
    }
}
