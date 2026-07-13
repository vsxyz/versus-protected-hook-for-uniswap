// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

abstract contract Errors {
    error InvalidRecipient();
    error InvalidFeeShares(uint256 totalShares, uint256 lpShares, uint256 protocolShares, uint256 operatorShares);
    error InvalidTotalFee(uint24 totalFeePips);
    error TotalFeePipsMismatch(uint24 totalFeePips, uint256 totalShares);
    error Unauthorized();
    error UnauthorizedPendingOperator();
}
