// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IRektPricingModel} from "../interfaces/IRektPricingModel.sol";

contract ProportionalPricingModel is Ownable, IRektPricingModel {
    uint256 public constant WAD = 1e18;

    struct PairState {
        uint256 memeSupply;
        uint256 leverageTokenReserve;
        uint256 initialMemePerLeverageToken;
        bool configured;
    }

    mapping(address => PairState) public pairState;

    event PairConfigured(address indexed pair, uint256 initialMemePerLeverageToken);
    event PairSynced(address indexed pair, uint256 memeSupply, uint256 leverageTokenReserve);

    error NotPair();
    error PairNotConfigured();
    error ZeroAmount();
    error EmptySupply();

    constructor(address owner_) Ownable(owner_) {}

    function configurePair(address pair, uint256 initialMemePerLeverageToken) external onlyOwner {
        if (pair == address(0) || initialMemePerLeverageToken == 0) revert ZeroAmount();
        PairState storage state = pairState[pair];
        state.initialMemePerLeverageToken = initialMemePerLeverageToken;
        state.configured = true;
        emit PairConfigured(pair, initialMemePerLeverageToken);
    }

    function onBuy(
        address pair,
        uint256,
        uint256,
        uint256 leverageTokenIn
    ) external returns (uint256 memeTokenOut) {
        if (msg.sender != pair) revert NotPair();
        if (leverageTokenIn == 0) revert ZeroAmount();

        PairState storage state = pairState[pair];
        if (!state.configured) revert PairNotConfigured();

        if (state.memeSupply == 0 || state.leverageTokenReserve == 0) {
            memeTokenOut = (leverageTokenIn * state.initialMemePerLeverageToken) / WAD;
        } else {
            memeTokenOut = (leverageTokenIn * state.memeSupply) / state.leverageTokenReserve;
        }
        if (memeTokenOut == 0) revert ZeroAmount();

        state.memeSupply += memeTokenOut;
        state.leverageTokenReserve += leverageTokenIn;
        emit PairSynced(pair, state.memeSupply, state.leverageTokenReserve);
    }

    function onSell(address pair, uint256 memeTokenIn) external returns (uint256 leverageTokenOut) {
        if (msg.sender != pair) revert NotPair();
        if (memeTokenIn == 0) revert ZeroAmount();

        PairState storage state = pairState[pair];
        if (!state.configured) revert PairNotConfigured();
        if (state.memeSupply == 0) revert EmptySupply();

        leverageTokenOut = (memeTokenIn * state.leverageTokenReserve) / state.memeSupply;
        if (leverageTokenOut == 0) revert ZeroAmount();

        state.memeSupply -= memeTokenIn;
        state.leverageTokenReserve -= leverageTokenOut;
        emit PairSynced(pair, state.memeSupply, state.leverageTokenReserve);
    }
}
