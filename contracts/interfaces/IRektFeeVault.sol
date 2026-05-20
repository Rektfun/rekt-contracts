// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IRektFeeVault {
    function isDepositor(address depositor) external view returns (bool);
    function registerDepositor(address depositor) external;
    function accrue(address token, address creator, uint256 creatorAmount, uint256 protocolAmount, bool isBuy) external;
    function accrue(
        address token,
        address creator,
        uint256 creatorAmount,
        uint256 protocolAmount,
        uint256 keeperAmount,
        bool isBuy
    ) external;
}
