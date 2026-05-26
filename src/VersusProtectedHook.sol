// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {HookInterfaces} from "./abstract/HookInterfaces.sol";
import {GetVariables} from "./abstract/GetVariables.sol";
import {Modifiers} from "./abstract/Modifiers.sol";
import {Ownable} from "@openzeppelin-contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin-contracts/access/Ownable2Step.sol";
contract VersusProtectedHook is HookInterfaces, GetVariables, Modifiers, Ownable2Step {
    constructor(
        IPoolManager _manager,
        address _owner,
        address _protocolWallet,
        address _operator,
        uint256 _lpShares,
        uint256 _protocolShares,
        uint256 _operatorShares,
        uint24 _initialTotalFeePips
    )
        HookInterfaces(_manager)
        Ownable(_owner)
    {
        if (_protocolWallet == address(0) || _operator == address(0)) revert InvalidRecipient();

        protocolWallet = _protocolWallet;
        operatorWallet = _operator;
        _setFeeShares(_lpShares, _protocolShares, _operatorShares);
        // _initialTotalFeePips must equal _lpShares + _protocolShares + _operatorShares.
        // _setTotalFeePips enforces this invariant with TotalFeePipsMismatch.
        _setTotalFeePips(_initialTotalFeePips);
    }

    receive() external payable {}

    // ----- Admin functions -----

    function setPoolFeeCurrency(PoolId poolId, Currency feeCurrency) external onlyOwner {
        _setPoolFeeCurrency(poolId, feeCurrency);
    }

    function setProtocol(address newProtocolWallet) external onlyOwner {
        _setProtocol(newProtocolWallet);
    }

    function setOperator(address newOperator) external onlyOwner {
        _setOperator(newOperator);
    }

    // ----- View functions -----

    function poolFeeCurrency(PoolId poolId) external view returns (Currency feeCurrency, bool isConfigured) {
        return _poolFeeCurrencyConfig(poolId);
    }

    function lpFeePipsForSwap(PoolKey calldata key, bool zeroForOne) external view returns (uint24) {
        return _lpFeePipsForSwap(key.toId(), key.currency0, key.currency1, zeroForOne);
    }

    function operatorFeeAccrued(PoolId poolId, Currency currency) external view returns (uint256 amount) {
        amount = _operatorFeeAccrued(poolId, currency);
    }

    function protocolFeeAccrued(PoolId poolId, Currency currency) external view returns (uint256 amount) {
        amount = _protocolFeeAccrued(poolId, currency);
    }

    function operatorFeesAccrued(PoolId poolId, Currency[] calldata currencies)
        external
        view
        returns (uint256[] memory amounts)
    {
        amounts = _operatorFeesAccrued(poolId, currencies);
    }

    function protocolFeesAccrued(PoolId poolId, Currency[] calldata currencies)
        external
        view
        returns (uint256[] memory amounts)
    {
        amounts = _protocolFeesAccrued(poolId, currencies);
    }

    // ----- Protocol functions -----

    function claimProtocolFee(PoolId poolId, Currency currency) external onlyProtocol returns (uint256 amount) {
        amount = _claimProtocolFee(poolId, currency);
    }

    function claimProtocolFees(PoolId poolId, Currency[] calldata currencies)
        external
        onlyProtocol
        returns (uint256[] memory amounts)
    {
        amounts = _claimProtocolFees(poolId, currencies);
    }

    // ----- Operator functions -----

    function acceptOperator() external onlyPendingOperator {
        _acceptOperator();
    }

    function claimOperatorFee(PoolId poolId, Currency currency) external onlyOperator returns (uint256 amount) {
        amount = _claimOperatorFee(poolId, currency);
    }

    function claimOperatorFees(PoolId poolId, Currency[] calldata currencies)
        external
        onlyOperator
        returns (uint256[] memory amounts)
    {
        amounts = _claimOperatorFees(poolId, currencies);
    }

}
