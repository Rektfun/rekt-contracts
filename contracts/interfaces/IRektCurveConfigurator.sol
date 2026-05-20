// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IRektCurveConfigurator {
    function configurePairCustomWithValue(
        address pair,
        uint256 virtualLtReserve,
        uint256 curveSupply,
        uint256 graduationSupply,
        uint256 graduationUsdcValue
    ) external;
}
