// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IRektPricingModel {
    function onBuy(
        address pair,
        uint256 usdcIn,
        uint256 netUsdcIn,
        uint256 leverageTokenIn
    ) external returns (uint256 memeTokenOut);

    function onSell(
        address pair,
        uint256 memeTokenIn
    ) external returns (uint256 leverageTokenOut);
}
