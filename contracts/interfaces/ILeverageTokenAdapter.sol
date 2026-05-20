// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface ILeverageTokenAdapter {
    function mint(
        address leverageToken,
        uint256 usdcAmount,
        uint256 minLeverageTokenOut,
        address recipient
    ) external returns (uint256 leverageTokenOut);

    function redeem(
        address leverageToken,
        uint256 leverageTokenAmount,
        uint256 minUsdcOut,
        address recipient
    ) external returns (uint256 usdcOut);

    function valueInUsdc(address leverageToken, uint256 leverageTokenAmount) external view returns (uint256 usdcAmount);
}
