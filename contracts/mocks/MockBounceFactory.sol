// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

contract MockBounceFactory {
    mapping(address => bool) public ltExists;

    function setLtExists(address leverageToken, bool exists) external {
        ltExists[leverageToken] = exists;
    }
}
