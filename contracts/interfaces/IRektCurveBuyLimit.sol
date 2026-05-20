// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IRektCurveBuyLimit {
    function maxBuyLeverageTokenIn(address pair) external view returns (uint256);
    function markGraduated(address pair) external;
}
