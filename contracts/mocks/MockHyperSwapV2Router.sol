// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {MockHyperSwapV2Factory} from "./MockHyperSwapV2Factory.sol";
import {MockHyperSwapV2Pair} from "./MockHyperSwapV2Pair.sol";

contract MockHyperSwapV2Router {
    using SafeERC20 for IERC20;

    address public immutable factory;
    uint256 public lastAmountAMin;
    uint256 public lastAmountBMin;

    constructor(address factory_) {
        factory = factory_;
    }

    function addLiquidity(
        address tokenA,
        address tokenB,
        uint256 amountADesired,
        uint256 amountBDesired,
        uint256 amountAMin,
        uint256 amountBMin,
        address to,
        uint256 deadline
    ) external returns (uint256 amountA, uint256 amountB, uint256 liquidity) {
        require(block.timestamp <= deadline, "EXPIRED");
        lastAmountAMin = amountAMin;
        lastAmountBMin = amountBMin;

        address pair = MockHyperSwapV2Factory(factory).getPair(tokenA, tokenB);
        if (pair == address(0)) {
            pair = MockHyperSwapV2Factory(factory).createPair(tokenA, tokenB);
        }

        (amountA, amountB) = _quoteLiquidity(pair, tokenA, amountADesired, amountBDesired);
        require(amountA >= amountAMin, "TOKEN_A_SLIPPAGE");
        require(amountB >= amountBMin, "TOKEN_B_SLIPPAGE");

        IERC20(tokenA).safeTransferFrom(msg.sender, pair, amountA);
        IERC20(tokenB).safeTransferFrom(msg.sender, pair, amountB);
        liquidity = MockHyperSwapV2Pair(pair).mint(to);
    }

    function _quoteLiquidity(
        address pair,
        address tokenA,
        uint256 amountADesired,
        uint256 amountBDesired
    ) internal view returns (uint256 amountA, uint256 amountB) {
        (uint112 reserve0, uint112 reserve1,) = MockHyperSwapV2Pair(pair).getReserves();
        bool aIsToken0 = MockHyperSwapV2Pair(pair).token0() == tokenA;
        (uint256 reserveA, uint256 reserveB) =
            aIsToken0 ? (uint256(reserve0), uint256(reserve1)) : (uint256(reserve1), uint256(reserve0));

        if (reserveA == 0 && reserveB == 0) {
            return (amountADesired, amountBDesired);
        }

        uint256 amountBOptimal = (amountADesired * reserveB) / reserveA;
        if (amountBOptimal <= amountBDesired) {
            return (amountADesired, amountBOptimal);
        }
        return ((amountBDesired * reserveA) / reserveB, amountBDesired);
    }
}
