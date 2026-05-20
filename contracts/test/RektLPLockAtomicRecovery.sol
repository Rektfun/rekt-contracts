// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {RektLPLock} from "../RektLPLock.sol";

interface IHyperSwapV2PairBurn {
    function burn(address to) external returns (uint256 amount0, uint256 amount1);
}

/// @notice Test-only locker implementation for the atomic LP recovery invariant.
/// @dev Never leave this as the active production LPLock implementation.
contract RektLPLockAtomicRecovery is RektLPLock {
    using SafeERC20 for IERC20;

    error ZeroAmount();

    function recoverAndBurnLp(
        address lpPair,
        address recipient,
        uint256 amount
    ) external onlyOwner returns (uint256 amount0, uint256 amount1) {
        if (lpPair == address(0) || recipient == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();

        IERC20(lpPair).safeTransfer(lpPair, amount);
        return IHyperSwapV2PairBurn(lpPair).burn(recipient);
    }
}
