// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IRektLPLock {
    function registerLocker(address locker) external;
    function recordLock(address token, address lpPair, uint256 amount) external;
}
