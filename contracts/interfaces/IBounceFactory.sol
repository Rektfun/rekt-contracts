// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IBounceFactory {
    function ltExists(address ltAddress) external view returns (bool);
}
