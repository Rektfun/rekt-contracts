// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MockERC20} from "./MockERC20.sol";

contract MockBounceLeveragedToken is MockERC20 {
    using SafeERC20 for IERC20;

    IERC20 public immutable baseAsset;
    uint256 public exchangeRate = 1e18;
    uint256 public targetLeverage = 5e18;
    bool public isLong = true;
    string public targetAsset = "HYPE";
    uint256 public totalAssets;

    constructor(address baseAsset_) MockERC20("HYPE 5x Long", "HYPE5L", 18) {
        baseAsset = IERC20(baseAsset_);
    }

    function setExchangeRate(uint256 exchangeRate_) external {
        exchangeRate = exchangeRate_;
    }

    function mint(address to, uint256 baseAmount, uint256 minLtAmount) external returns (uint256 ltAmount) {
        baseAsset.safeTransferFrom(msg.sender, address(this), baseAmount);
        ltAmount = (baseAmount * 1e30) / exchangeRate;
        require(ltAmount >= minLtAmount, "LT_SLIPPAGE");
        totalAssets += baseAmount;
        _mint(to, ltAmount);
    }

    function redeem(address to, uint256 ltAmount, uint256 minBaseAmount) external returns (uint256 baseAmount) {
        _burn(msg.sender, ltAmount);
        baseAmount = (ltAmount * exchangeRate) / 1e30;
        require(baseAmount >= minBaseAmount, "BASE_SLIPPAGE");
        totalAssets -= baseAmount;
        baseAsset.safeTransfer(to, baseAmount);
    }

    function baseToLtAmount(uint256 baseAmount) external view returns (uint256 ltAmount) {
        return (baseAmount * 1e30) / exchangeRate;
    }

    function ltToBaseAmount(uint256 ltAmount) external view returns (uint256 baseAmount) {
        return (ltAmount * exchangeRate) / 1e30;
    }
}
