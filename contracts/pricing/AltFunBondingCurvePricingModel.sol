// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ILeverageTokenAdapter} from "../interfaces/ILeverageTokenAdapter.sol";
import {ILeverageTokenQuote} from "../interfaces/ILeverageTokenQuote.sol";
import {IRektPricingModel} from "../interfaces/IRektPricingModel.sol";

interface IRektPairValuationSource {
    function adapter() external view returns (ILeverageTokenAdapter);
    function leverageToken() external view returns (address);
}

contract AltFunBondingCurvePricingModel is Ownable, IRektPricingModel {
    uint256 public constant DEFAULT_CURVE_SUPPLY = 1_000_000_000 ether;
    uint256 public constant DEFAULT_GRADUATION_SUPPLY = 250_000_000 ether;
    uint256 public constant DEFAULT_GRADUATION_USDC_VALUE = 9_000e6;

    struct PairState {
        uint256 k;
        uint256 curveSupply;
        uint256 virtualLtReserve;
        uint256 actualLtReserve;
        uint256 graduationSupply;
        uint256 graduationUsdcValue;
        bool configured;
        bool graduated;
    }

    mapping(address => PairState) public pairState;
    mapping(address => bool) public configurators;

    event PairConfigured(
        address indexed pair,
        uint256 virtualLtReserve,
        uint256 curveSupply,
        uint256 graduationSupply,
        uint256 graduationUsdcValue,
        uint256 k
    );
    event PairSynced(address indexed pair, uint256 curveSupply, uint256 actualLtReserve, bool graduated);
    event ConfiguratorSet(address indexed configurator, bool allowed);

    error NotPair();
    error PairNotConfigured();
    error PairAlreadyConfigured();
    error PairGraduated();
    error ZeroAmount();
    error InvalidConfig();
    error BuyTooLarge();
    error SellTooLarge();

    constructor(address owner_) Ownable(owner_) {}

    modifier onlyConfigurator() {
        if (msg.sender != owner() && !configurators[msg.sender]) revert OwnableUnauthorizedAccount(msg.sender);
        _;
    }

    function setConfigurator(address configurator, bool allowed) external onlyOwner {
        configurators[configurator] = allowed;
        emit ConfiguratorSet(configurator, allowed);
    }

    function configurePair(address pair, uint256 virtualLtReserve) external onlyOwner {
        configurePairCustom(pair, virtualLtReserve, DEFAULT_CURVE_SUPPLY, DEFAULT_GRADUATION_SUPPLY);
    }

    function configurePairCustom(
        address pair,
        uint256 virtualLtReserve,
        uint256 curveSupply,
        uint256 graduationSupply
    ) public onlyConfigurator {
        configurePairCustomWithValue(
            pair,
            virtualLtReserve,
            curveSupply,
            graduationSupply,
            DEFAULT_GRADUATION_USDC_VALUE
        );
    }

    function configurePairCustomWithValue(
        address pair,
        uint256 virtualLtReserve,
        uint256 curveSupply,
        uint256 graduationSupply,
        uint256 graduationUsdcValue
    ) public onlyConfigurator {
        if (pair == address(0) || virtualLtReserve == 0 || graduationUsdcValue == 0) revert ZeroAmount();
        if (graduationSupply == 0 || graduationSupply >= curveSupply) revert InvalidConfig();

        PairState storage state = pairState[pair];
        if (state.configured) revert PairAlreadyConfigured();

        uint256 k = curveSupply * virtualLtReserve;
        state.k = k;
        state.curveSupply = curveSupply;
        state.virtualLtReserve = virtualLtReserve;
        state.graduationSupply = graduationSupply;
        state.graduationUsdcValue = graduationUsdcValue;
        state.configured = true;

        emit PairConfigured(pair, virtualLtReserve, curveSupply, graduationSupply, graduationUsdcValue, k);
    }

    function quoteBuy(address pair, uint256 leverageTokenIn) public view returns (uint256 memeTokenOut) {
        PairState storage state = pairState[pair];
        if (!state.configured) revert PairNotConfigured();
        if (state.graduated) revert PairGraduated();
        if (leverageTokenIn == 0) revert ZeroAmount();

        uint256 reserveBefore = state.virtualLtReserve + state.actualLtReserve;
        uint256 reserveAfter = reserveBefore + leverageTokenIn;
        uint256 curveSupplyAfter = state.k / reserveAfter;
        if (curveSupplyAfter < state.graduationSupply) revert BuyTooLarge();

        memeTokenOut = state.curveSupply - curveSupplyAfter;
        if (memeTokenOut == 0) revert ZeroAmount();
    }

    function quoteSell(address pair, uint256 memeTokenIn) public view returns (uint256 leverageTokenOut) {
        PairState storage state = pairState[pair];
        if (!state.configured) revert PairNotConfigured();
        if (memeTokenIn == 0) revert ZeroAmount();

        uint256 initialCurveSupply = state.k / state.virtualLtReserve;
        uint256 maxSoldOnCurve = initialCurveSupply - state.curveSupply;
        if (memeTokenIn > maxSoldOnCurve) revert SellTooLarge();

        uint256 curveSupplyAfter = state.curveSupply + memeTokenIn;
        uint256 reserveBefore = state.virtualLtReserve + state.actualLtReserve;
        uint256 reserveAfter = state.k / curveSupplyAfter;
        leverageTokenOut = reserveBefore - reserveAfter;
        if (leverageTokenOut == 0 || leverageTokenOut > state.actualLtReserve) revert SellTooLarge();
    }

    function maxBuyLeverageTokenIn(address pair) external view returns (uint256) {
        PairState storage state = pairState[pair];
        if (!state.configured || state.graduated) return 0;

        uint256 reserveBefore = state.virtualLtReserve + state.actualLtReserve;
        uint256 reserveAtGraduation = state.k / state.graduationSupply;
        uint256 ltUntilSupply = reserveAtGraduation <= reserveBefore ? 0 : reserveAtGraduation - reserveBefore;

        uint256 ltUntilValue = type(uint256).max;
        uint256 currentValue = graduationReserveValue(pair);
        if (currentValue >= state.graduationUsdcValue) return ltUntilSupply;

        IRektPairValuationSource valuationSource = IRektPairValuationSource(pair);
        address leverageToken = valuationSource.leverageToken();
        uint256 targetLt = ILeverageTokenQuote(leverageToken).baseToLtAmount(state.graduationUsdcValue);
        if (valuationSource.adapter().valueInUsdc(leverageToken, targetLt) < state.graduationUsdcValue) {
            targetLt += 1;
        }
        if (targetLt > state.actualLtReserve) {
            ltUntilValue = targetLt - state.actualLtReserve;
        } else {
            return 0;
        }

        if (ltUntilSupply == 0) return ltUntilValue;
        return ltUntilSupply < ltUntilValue ? ltUntilSupply : ltUntilValue;
    }

    function markGraduated(address pair) external {
        PairState storage state = pairState[pair];
        if (!state.configured) revert PairNotConfigured();
        if (msg.sender != pair && msg.sender != owner() && !configurators[msg.sender]) {
            revert OwnableUnauthorizedAccount(msg.sender);
        }
        if (state.graduated) return;
        state.graduated = true;
        emit PairSynced(pair, state.curveSupply, state.actualLtReserve, true);
    }

    function canGraduate(address pair) external view returns (bool) {
        PairState storage state = pairState[pair];
        if (!state.configured) return false;
        if (state.graduated || state.curveSupply <= state.graduationSupply) return true;

        return graduationReserveValue(pair) >= state.graduationUsdcValue;
    }

    function graduationReserveValue(address pair) public view returns (uint256) {
        PairState storage state = pairState[pair];
        if (!state.configured || state.actualLtReserve == 0) return 0;

        IRektPairValuationSource valuationSource = IRektPairValuationSource(pair);
        return valuationSource.adapter().valueInUsdc(valuationSource.leverageToken(), state.actualLtReserve);
    }

    function graduationLiquidity(address pair)
        external
        view
        returns (
            uint256 memeTokenAmount,
            uint256 leverageTokenAmount,
            uint256 lpReserveBurned,
            uint256 unsoldCurveBurned
        )
    {
        PairState storage state = pairState[pair];
        if (!state.configured) revert PairNotConfigured();
        if (state.actualLtReserve == 0) revert ZeroAmount();

        uint256 reserveBefore = state.virtualLtReserve + state.actualLtReserve;
        memeTokenAmount = (state.actualLtReserve * state.curveSupply) / reserveBefore;
        if (memeTokenAmount > state.graduationSupply) {
            memeTokenAmount = state.graduationSupply;
        }

        leverageTokenAmount = state.actualLtReserve;
        lpReserveBurned = state.graduationSupply - memeTokenAmount;
        if (state.curveSupply > state.graduationSupply) {
            unsoldCurveBurned = state.curveSupply - state.graduationSupply;
        }
    }

    function onBuy(
        address pair,
        uint256,
        uint256,
        uint256 leverageTokenIn
    ) external returns (uint256 memeTokenOut) {
        if (msg.sender != pair) revert NotPair();
        memeTokenOut = quoteBuy(pair, leverageTokenIn);

        PairState storage state = pairState[pair];
        state.curveSupply -= memeTokenOut;
        state.actualLtReserve += leverageTokenIn;
        if (state.curveSupply == state.graduationSupply) {
            state.graduated = true;
        }

        emit PairSynced(pair, state.curveSupply, state.actualLtReserve, state.graduated);
    }

    function onSell(address pair, uint256 memeTokenIn) external returns (uint256 leverageTokenOut) {
        if (msg.sender != pair) revert NotPair();
        leverageTokenOut = quoteSell(pair, memeTokenIn);

        PairState storage state = pairState[pair];
        state.curveSupply += memeTokenIn;
        state.actualLtReserve -= leverageTokenOut;
        if (state.graduated && state.curveSupply > state.graduationSupply) {
            state.graduated = false;
        }

        emit PairSynced(pair, state.curveSupply, state.actualLtReserve, state.graduated);
    }
}
