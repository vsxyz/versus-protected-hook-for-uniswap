// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {Test, console2} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {VersusProtectedHook} from "src/VersusProtectedHook.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {IERC20} from "forge-std/interfaces/IERC20.sol";
import {IAllowanceTransfer} from "permit2/src/interfaces/IAllowanceTransfer.sol";
import {IPositionManager} from "v4-periphery/src/interfaces/IPositionManager.sol";
import {IV4Router} from "v4-periphery/src/interfaces/IV4Router.sol";
import {Actions} from "v4-periphery/src/libraries/Actions.sol";
import {FeeMath} from "v4-periphery/test/shared/FeeMath.sol";
import {PositionConfig} from "v4-periphery/test/shared/PositionConfig.sol";
import {HookMiner} from "./utils/HookMiner.sol";

interface IUniversalRouter {
    function execute(bytes calldata commands, bytes[] calldata inputs, uint256 deadline) external payable;
}

abstract contract BaseTest is Test {
    using FeeMath for IPositionManager;
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    IPoolManager constant manager = IPoolManager(0x28e2Ea090877bF75740558f6BFB36A5ffeE9e9dF);
    IUniversalRouter constant universalRouter = IUniversalRouter(0x1906c1d672b88cD1B9aC7593301cA990F94Eae07);
    IPositionManager constant posm = IPositionManager(0x7A4a5c919aE2541AeD11041A1AEeE68f1287f95b);
    IAllowanceTransfer constant permit2 = IAllowanceTransfer(0x000000000022D473030F116dDEE9F6B43aC78BA3);

    // The default fork pool uses a BSC stable/native pair.
    // _setPoolCurrencies sorts addresses, so tests use currency0/currency1 generically.
    address  USDT = vm.envOr("POOL_TOKEN_A",address(0x55d398326f99059fF775485246999027B3197955));
    address  WBNB = vm.envOr("POOL_TOKEN_B",address(0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c));
    
    address constant ETH = 0x2170Ed0880ac9A755fd29B2688956BD959F933F8;
    address constant BTCB = 0x7130d2A12B9BCbFAe4f2634d864A1Ee1Ce3Ead9c;
    address constant USDC = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;

    uint160 constant HOOK_FLAGS = uint160(
        Hooks.AFTER_INITIALIZE_FLAG | Hooks.AFTER_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
            | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG
    );

    uint160 constant SQRT_PRICE_600 = 3234556234705018968258093095;
    uint160 constant SQRT_PRICE_2000 = 3543191142285914205922034323214;
    uint160 constant SQRT_PRICE_70000 = 20961801484535332118981980316776;
    uint160 constant SQRT_PRICE_1_OVER_70000 = 299454306921933315985456861;
    uint160 constant SQRT_PRICE_1_1 = 79228162514264337593543950336;
    
    int24 constant TICK_LOWER = -66000;
    int24 constant TICK_UPPER = -60000;
    int24 constant BASE_TICK_RANGE_WIDTH = TICK_UPPER - TICK_LOWER;
    int24 constant BASE_TICK_RANGE_HALF_WIDTH = BASE_TICK_RANGE_WIDTH / 2;
    int24 constant BTC_STABLE_TICK_LOWER = -112080;
    int24 constant BTC_STABLE_TICK_UPPER = -110880;
    int24 constant ETH_STABLE_TICK_LOWER = 75600;
    int24 constant ETH_STABLE_TICK_UPPER = 76440;
    int24 constant STABLE_TICK_LOWER = -600;
    int24 constant STABLE_TICK_UPPER = 600;
    int24 constant BASE_TICK_SPACING = 60;

    uint24 constant INITIAL_TOTAL_FEE_PIPS = 2500;
    uint256 constant DEFAULT_LP_SHARES = 1666;
    uint256 constant DEFAULT_PROTOCOL_SHARES = 0;
    uint256 constant DEFAULT_OPERATOR_SHARES = 834;
    uint256 constant TEST_PIPS_DENOMINATOR = 1_000_000;
    uint256 constant TEST_FEE_TOLERANCE = 3;
    
    uint256 constant MINT_LIQUIDITY = 1_000_000e18;
    bytes32 constant ADD_LIQUIDITY_OBSERVED_TOPIC =
        keccak256("AddLiquidityObserved(address,address,address,address,int128,int128,int256)");

    struct Balances {
        uint256 swapperCurrency0;
        uint256 swapperCurrency1;
        uint256 adminCurrency0;
        uint256 adminCurrency1;
        uint256 hookCurrency0;
        uint256 hookCurrency1;
    }

    struct SwapResult {
        uint256 currency0Spent;
        uint256 currency0Received;
        uint256 currency1Spent;
        uint256 currency1Received;
        uint256 adminCurrency0Gain;
        uint256 adminCurrency1Gain;
        uint256 hookCurrency0Gain;
        uint256 hookCurrency1Gain;
    }

    PoolKey key;
    VersusProtectedHook feeHook;
    address hook;
    PositionConfig positionConfig;
    uint256 lpTokenId;

    Currency currency0;
    Currency currency1;
    Currency feeToken;
    Currency nonFeeToken;

    address public deployer;
    address public admin;
    address public operator;
    address public lpUser;
    address public swapper;
    bytes32 public basePoolId;
    int24 public basePoolTickSpacing;
    int24 public basePoolLiveTick;
    int24 public baseTickLower;
    int24 public baseTickUpper;
    bool internal basePoolUsesConfiguredEnv;
    bool internal basePoolSeedsBalances;
    uint128 internal baseCurrency0SwapAmount;
    uint128 internal baseCurrency1SwapAmount;
    function setUp() public virtual {
        string memory rpcUrl = vm.envOr("RPC_URL", string(""));
        if (bytes(rpcUrl).length == 0) {
            vm.skip(true, "RPC_URL not set - skipping fork tests");
            return;
        }
        vm.createSelectFork(rpcUrl);

        lpUser = address(0x1111);
        swapper = makeAddr("swapper");

        if (vm.envExists("POOL_ID")) {
            require(vm.envExists("HOOK_ADDRESS"), "HOOK_ADDRESS not set");
            _setupFork();
        } else {
            _setupLocal();
        }
        _setSwapAmount();
        _labels();
    }

    function _setSwapAmount() internal {
        if (basePoolUsesConfiguredEnv) {
            baseCurrency0SwapAmount = 1e18;
            baseCurrency1SwapAmount = 600e18;
            return;
        }

        baseCurrency0SwapAmount = 600e18;
        baseCurrency1SwapAmount = 1e18;
    }

    function _setTick() internal {
        int24 alignedLiveTick = basePoolLiveTick / basePoolTickSpacing;
        if (basePoolLiveTick < 0 && basePoolLiveTick % basePoolTickSpacing != 0) alignedLiveTick--;
        alignedLiveTick *= basePoolTickSpacing;

        int24 derivedTickLower = alignedLiveTick - BASE_TICK_RANGE_HALF_WIDTH;
        int24 derivedTickLowerCompressed = derivedTickLower / basePoolTickSpacing;
        if (derivedTickLower < 0 && derivedTickLower % basePoolTickSpacing != 0) derivedTickLowerCompressed--;
        derivedTickLower = derivedTickLowerCompressed * basePoolTickSpacing;

        int24 derivedTickUpper = alignedLiveTick + BASE_TICK_RANGE_HALF_WIDTH;
        int24 derivedTickUpperCompressed = derivedTickUpper / basePoolTickSpacing;
        if (derivedTickUpper < 0 && derivedTickUpper % basePoolTickSpacing != 0) derivedTickUpperCompressed--;
        derivedTickUpper = derivedTickUpperCompressed * basePoolTickSpacing;
        if (derivedTickUpper < alignedLiveTick + BASE_TICK_RANGE_HALF_WIDTH) derivedTickUpper += basePoolTickSpacing;
        if (derivedTickUpper <= derivedTickLower) derivedTickUpper = derivedTickLower + basePoolTickSpacing;

        baseTickLower = int24(vm.envOr("TICK_LOWER", int256(derivedTickLower)));
        baseTickUpper = int24(vm.envOr("TICK_UPPER", int256(derivedTickUpper)));
        require(baseTickLower < baseTickUpper, "base tick range out of order");
        require(baseTickLower % basePoolTickSpacing == 0, "base tick lower not aligned");
        require(baseTickUpper % basePoolTickSpacing == 0, "base tick upper not aligned");
    }

    function _setupLocal() internal {
        address hookDeployer = vm.envOr("DEPLOYER", makeAddr("deployer"));
        deployer = hookDeployer;
        admin = makeAddr("admin");
        operator = makeAddr("operator");
        _setPoolCurrencies(USDT, WBNB);

        (address hookAddr, bytes32 salt) = HookMiner.find(
            hookDeployer,
            HOOK_FLAGS,
            type(VersusProtectedHook).creationCode,
            abi.encode(
                address(manager),
                hookDeployer,
                admin,
                operator,
                DEFAULT_LP_SHARES,
                DEFAULT_PROTOCOL_SHARES,
                DEFAULT_OPERATOR_SHARES,
                INITIAL_TOTAL_FEE_PIPS
            )
        );

        vm.prank(hookDeployer, hookDeployer);
        feeHook = new VersusProtectedHook{salt: salt}(
            manager,
            hookDeployer,
            admin,
            operator,
            DEFAULT_LP_SHARES,
            DEFAULT_PROTOCOL_SHARES,
            DEFAULT_OPERATOR_SHARES,
            INITIAL_TOTAL_FEE_PIPS
        );
        require(address(feeHook) == hookAddr, "hook address mismatch");

        hook = hookAddr;
        require(feeHook.owner() == hookDeployer, "owner should be hook deployer");
        basePoolTickSpacing = BASE_TICK_SPACING;
        key = PoolKey({
            currency0: currency0,
            currency1: currency1,
            fee: LPFeeLibrary.DYNAMIC_FEE_FLAG,
            tickSpacing: basePoolTickSpacing,
            hooks: IHooks(hookAddr)
        });
        basePoolId = PoolId.unwrap(key.toId());

        vm.prank(deployer);
        feeHook.setPoolFeeCurrency(key.toId(), Currency.wrap(USDT));
        
        bool isFeeTokenConfigured;
        (feeToken, isFeeTokenConfigured) = feeHook.FEE_TOKEN(key.toId());
        require(isFeeTokenConfigured, "fee token not configured");
        require(feeToken == currency0 || feeToken == currency1, "fee token not in pool");
        nonFeeToken = feeToken == currency0 ? currency1 : currency0;
        manager.initialize(key, SQRT_PRICE_600);

        basePoolUsesConfiguredEnv = false;
        basePoolSeedsBalances = true;
        basePoolLiveTick = 0;
        baseTickLower = int24(vm.envOr("TICK_LOWER", int256(TICK_LOWER)));
        baseTickUpper = int24(vm.envOr("TICK_UPPER", int256(TICK_UPPER)));
        require(baseTickLower < baseTickUpper, "base tick range out of order");
        require(baseTickLower % basePoolTickSpacing == 0, "base tick lower not aligned");
        require(baseTickUpper % basePoolTickSpacing == 0, "base tick upper not aligned");
        positionConfig = PositionConfig({poolKey: key, tickLower: baseTickLower, tickUpper: baseTickUpper});

        deal(Currency.unwrap(currency0), lpUser, 12_000_000e18);
        deal(Currency.unwrap(currency1), lpUser, 20_000e18);
        deal(Currency.unwrap(currency0), swapper, 6_000_000e18);
        deal(Currency.unwrap(currency1), swapper, 10_000e18);

        _approve(lpUser, currency0, currency1);
        _approve(swapper, currency0, currency1);

        lpTokenId = posm.nextTokenId();
        userMintPosition(lpUser, lpUser, baseTickLower, baseTickUpper, MINT_LIQUIDITY);
    }

    function _setupFork() internal {
        _setPoolCurrencies(USDT, WBNB);

        hook = vm.envAddress("HOOK_ADDRESS");
        basePoolId = vm.envBytes32("POOL_ID");
        feeHook = VersusProtectedHook(payable(hook));
        deployer = feeHook.owner();
        admin = feeHook.PROTOCOL_WALLET();
        operator = feeHook.OPERATOR_WALLET();
        uint256 configuredTickSpacing = vm.envOr("POOL_TICK_SPACING", uint256(uint24(BASE_TICK_SPACING)));
        require(configuredTickSpacing <= uint256(uint24(type(int24).max)), "configured tick spacing too large");
        basePoolTickSpacing = int24(int256(configuredTickSpacing));
        key = PoolKey({
            currency0: currency0,
            currency1: currency1,
            fee: LPFeeLibrary.DYNAMIC_FEE_FLAG,
            tickSpacing: basePoolTickSpacing,
            hooks: IHooks(hook)
        });
        require(PoolId.unwrap(key.toId()) == basePoolId, "configured pool id mismatch");
        (uint160 sqrtPriceX96, int24 liveTick,,) = manager.getSlot0(PoolId.wrap(basePoolId));
        require(sqrtPriceX96 != 0, "configured pool not initialized");

        bool isFeeTokenConfigured;
        (feeToken, isFeeTokenConfigured) = feeHook.FEE_TOKEN(key.toId());
        require(isFeeTokenConfigured, "fee token not configured");
        require(feeToken == currency0 || feeToken == currency1, "fee token not in pool");
        nonFeeToken = feeToken == currency0 ? currency1 : currency0;

        basePoolUsesConfiguredEnv = true;
        basePoolSeedsBalances = true;
        basePoolLiveTick = liveTick;
        _setTick();
        positionConfig = PositionConfig({poolKey: key, tickLower: baseTickLower, tickUpper: baseTickUpper});

        deal(Currency.unwrap(currency0), lpUser, 12_000_000e18);
        deal(Currency.unwrap(currency1), lpUser, 12_000_000e18);
        deal(Currency.unwrap(currency0), swapper, 6_000_000e18);
        deal(Currency.unwrap(currency1), swapper, 6_000_000e18);

        _approve(lpUser, currency0, currency1);
        _approve(swapper, currency0, currency1);
        lpTokenId = posm.nextTokenId();
        userMintPosition(lpUser, lpUser, baseTickLower, baseTickUpper, 100e18);
    }
    function _setPoolCurrencies(address tokenA, address tokenB) internal {
        require(tokenA != tokenB, "identical pool currencies");

        (address token0, address token1) = uint160(tokenA) < uint160(tokenB) ? (tokenA, tokenB) : (tokenB, tokenA);
        currency0 = Currency.wrap(token0);
        currency1 = Currency.wrap(token1);
    }
    function _labels() internal {
        vm.label(deployer, "deployer");
        vm.label(admin, "admin");
        vm.label(operator, "operator");
        vm.label(lpUser, "lpUser");
        vm.label(swapper, "swapper");
        vm.label(USDT, "USDT");
        vm.label(WBNB, "WBNB");
        vm.label(hook, "hook");
        vm.label(address(manager), "PoolManager");
        vm.label(address(posm), "PositionManager");
        vm.label(address(universalRouter), "UniversalRouter");
    }
    function _approve(address user, Currency approveCurrency0, Currency approveCurrency1) internal {
        address currency0Address = Currency.unwrap(approveCurrency0);
        address currency1Address = Currency.unwrap(approveCurrency1);

        vm.startPrank(user);
        IERC20(currency0Address).approve(address(permit2), type(uint256).max);
        IERC20(currency1Address).approve(address(permit2), type(uint256).max);
        permit2.approve(currency0Address, address(posm), type(uint160).max, type(uint48).max);
        permit2.approve(currency1Address, address(posm), type(uint160).max, type(uint48).max);
        permit2.approve(currency0Address, address(universalRouter), type(uint160).max, type(uint48).max);
        permit2.approve(currency1Address, address(universalRouter), type(uint160).max, type(uint48).max);
        vm.stopPrank();
    }
    function _swapExactIn(bool zeroForOne, uint128 amountIn, uint128 amountOutMinimum) internal {
        _swapExactIn(key, zeroForOne, amountIn, amountOutMinimum);
    }
    function _swapExactIn(PoolKey memory pool, bool zeroForOne, uint128 amountIn, uint128 amountOutMinimum) internal {
        bytes memory commands = abi.encodePacked(uint8(0x10));
        bytes memory swapActions =
            abi.encodePacked(uint8(Actions.SWAP_EXACT_IN_SINGLE), uint8(Actions.SETTLE_ALL), uint8(Actions.TAKE_ALL));

        IV4Router.ExactInputSingleParams memory swapParams = IV4Router.ExactInputSingleParams({
            poolKey: pool,
            zeroForOne: zeroForOne,
            amountIn: amountIn,
            amountOutMinimum: amountOutMinimum,
            hookData: bytes("")
        });

        Currency inputCurrency = zeroForOne ? pool.currency0 : pool.currency1;
        Currency outputCurrency = zeroForOne ? pool.currency1 : pool.currency0;

        bytes[] memory swapInputParams = new bytes[](3);
        swapInputParams[0] = abi.encode(swapParams);
        swapInputParams[1] = abi.encode(inputCurrency, type(uint256).max);
        swapInputParams[2] = abi.encode(outputCurrency, 0);

        bytes[] memory inputs = new bytes[](1);
        inputs[0] = abi.encode(swapActions, swapInputParams);

        vm.prank(swapper);
        universalRouter.execute(commands, inputs, block.timestamp + 120);
    }
    function _swapExactOut(bool zeroForOne, uint128 amountOut, uint128 amountInMaximum) internal {
        _swapExactOut(key, zeroForOne, amountOut, amountInMaximum);
    }
    function _swapExactOut(PoolKey memory pool, bool zeroForOne, uint128 amountOut, uint128 amountInMaximum) internal {
        bytes memory commands = abi.encodePacked(uint8(0x10));
        bytes memory swapActions =
            abi.encodePacked(uint8(Actions.SWAP_EXACT_OUT_SINGLE), uint8(Actions.SETTLE_ALL), uint8(Actions.TAKE_ALL));

        IV4Router.ExactOutputSingleParams memory swapParams = IV4Router.ExactOutputSingleParams({
            poolKey: pool,
            zeroForOne: zeroForOne,
            amountOut: amountOut,
            amountInMaximum: amountInMaximum,
            hookData: bytes("")
        });

        Currency inputCurrency = zeroForOne ? pool.currency0 : pool.currency1;
        Currency outputCurrency = zeroForOne ? pool.currency1 : pool.currency0;

        bytes[] memory swapInputParams = new bytes[](3);
        swapInputParams[0] = abi.encode(swapParams);
        swapInputParams[1] = abi.encode(inputCurrency, type(uint256).max);
        swapInputParams[2] = abi.encode(outputCurrency, 0);

        bytes[] memory inputs = new bytes[](1);
        inputs[0] = abi.encode(swapActions, swapInputParams);

        vm.prank(swapper);
        universalRouter.execute(commands, inputs, block.timestamp + 120);
    }
    function _swapExactInFee(bool zeroForOne, uint128 amountIn)
        internal
        returns (SwapResult memory result, uint256 expectedOperatorFee)
    {
        (result, expectedOperatorFee) = _swapExactInFee(key, feeToken, zeroForOne, amountIn);
    }
    function _swapExactInFee(PoolKey memory pool, Currency poolFeeToken, bool zeroForOne, uint128 amountIn)
        internal
        returns (SwapResult memory result, uint256 expectedOperatorFee)
    {
        _checkPoolFeeToken(pool, poolFeeToken);

        uint256 feeTokenBefore = poolFeeToken.balanceOf(swapper);
        Balances memory beforeSwap = _balances();
        _swapExactIn(pool, zeroForOne, amountIn, 0);
        result = swapState(beforeSwap);

        bool feeTokenIsInput = poolFeeToken == (zeroForOne ? pool.currency0 : pool.currency1);
        uint256 feeBaseAmount = feeTokenIsInput ? amountIn : _increase(feeTokenBefore, poolFeeToken.balanceOf(swapper));
        uint256 expectedHookFee = getHookFee({amount: feeBaseAmount, feeIncluded: feeTokenIsInput});
        uint256 hookShares = feeHook.HOOK_SHARES();
        uint256 expectedProtocolFee =
            expectedHookFee == 0 || hookShares == 0 ? 0 : (expectedHookFee * feeHook.PROTOCOL_SHARES()) / hookShares;
        expectedOperatorFee = expectedHookFee - expectedProtocolFee;
    }
    function _swapExactOutFee(bool zeroForOne, uint128 amountOut)
        internal
        returns (SwapResult memory result, uint256 expectedHookFee, uint256 expectedOperatorFee)
    {
        (result, expectedHookFee, expectedOperatorFee) = _swapExactOutFee(key, feeToken, zeroForOne, amountOut);
    }
    function _swapExactOutFee(PoolKey memory pool, Currency poolFeeToken, bool zeroForOne, uint128 amountOut)
        internal
        returns (SwapResult memory result, uint256 expectedHookFee, uint256 expectedOperatorFee)
    {
        _checkPoolFeeToken(pool, poolFeeToken);

        bool feeTokenIsInput = poolFeeToken == (zeroForOne ? pool.currency0 : pool.currency1);
        uint256 feeTokenBefore = poolFeeToken.balanceOf(swapper);
        uint256 feeSinkBefore = poolFeeToken.balanceOf(feeHook.PROTOCOL_WALLET()) + poolFeeToken.balanceOf(hook);

        Balances memory beforeSwap = _balances();
        _swapExactOut(pool, zeroForOne, amountOut, type(uint128).max);
        result = swapState(beforeSwap);

        if (feeTokenIsInput) {
            expectedHookFee = getHookFee({
                amount: _exactOutNetInput(poolFeeToken, feeTokenBefore, feeSinkBefore), feeIncluded: false
            });
        } else {
            expectedHookFee = getHookFee({amount: amountOut, feeIncluded: false});
        }

        uint256 hookShares = feeHook.HOOK_SHARES();
        uint256 expectedProtocolFee =
            expectedHookFee == 0 || hookShares == 0 ? 0 : (expectedHookFee * feeHook.PROTOCOL_SHARES()) / hookShares;
        expectedOperatorFee = expectedHookFee - expectedProtocolFee;
    }

    // User action helpers
    // Hook `sender` is the periphery contract, so tests separate prank user from hook sender.
    function userMintPosition(address user, address owner, int24 tickLower, int24 tickUpper, uint256 liquidity)
        internal
    {
        userMintPosition(key, user, owner, tickLower, tickUpper, liquidity);
    }
    function userMintPosition(
        PoolKey memory pool,
        address user,
        address owner,
        int24 tickLower,
        int24 tickUpper,
        uint256 liquidity
    ) internal {
        userMintPositionWithHookData(pool, user, owner, tickLower, tickUpper, liquidity, abi.encode(owner));
    }
    function userMintPositionWithHookData(
        address user,
        address owner,
        int24 tickLower,
        int24 tickUpper,
        uint256 liquidity,
        bytes memory hookData
    ) internal {
        userMintPositionWithHookData(key, user, owner, tickLower, tickUpper, liquidity, hookData);
    }
    function userMintPositionWithHookData(
        PoolKey memory pool,
        address user,
        address owner,
        int24 tickLower,
        int24 tickUpper,
        uint256 liquidity,
        bytes memory hookData
    ) internal {
        vm.prank(user, user);
        bytes memory actions = abi.encodePacked(
            uint8(Actions.MINT_POSITION), uint8(Actions.CLOSE_CURRENCY), uint8(Actions.CLOSE_CURRENCY)
        );

        bytes[] memory params = new bytes[](3);
        params[0] =
            abi.encode(pool, tickLower, tickUpper, liquidity, type(uint128).max, type(uint128).max, owner, hookData);
        params[1] = abi.encode(pool.currency0);
        params[2] = abi.encode(pool.currency1);

        posm.modifyLiquidities(abi.encode(actions, params), block.timestamp + 120);
    }
    function userSetPoolFeeCurrency(address user, PoolId poolId, Currency feeCurrency) internal {
        vm.prank(user);
        feeHook.setPoolFeeCurrency(poolId, feeCurrency);
    }
    function userSetProtocol(address user, address newProtocolAddress) internal {
        vm.prank(user);
        feeHook.setProtocol(newProtocolAddress);
    }
    function userSetOperator(address user, address newOperatorAddress) internal {
        vm.prank(user);
        feeHook.setOperator(newOperatorAddress);
    }
    function userAcceptOperator(address user) internal {
        vm.prank(user);
        feeHook.acceptOperator();
    }

    // Operator helpers
    function claimOperatorFee(Currency currency) internal returns (uint256 claimedAmount) {
        claimedAmount = claimOperatorFee(key.toId(), currency);
    }
    function claimOperatorFee(PoolId poolId, Currency currency) internal returns (uint256 claimedAmount) {
        address operatorWallet = feeHook.OPERATOR_WALLET();
        uint256 beforeBalance = currency.balanceOf(operatorWallet);

        vm.prank(operatorWallet);
        claimedAmount = feeHook.claimOperatorFee(poolId, currency);

        assertEq(currency.balanceOf(operatorWallet) - beforeBalance, claimedAmount, "single claim balance mismatch");
    }
    function claimOperatorFees(Currency[] memory currencies) internal returns (uint256[] memory claimedAmounts) {
        claimedAmounts = claimOperatorFees(key.toId(), currencies);
    }
    function claimOperatorFees(PoolId poolId, Currency[] memory currencies)
        internal
        returns (uint256[] memory claimedAmounts)
    {
        vm.prank(feeHook.OPERATOR_WALLET());
        claimedAmounts = feeHook.claimOperatorFees(poolId, currencies);
    }

    // Generic helpers
    function deployHook(address _deployer, address _protocol, address _operator)
        internal
        returns (VersusProtectedHook freshHook, PoolKey memory freshKey)
    {
        return deployHook(
            _deployer,
            _protocol,
            _operator,
            DEFAULT_LP_SHARES,
            DEFAULT_PROTOCOL_SHARES,
            DEFAULT_OPERATOR_SHARES,
            INITIAL_TOTAL_FEE_PIPS
        );
    }
    function deployHook(
        address _deployer,
        address _protocol,
        address _operator,
        uint256 _lpShares,
        uint256 _protocolShares,
        uint256 _operatorShares,
        uint24 _totalFeePips
    ) internal returns (VersusProtectedHook freshHook, PoolKey memory freshKey) {
        (address hookAddr, bytes32 salt) = HookMiner.find(
            _deployer,
            HOOK_FLAGS,
            type(VersusProtectedHook).creationCode,
            abi.encode(
                address(manager),
                _deployer,
                _protocol,
                _operator,
                _lpShares,
                _protocolShares,
                _operatorShares,
                _totalFeePips
            )
        );

        vm.prank(_deployer, _deployer);
        freshHook = new VersusProtectedHook{salt: salt}(
            manager,
            _deployer,
            _protocol,
            _operator,
            _lpShares,
            _protocolShares,
            _operatorShares,
            _totalFeePips
        );
        assertEq(address(freshHook), hookAddr, "fresh hook address mismatch");

        freshKey = PoolKey({
            currency0: currency0,
            currency1: currency1,
            fee: LPFeeLibrary.DYNAMIC_FEE_FLAG,
            tickSpacing: int24(60),
            hooks: IHooks(hookAddr)
        });
    }
    function _sortedCurrencies(Currency tokenA, Currency tokenB)
        internal
        pure
        returns (Currency poolCurrency0, Currency poolCurrency1)
    {
        require(Currency.unwrap(tokenA) != Currency.unwrap(tokenB), "identical pool currencies");
        return Currency.unwrap(tokenA) < Currency.unwrap(tokenB) ? (tokenA, tokenB) : (tokenB, tokenA);
    }
    function _zeroForOne(PoolKey memory pool, Currency inputCurrency) internal pure returns (bool) {
        require(inputCurrency == pool.currency0 || inputCurrency == pool.currency1, "input currency not in pool");
        return pool.currency0 == inputCurrency;
    }
    function createOrderedHookPool(
        Currency tokenA,
        Currency tokenB,
        int24 tickSpacing,
        uint160 sqrtPriceX96,
        int24 tickLower,
        int24 tickUpper,
        uint256 liquidity,
        Currency poolFeeToken
    ) internal returns (PoolKey memory pool) {
        (Currency poolCurrency0, Currency poolCurrency1) = _sortedCurrencies(tokenA, tokenB);
        pool = createHookPool(
            poolCurrency0, poolCurrency1, tickSpacing, sqrtPriceX96, tickLower, tickUpper, liquidity, poolFeeToken
        );
    }

    function createHookPool(
        Currency poolCurrency0,
        Currency poolCurrency1,
        int24 tickSpacing,
        uint160 sqrtPriceX96,
        int24 tickLower,
        int24 tickUpper,
        uint256 liquidity,
        Currency poolFeeToken
    ) internal returns (PoolKey memory pool) {
        require(Currency.unwrap(poolCurrency0) < Currency.unwrap(poolCurrency1), "pool currencies out of order");
        require(poolFeeToken == poolCurrency0 || poolFeeToken == poolCurrency1, "fee token not in pool");

        pool = PoolKey({
            currency0: poolCurrency0,
            currency1: poolCurrency1,
            fee: LPFeeLibrary.DYNAMIC_FEE_FLAG,
            tickSpacing: tickSpacing,
            hooks: IHooks(hook)
        });

        userSetPoolFeeCurrency(deployer, pool.toId(), poolFeeToken);
        manager.initialize(pool, sqrtPriceX96);

        if (pool.currency0.balanceOf(lpUser) < 12_000_000e18) {
            deal(Currency.unwrap(pool.currency0), lpUser, 12_000_000e18);
        }
        if (pool.currency1.balanceOf(lpUser) < 12_000_000e18) {
            deal(Currency.unwrap(pool.currency1), lpUser, 12_000_000e18);
        }
        if (pool.currency0.balanceOf(swapper) < 6_000_000e18) {
            deal(Currency.unwrap(pool.currency0), swapper, 6_000_000e18);
        }
        if (pool.currency1.balanceOf(swapper) < 6_000_000e18) {
            deal(Currency.unwrap(pool.currency1), swapper, 6_000_000e18);
        }
        _approve(lpUser, pool.currency0, pool.currency1);
        _approve(swapper, pool.currency0, pool.currency1);

        userMintPosition(pool, lpUser, lpUser, tickLower, tickUpper, liquidity);
    }
    function _checkPoolFeeToken(PoolKey memory pool, Currency poolFeeToken) internal view {
        (Currency configuredFeeToken, bool isFeeTokenConfigured) = feeHook.FEE_TOKEN(pool.toId());
        require(isFeeTokenConfigured, "fee token not configured");
        require(configuredFeeToken == poolFeeToken, "wrong pool fee token");
        require(poolFeeToken == pool.currency0 || poolFeeToken == pool.currency1, "fee token not in pool");
    }

    function _exactOutNetInput(Currency poolFeeToken, uint256 feeTokenBefore, uint256 feeSinkBefore)
        internal
        view
        returns (uint256)
    {
        // Remove protocol/operator sink gains to recover the net pool input.
        uint256 feeSinkGain =
            _increase(feeSinkBefore, poolFeeToken.balanceOf(feeHook.PROTOCOL_WALLET()) + poolFeeToken.balanceOf(hook));
        return _decrease(feeTokenBefore, poolFeeToken.balanceOf(swapper)) - feeSinkGain;
    }
    function collectFee() internal returns (BalanceDelta expectedFees, uint256 currency0Gain, uint256 currency1Gain) {
        (expectedFees, currency0Gain, currency1Gain) = collectFee(key, positionConfig, lpTokenId);
    }
    function collectFee(PoolKey memory pool, int24 tickLower, int24 tickUpper, uint256 tokenId)
        internal
        returns (BalanceDelta expectedFees, uint256 currency0Gain, uint256 currency1Gain)
    {
        PositionConfig memory config = PositionConfig({poolKey: pool, tickLower: tickLower, tickUpper: tickUpper});
        (expectedFees, currency0Gain, currency1Gain) = collectFee(pool, config, tokenId);
    }
    function collectFee(PoolKey memory pool, PositionConfig memory config, uint256 tokenId)
        internal
        returns (BalanceDelta expectedFees, uint256 currency0Gain, uint256 currency1Gain)
    {
        expectedFees = posm.getFeesOwed(manager, config, tokenId);

        uint256 currency0Before = pool.currency0.balanceOf(lpUser);
        uint256 currency1Before = pool.currency1.balanceOf(lpUser);

        bytes memory actions = abi.encodePacked(
            uint8(Actions.DECREASE_LIQUIDITY), uint8(Actions.CLOSE_CURRENCY), uint8(Actions.CLOSE_CURRENCY)
        );

        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(tokenId, 0, 0, 0, bytes(""));
        params[1] = abi.encode(pool.currency0);
        params[2] = abi.encode(pool.currency1);

        vm.prank(lpUser);
        posm.modifyLiquidities(abi.encode(actions, params), block.timestamp + 120);

        currency0Gain = pool.currency0.balanceOf(lpUser) - currency0Before;
        currency1Gain = pool.currency1.balanceOf(lpUser) - currency1Before;
    }
    function getHookFee(uint256 amount, bool feeIncluded) internal view returns (uint256) {
        uint256 totalFeePips = feeHook.TOTAL_FEE_PIPS();
        uint256 hookShares = feeHook.PROTOCOL_SHARES() + feeHook.OPERATOR_SHARES();
        if (totalFeePips == 0 || amount == 0 || hookShares == 0) return 0;

        if (feeIncluded) {
            return FullMath.mulDiv(amount, totalFeePips * hookShares, feeHook.TOTAL_SHARES() * TEST_PIPS_DENOMINATOR);
        }

        uint256 denominator = feeHook.TOTAL_SHARES() * TEST_PIPS_DENOMINATOR - totalFeePips * hookShares;
        return FullMath.mulDivRoundingUp(amount, totalFeePips * hookShares, denominator);
    }
    function getLpFeePips(bool zeroForOne) internal view returns (uint24) {
        uint256 totalFeePips = feeHook.TOTAL_FEE_PIPS();
        uint256 totalShares = feeHook.TOTAL_SHARES();
        if (totalFeePips == 0 || totalShares == 0) return 0;

        if (!(feeToken == (zeroForOne ? currency0 : currency1))) {
            return uint24(FullMath.mulDiv(totalFeePips, feeHook.LP_SHARES(), totalShares));
        }

        uint256 hookShares = feeHook.PROTOCOL_SHARES() + feeHook.OPERATOR_SHARES();
        uint256 numerator = totalFeePips * feeHook.LP_SHARES() * TEST_PIPS_DENOMINATOR;
        uint256 denominator = totalShares * TEST_PIPS_DENOMINATOR - totalFeePips * hookShares;
        return uint24(FullMath.mulDivRoundingUp(numerator, 1, denominator));
    }
    function _decodeAddLiquidityObserved(Vm.Log[] memory entries)
        internal
        pure
        returns (
            address sender,
            address actualOwner,
            address observedCurrency0,
            address observedCurrency1,
            int128 amount0,
            int128 amount1,
            int256 liquidityDelta
        )
    {
        for (uint256 i; i < entries.length; ++i) {
            if (entries[i].topics.length == 0 || entries[i].topics[0] != ADD_LIQUIDITY_OBSERVED_TOPIC) continue;
            return abi.decode(entries[i].data, (address, address, address, address, int128, int128, int256));
        }
        revert("AddLiquidityObserved not found");
    }
    function _inputAmount(int128 rawAmount) internal pure returns (uint256) {
        require(rawAmount <= 0, "expected non-positive delta");
        return uint256(uint128(-rawAmount));
    }
    function _balances() internal view returns (Balances memory b) {
        b.swapperCurrency0 = currency0.balanceOf(swapper);
        b.swapperCurrency1 = currency1.balanceOf(swapper);
        b.adminCurrency0 = currency0.balanceOf(admin);
        b.adminCurrency1 = currency1.balanceOf(admin);
        b.hookCurrency0 = currency0.balanceOf(hook);
        b.hookCurrency1 = currency1.balanceOf(hook);
    }
    function swapState(Balances memory beforeSwap) internal view returns (SwapResult memory result) {
        Balances memory afterSwap = _balances();

        result.currency0Spent = _decrease(beforeSwap.swapperCurrency0, afterSwap.swapperCurrency0);
        result.currency0Received = _increase(beforeSwap.swapperCurrency0, afterSwap.swapperCurrency0);
        result.currency1Spent = _decrease(beforeSwap.swapperCurrency1, afterSwap.swapperCurrency1);
        result.currency1Received = _increase(beforeSwap.swapperCurrency1, afterSwap.swapperCurrency1);
        result.adminCurrency0Gain = _increase(beforeSwap.adminCurrency0, afterSwap.adminCurrency0);
        result.adminCurrency1Gain = _increase(beforeSwap.adminCurrency1, afterSwap.adminCurrency1);
        result.hookCurrency0Gain = _increase(beforeSwap.hookCurrency0, afterSwap.hookCurrency0);
        result.hookCurrency1Gain = _increase(beforeSwap.hookCurrency1, afterSwap.hookCurrency1);
    }
    function assertFee(SwapResult memory result, uint256 expectedOperatorFee) internal view {
        bool feeTokenIsCurrency0 = feeToken == currency0;
        uint256 hookFeeTokenGain = feeTokenIsCurrency0 ? result.hookCurrency0Gain : result.hookCurrency1Gain;
        uint256 hookNonFeeTokenGain = feeTokenIsCurrency0 ? result.hookCurrency1Gain : result.hookCurrency0Gain;

        assertApproxEqAbs(hookFeeTokenGain, expectedOperatorFee, TEST_FEE_TOLERANCE, "wrong hook fee token accrual");
        assertEq(hookNonFeeTokenGain, 0, "hook should not accrue non-fee token operator fee");
    }
    function assertNoAccrual() internal view {
        assertEq(feeHook.operatorFeeAccrued(key.toId(), feeToken), 0, "fee token accrual should stay zero");
        assertEq(feeHook.operatorFeeAccrued(key.toId(), nonFeeToken), 0, "non-fee token accrual should stay zero");
    }
    function assertAccruedFee(uint256 expectedOperatorFee, uint256 tolerance)
        internal
        view
        returns (uint256 accruedFeeToken)
    {
        accruedFeeToken = feeHook.operatorFeeAccrued(key.toId(), feeToken);

        assertApproxEqAbs(accruedFeeToken, expectedOperatorFee, tolerance, "wrong fee token operator accrual");
        assertEq(feeHook.operatorFeeAccrued(key.toId(), nonFeeToken), 0, "non-fee token accrual should stay zero");
        assertEq(feeToken.balanceOf(hook), accruedFeeToken, "hook fee token balance should match accrual");
        assertEq(nonFeeToken.balanceOf(hook), 0, "hook non-fee token balance should stay zero");
    }
    function assertNoLpFees() internal {
        (, uint256 lpCurrency0Gain, uint256 lpCurrency1Gain) = collectFee();

        assertEq(lpCurrency0Gain, 0, "LP should not collect currency0 fee");
        assertEq(lpCurrency1Gain, 0, "LP should not collect currency1 fee");
    }
    function assertCleanRevert(Balances memory beforeSwap) internal view {
        checkBalances(beforeSwap);
        assertNoAccrual();
    }
    function swapLog(SwapResult memory result, uint256 expectedOperatorFee) internal pure {
        console2.log("currency0Spent", result.currency0Spent);
        console2.log("currency0Received", result.currency0Received);
        console2.log("currency1Spent", result.currency1Spent);
        console2.log("currency1Received", result.currency1Received);
        console2.log("adminCurrency0Gain", result.adminCurrency0Gain);
        console2.log("adminCurrency1Gain", result.adminCurrency1Gain);
        console2.log("hookCurrency0Gain", result.hookCurrency0Gain);
        console2.log("hookCurrency1Gain", result.hookCurrency1Gain);
        console2.log("expectedOperatorFee", expectedOperatorFee);
    }
    function checkOperatorFee(SwapResult memory result, uint256 expectedOperatorFee)
        internal
        returns (uint256 claimedFeeToken)
    {
        assertFee(result, expectedOperatorFee);
        assertEq(feeHook.operatorFeeAccrued(key.toId(), nonFeeToken), 0, "non-fee token accrual should stay zero");

        claimedFeeToken = claimOperatorFee(feeToken);
        uint256 claimedNonFeeToken = claimOperatorFee(nonFeeToken);

        assertApproxEqAbs(claimedFeeToken, expectedOperatorFee, 1, "wrong claimed fee token operator fee");
        assertEq(claimedNonFeeToken, 0, "operator should not claim non-fee token");
        assertEq(feeToken.balanceOf(hook), 0, "hook fee token should be empty after claim");
        assertEq(nonFeeToken.balanceOf(hook), 0, "hook non-fee token should stay empty");
    }
    function checkLpFees(bool zeroForOne) internal {
        checkLpFees(key, lpTokenId, baseTickLower, baseTickUpper, zeroForOne);
    }
    function checkLpFees(PoolKey memory pool, uint256 tokenId, int24 tickLower, int24 tickUpper, bool zeroForOne)
        internal
    {
        (BalanceDelta expectedFees, uint256 lpCurrency0Gain, uint256 lpCurrency1Gain) =
            collectFee(pool, tickLower, tickUpper, tokenId);
        uint256 expectedLpCurrency0Fee = uint256(uint128(expectedFees.amount0()));
        uint256 expectedLpCurrency1Fee = uint256(uint128(expectedFees.amount1()));

        console2.log("LPFee: expected currency0 fee", expectedLpCurrency0Fee);
        console2.log("LPFee: expected currency1 fee", expectedLpCurrency1Fee);
        console2.log("LPFee: collected currency0 fee", lpCurrency0Gain);
        console2.log("LPFee: collected currency1 fee", lpCurrency1Gain);

        assertEq(lpCurrency0Gain, expectedLpCurrency0Fee, "wrong LP currency0 fee");
        assertEq(lpCurrency1Gain, expectedLpCurrency1Fee, "wrong LP currency1 fee");

        if (zeroForOne) {
            if (expectedLpCurrency0Fee > 0) {
                assertGt(lpCurrency0Gain, 0, "LP should collect currency0 input-side fee");
            } else {
                assertEq(lpCurrency0Gain, 0, "LP currency0 fee should stay zero when quote is zero");
            }
            assertEq(lpCurrency1Gain, 0, "LP should not collect currency1 output fee");
        } else {
            assertEq(lpCurrency0Gain, 0, "LP should not collect currency0 output fee");
            if (expectedLpCurrency1Fee > 0) {
                assertGt(lpCurrency1Gain, 0, "LP should collect currency1 input-side fee");
            } else {
                assertEq(lpCurrency1Gain, 0, "LP currency1 fee should stay zero when quote is zero");
            }
        }
    }
    function checkBalances(Balances memory beforeSwap) internal view {
        Balances memory afterSwap = _balances();

        assertEq(afterSwap.swapperCurrency0, beforeSwap.swapperCurrency0, "swapper currency0 should not change");
        assertEq(afterSwap.swapperCurrency1, beforeSwap.swapperCurrency1, "swapper currency1 should not change");
        assertEq(afterSwap.adminCurrency0, beforeSwap.adminCurrency0, "admin currency0 should not change");
        assertEq(afterSwap.adminCurrency1, beforeSwap.adminCurrency1, "admin currency1 should not change");
        assertEq(afterSwap.hookCurrency0, beforeSwap.hookCurrency0, "hook currency0 should not change");
        assertEq(afterSwap.hookCurrency1, beforeSwap.hookCurrency1, "hook currency1 should not change");
    }

    function _decrease(uint256 beforeBalance, uint256 afterBalance) internal pure returns (uint256) {
        return beforeBalance > afterBalance ? beforeBalance - afterBalance : 0;
    }

    function _increase(uint256 beforeBalance, uint256 afterBalance) internal pure returns (uint256) {
        return afterBalance > beforeBalance ? afterBalance - beforeBalance : 0;
    }
}
