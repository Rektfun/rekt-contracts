// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ILeverageTokenAdapter} from "../interfaces/ILeverageTokenAdapter.sol";

contract DisabledLeverageTokenAdapter is ILeverageTokenAdapter {
    error AdapterDisabled();

    function mint(
        address,
        uint256,
        uint256,
        address
    ) external pure returns (uint256) {
        revert AdapterDisabled();
    }

    function redeem(
        address,
        uint256,
        uint256,
        address
    ) external pure returns (uint256) {
        revert AdapterDisabled();
    }

    function valueInUsdc(address, uint256) external pure returns (uint256) {
        revert AdapterDisabled();
    }
}
