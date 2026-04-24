// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {Errors} from "./Errors.sol";
import {Variables} from "./Variables.sol";

abstract contract Modifiers is Errors, Variables {
    modifier onlyOperator() {
        if (msg.sender != operatorWallet) revert Unauthorized();
        _;
    }

    modifier onlyPendingOperator() {
        if (msg.sender != pendingOperator) revert UnauthorizedPendingOperator();
        _;
    }
}
