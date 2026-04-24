// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {VersusProtectedHook} from "src/VersusProtectedHook.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Math} from "@openzeppelin-contracts/utils/math/Math.sol";

contract DeployScript is Script {
    using PoolIdLibrary for PoolKey;

    struct DeployConfig {
        address poolManager;
        address owner;
        address protocol;
        address operator;
        uint256 lpShares;
        uint256 protocolShares;
        uint256 operatorShares;
        uint24 initialTotalFeePips;
        address create2Deployer;
        address tokenA;
        address tokenB;
        address feeToken;
        int24 tickSpacing;
        uint24 referenceFeeTier;
        uint160 sqrtPriceX96;
        uint256 priceAmountA;
        uint256 priceAmountB;
        uint256 deployerPrivateKey;
    }

    address internal constant DEFAULT_CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    uint160 internal constant HOOK_FLAGS = uint160(
        Hooks.AFTER_INITIALIZE_FLAG | Hooks.AFTER_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
            | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG
    );
    uint160 internal constant FLAG_MASK = Hooks.ALL_HOOK_MASK;
    uint256 internal constant MAX_LOOP = 160_444;
    uint256 internal constant Q192 = 2 ** 192;

    function run() external returns (VersusProtectedHook hook) {
        DeployConfig memory cfg;
        cfg.poolManager = vm.envAddress("POOL_MANAGER");
        cfg.protocol = vm.envAddress("PROTOCOL");
        cfg.operator = vm.envAddress("OPERATOR");
        cfg.lpShares = vm.envOr("LP_SHARES", uint256(1666));
        cfg.protocolShares = vm.envOr("PROTOCOL_SHARES", uint256(0));
        cfg.operatorShares = vm.envOr("OPERATOR_SHARES", uint256(834));
        cfg.initialTotalFeePips = uint24(vm.envOr("INITIAL_TOTAL_FEE_PIPS", uint256(2500)));
        require(
            uint256(cfg.initialTotalFeePips) == cfg.lpShares + cfg.protocolShares + cfg.operatorShares,
            "DeployScript: INITIAL_TOTAL_FEE_PIPS must equal sum of shares"
        );
        cfg.create2Deployer = DEFAULT_CREATE2_DEPLOYER;
        cfg.tokenA = vm.envAddress("POOL_TOKEN_A");
        cfg.tokenB = vm.envAddress("POOL_TOKEN_B");
        cfg.feeToken = vm.envAddress("POOL_FEE_TOKEN");
        cfg.tickSpacing = _resolveTickSpacing(vm.envOr("POOL_TICK_SPACING", uint256(0)), vm.envOr("REFERENCE_FEE_TIER", uint256(0)));
        cfg.referenceFeeTier = uint24(vm.envOr("REFERENCE_FEE_TIER", uint256(0)));
        cfg.sqrtPriceX96 = uint160(vm.envOr("POOL_SQRT_PRICE_X96", uint256(0)));
        cfg.priceAmountA = vm.envOr("POOL_PRICE_AMOUNT_A", uint256(0));
        cfg.priceAmountB = vm.envOr("POOL_PRICE_AMOUNT_B", uint256(0));
        cfg.deployerPrivateKey = vm.envUint("DEPLOYER_PRIVATE_KEY");
        cfg.owner = vm.addr(cfg.deployerPrivateKey);

        return _run(cfg);
    }

    function _run(DeployConfig memory cfg) internal returns (VersusProtectedHook hook) {
        (address predictedHook, bytes32 salt) = mineHookAddress(cfg);
        (Currency currency0, Currency currency1, uint256 priceAmount0, uint256 priceAmount1) =
            _sortPoolInputs(cfg.tokenA, cfg.tokenB, cfg.priceAmountA, cfg.priceAmountB);
        cfg.sqrtPriceX96 = _resolveSqrtPriceX96(cfg.sqrtPriceX96, priceAmount0, priceAmount1);
        Currency poolFeeToken = Currency.wrap(cfg.feeToken);
        require(poolFeeToken == currency0 || poolFeeToken == currency1, "DeployScript: invalid pool fee token");

        PoolKey memory key = PoolKey({
            currency0: currency0,
            currency1: currency1,
            fee: LPFeeLibrary.DYNAMIC_FEE_FLAG,
            tickSpacing: cfg.tickSpacing,
            hooks: IHooks(predictedHook)
        });
        PoolId poolId = key.toId();

        console2.log("CREATE2 deployer:", cfg.create2Deployer);
        console2.log("PoolManager:", cfg.poolManager);
        console2.log("Owner:", cfg.owner);
        console2.log("Protocol:", cfg.protocol);
        console2.log("Operator:", cfg.operator);
        console2.log("Initial total fee pips:", uint256(cfg.initialTotalFeePips));
        console2.log("Expected hook address:", predictedHook);
        console2.logBytes32(salt);
        console2.log("Expected hook flags:", uint256(HOOK_FLAGS));
        console2.log("Pool currency0:", Currency.unwrap(currency0));
        console2.log("Pool currency1:", Currency.unwrap(currency1));
        console2.log("Pool fee token:", cfg.feeToken);
        if (priceAmount0 > 0 && priceAmount1 > 0) {
            console2.log("Initial price amount currency0:", priceAmount0);
            console2.log("Initial price amount currency1:", priceAmount1);
        }
        if (cfg.referenceFeeTier > 0) {
            console2.log("Reference fee tier:", uint256(cfg.referenceFeeTier));
        }
        console2.log("Pool tickSpacing:", int256(cfg.tickSpacing));
        console2.log("Pool sqrtPriceX96:", uint256(cfg.sqrtPriceX96));
        console2.logBytes32(PoolId.unwrap(poolId));

        vm.startBroadcast(cfg.deployerPrivateKey);
        hook = _deployHook(cfg, salt);
        hook.setPoolFeeCurrency(poolId, poolFeeToken);
        console2.log(hook.owner());
        console2.log(cfg.owner);
        require(hook.owner() == cfg.owner, "DeployScript: owner mismatch");
        // Pool initialization is handled separately.
        vm.stopBroadcast();

        require(address(hook) == predictedHook, "DeployScript: deployed address mismatch");

        console2.log("Deployed hook:", address(hook));
        console2.log("Initialized pool id:");
        console2.logBytes32(PoolId.unwrap(poolId));
    }

    function _deployHook(DeployConfig memory cfg, bytes32 salt) internal returns (VersusProtectedHook hook) {
        hook = new VersusProtectedHook{salt: salt}(
            IPoolManager(cfg.poolManager),
            cfg.owner,
            cfg.protocol,
            cfg.operator,
            cfg.lpShares,
            cfg.protocolShares,
            cfg.operatorShares,
            cfg.initialTotalFeePips
        );
    }

    function mineHookAddress(DeployConfig memory cfg)
        public
        pure
        returns (address predictedHook, bytes32 salt)
    {
        bytes memory constructorArgs = abi.encode(
            IPoolManager(cfg.poolManager),
            cfg.owner,
            cfg.protocol,
            cfg.operator,
            cfg.lpShares,
            cfg.protocolShares,
            cfg.operatorShares,
            cfg.initialTotalFeePips
        );
        return _find(cfg.create2Deployer, HOOK_FLAGS, type(VersusProtectedHook).creationCode, constructorArgs);
    }

    function _find(address deployer, uint160 flags, bytes memory creationCode, bytes memory constructorArgs)
        internal
        pure
        returns (address hookAddress, bytes32 salt)
    {
        flags = flags & FLAG_MASK;
        bytes memory creationCodeWithArgs = abi.encodePacked(creationCode, constructorArgs);

        for (uint256 i; i < MAX_LOOP; ++i) {
            hookAddress = _computeAddress(deployer, i, creationCodeWithArgs);
            if (uint160(hookAddress) & FLAG_MASK == flags) {
                return (hookAddress, bytes32(i));
            }
        }

        revert("DeployScript: could not find salt");
    }

    function _computeAddress(address deployer, uint256 salt, bytes memory creationCodeWithArgs)
        internal
        pure
        returns (address)
    {
        return address(
            uint160(uint256(keccak256(abi.encodePacked(bytes1(0xFF), deployer, salt, keccak256(creationCodeWithArgs)))))
        );
    }

    function _resolveSqrtPriceX96(uint160 configuredSqrtPriceX96, uint256 priceAmount0, uint256 priceAmount1)
        internal
        pure
        returns (uint160 sqrtPriceX96)
    {
        if (configuredSqrtPriceX96 != 0) return configuredSqrtPriceX96;

        require(priceAmount0 > 0 && priceAmount1 > 0, "DeployScript: missing price inputs");

        sqrtPriceX96 = uint160(Math.sqrt(FullMath.mulDiv(priceAmount1, Q192, priceAmount0)));
        require(
            sqrtPriceX96 >= TickMath.MIN_SQRT_PRICE && sqrtPriceX96 < TickMath.MAX_SQRT_PRICE,
            "DeployScript: invalid computed sqrt price"
        );
    }

    function _resolveTickSpacing(uint256 configuredTickSpacing, uint256 referenceFeeTier)
        internal
        pure
        returns (int24 tickSpacing)
    {
        if (configuredTickSpacing > 0) {
            require(configuredTickSpacing <= uint256(uint24(type(int24).max)), "DeployScript: tick spacing too large");
            return int24(int256(configuredTickSpacing));
        }

        if (referenceFeeTier == 100) return 1;
        if (referenceFeeTier == 500) return 10;
        if (referenceFeeTier == 3000) return 60;
        if (referenceFeeTier == 10000) return 200;
        if (referenceFeeTier == 0) return 60;

        revert("DeployScript: unsupported reference fee tier");
    }

    function _sortPoolInputs(address tokenA, address tokenB, uint256 amountA, uint256 amountB)
        internal
        pure
        returns (Currency currency0, Currency currency1, uint256 amount0, uint256 amount1)
    {
        require(tokenA != tokenB, "DeployScript: identical pool tokens");
        if (tokenA < tokenB) {
            currency0 = Currency.wrap(tokenA);
            currency1 = Currency.wrap(tokenB);
            amount0 = amountA;
            amount1 = amountB;
            return (currency0, currency1, amount0, amount1);
        }

        currency0 = Currency.wrap(tokenB);
        currency1 = Currency.wrap(tokenA);
        amount0 = amountB;
        amount1 = amountA;
    }
}
