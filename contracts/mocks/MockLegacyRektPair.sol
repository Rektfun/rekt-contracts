// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ILeverageTokenAdapter} from "../interfaces/ILeverageTokenAdapter.sol";

contract MockLegacyRektPair {
    using SafeERC20 for IERC20;

    IERC20 public immutable usdc;
    address public memeToken;
    address public leverageToken;
    address public hyperswapPair;
    ILeverageTokenAdapter public adapter;
    address public feeVault;
    address public creator;
    bool public graduated;
    uint16 public protocolFeeBps = 95;
    uint16 public creatorFeeBps = 30;

    event LegacyBuyFor(address indexed recipient, uint256 amount);

    constructor(address usdc_) {
        usdc = IERC20(usdc_);
    }

    function configureGraduated(
        address memeToken_,
        address leverageToken_,
        address hyperswapPair_,
        address adapter_,
        address feeVault_,
        address creator_
    ) external {
        memeToken = memeToken_;
        leverageToken = leverageToken_;
        hyperswapPair = hyperswapPair_;
        adapter = ILeverageTokenAdapter(adapter_);
        feeVault = feeVault_;
        creator = creator_;
        graduated = true;
    }

    function buyFor(
        address recipient,
        uint256 usdcAmount,
        uint256,
        uint256
    ) external {
        usdc.safeTransferFrom(msg.sender, address(this), usdcAmount);
        emit LegacyBuyFor(recipient, usdcAmount);
    }
}
