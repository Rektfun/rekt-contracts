// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ILeverageTokenAdapter} from "./ILeverageTokenAdapter.sol";

interface IRektPostGraduationPair {
    function graduated() external view returns (bool);
    function isGraduating() external view returns (bool);
    function hyperswapPair() external view returns (address);
    function memeToken() external view returns (address);
    function leverageToken() external view returns (address);
    function adapter() external view returns (ILeverageTokenAdapter);
    function feeVault() external view returns (address);
    function creator() external view returns (address);
    function protocolFeeBps() external view returns (uint16);
    function creatorFeeBps() external view returns (uint16);
    function keeperFeeBps() external view returns (uint16);
}
