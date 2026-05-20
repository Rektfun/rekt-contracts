// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IRektGraduationLiquidityModel {
    function graduationLiquidity(address pair)
        external
        view
        returns (
            uint256 memeTokenAmount,
            uint256 leverageTokenAmount,
            uint256 lpReserveBurned,
            uint256 unsoldCurveBurned
        );
}
