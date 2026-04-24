// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {ProtocolFeeLibrary} from "v4-core/libraries/ProtocolFeeLibrary.sol";
import {PoolId} from "v4-core/types/PoolId.sol";

contract GetPoolFeesScript is Script {
    using StateLibrary for IPoolManager;
    using ProtocolFeeLibrary for uint24;

    function run(bytes32 rawPoolId) public {
        address poolManager = vm.envAddress("POOL_MANAGER");
        run(poolManager, rawPoolId);
    }

    function run(address poolManagerAddress, bytes32 rawPoolId) public {
        IPoolManager manager = IPoolManager(poolManagerAddress);
        PoolId poolId = PoolId.wrap(rawPoolId);

        (uint160 sqrtPriceX96, int24 tick, uint24 protocolFeePacked, uint24 lpFee) = manager.getSlot0(poolId);

        uint16 protocolFeeZeroForOne = protocolFeePacked.getZeroForOneFee();
        uint16 protocolFeeOneForZero = protocolFeePacked.getOneForZeroFee();

        console2.log("PoolManager:", poolManagerAddress);
        console2.logBytes32(rawPoolId);
        console2.log("sqrtPriceX96:", uint256(sqrtPriceX96));
        console2.log("tick:", int256(tick));
        console2.log("protocolFee.packed:", uint256(protocolFeePacked));
        console2.log("protocolFee.zeroForOne.pips:", uint256(protocolFeeZeroForOne));
        console2.log("protocolFee.zeroForOne.bps:", uint256(protocolFeeZeroForOne) / 100);
        console2.log("protocolFee.oneForZero.pips:", uint256(protocolFeeOneForZero));
        console2.log("protocolFee.oneForZero.bps:", uint256(protocolFeeOneForZero) / 100);
        console2.log("lpFee.pips:", uint256(lpFee));
        console2.log("lpFee.bps:", uint256(lpFee) / 100);
        console2.log("note: 1 bps = 100 pips, 1e6 pips = 100%");
    }
}
