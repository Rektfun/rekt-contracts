// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

contract MockBounceGlobalStorage {
    address public factory;

    constructor(address factory_) {
        factory = factory_;
    }

    function setFactory(address factory_) external {
        factory = factory_;
    }
}
