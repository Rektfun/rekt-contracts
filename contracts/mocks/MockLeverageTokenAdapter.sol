// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ILeverageTokenAdapter} from "../interfaces/ILeverageTokenAdapter.sol";
import {MockERC20} from "./MockERC20.sol";

contract MockLeverageTokenAdapter is ILeverageTokenAdapter {
    using SafeERC20 for IERC20;

    IERC20 public immutable usdc;
    uint256 public usdcPerLt = 1e6;

    constructor(address usdc_) {
        usdc = IERC20(usdc_);
    }

    function setUsdcPerLt(uint256 usdcPerLt_) external {
        usdcPerLt = usdcPerLt_;
    }

    function mint(
        address leverageToken,
        uint256 usdcAmount,
        uint256 minLeverageTokenOut,
        address recipient
    ) external returns (uint256 leverageTokenOut) {
        usdc.safeTransferFrom(msg.sender, address(this), usdcAmount);
        leverageTokenOut = (usdcAmount * 1e18) / usdcPerLt;
        require(leverageTokenOut >= minLeverageTokenOut, "LT_SLIPPAGE");
        MockERC20(leverageToken).mint(recipient, leverageTokenOut);
    }

    function redeem(
        address leverageToken,
        uint256 leverageTokenAmount,
        uint256 minUsdcOut,
        address recipient
    ) external returns (uint256 usdcOut) {
        IERC20(leverageToken).safeTransferFrom(msg.sender, address(this), leverageTokenAmount);
        MockERC20(leverageToken).burn(address(this), leverageTokenAmount);
        usdcOut = (leverageTokenAmount * usdcPerLt) / 1e18;
        require(usdcOut >= minUsdcOut, "USDC_SLIPPAGE");
        usdc.safeTransfer(recipient, usdcOut);
    }

    function valueInUsdc(address, uint256 leverageTokenAmount) external view returns (uint256 usdcAmount) {
        return (leverageTokenAmount * usdcPerLt) / 1e18;
    }
}
