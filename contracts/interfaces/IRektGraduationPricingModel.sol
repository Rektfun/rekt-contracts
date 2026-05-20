// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IRektGraduationPricingModel {
    function canGraduate(address pair) external view returns (bool);
    function graduationReserveValue(address pair) external view returns (uint256);
}
