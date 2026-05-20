// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IRektPair {
    function buyFor(
        address recipient,
        uint256 usdcAmount,
        uint256 minLeverageTokenOut,
        uint256 minMemeTokenOut
    ) external;

    function sellTo(address recipient, uint256 memeTokenIn, uint256 minUsdcOut) external;

    function isGraduating() external view returns (bool);

    function canGraduate() external view returns (bool);

    function graduated() external view returns (bool);

    function triggerGraduation() external;

    function finalizeGraduation(
        uint256 minMemeTokenAmount,
        uint256 minLeverageTokenAmount,
        uint256 deadline
    ) external returns (uint256 liquidity);
}
