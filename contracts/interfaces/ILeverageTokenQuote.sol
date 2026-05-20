// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface ILeverageTokenQuote {
    function baseToLtAmount(uint256 baseAmount) external view returns (uint256 ltAmount);

    function ltToBaseAmount(uint256 ltAmount) external view returns (uint256 baseAmount);
}
