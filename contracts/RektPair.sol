// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {RektToken} from "./RektToken.sol";
import {ILeverageTokenAdapter} from "./interfaces/ILeverageTokenAdapter.sol";
import {ILeverageTokenQuote} from "./interfaces/ILeverageTokenQuote.sol";
import {IHyperSwapV2Factory} from "./interfaces/IHyperSwapV2Factory.sol";
import {IHyperSwapV2Pair} from "./interfaces/IHyperSwapV2Pair.sol";
import {IHyperSwapV2Router} from "./interfaces/IHyperSwapV2Router.sol";
import {IRektCurveBuyLimit} from "./interfaces/IRektCurveBuyLimit.sol";
import {IRektGraduationLiquidityModel} from "./interfaces/IRektGraduationLiquidityModel.sol";
import {IRektGraduationPricingModel} from "./interfaces/IRektGraduationPricingModel.sol";
import {IRektFeeVault} from "./interfaces/IRektFeeVault.sol";
import {IRektLPLock} from "./interfaces/IRektLPLock.sol";
import {IRektPricingModel} from "./interfaces/IRektPricingModel.sol";

contract RektPair is Pausable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint256 public constant BPS = 10_000;
    uint256 public constant MAX_TOTAL_FEE_BPS = 200;
    uint256 public constant MIN_LEVERAGE_MINT_USDC = 10e6;
    uint256 public constant MIN_LEVERAGE_REDEEM_USDC = 10e6;
    IERC20 public usdc;
    IERC20 public leverageToken;
    RektToken public memeToken;
    ILeverageTokenAdapter public adapter;
    IRektPricingModel public pricingModel;
    IRektLPLock public lpLock;

    address public owner;
    address public creator;
    address public feeVault;
    uint16 public protocolFeeBps;
    uint16 public creatorFeeBps;
    uint16 public keeperFeeBps;
    bool public tradingEnabled;
    bool public graduationStarted;
    uint256 public launchBlock;
    uint256 public tradingDelayBlocks;
    bool public seedBuyUsed;

    uint256 public leverageTokenReserve;
    uint256 public minBuyUsdc;
    uint256 public minSellUsdc;
    address public graduationRouter;
    bool public graduated;
    address public hyperswapPair;
    uint256 public pendingGraduationMemeTokenAmount;
    uint256 public pendingGraduationLeverageTokenAmount;
    uint256 public pendingGraduationLpReserveBurned;
    uint256 public pendingGraduationUnsoldCurveBurned;
    bool private initialized;
    address public tradingRouter;

    struct GraduationSeed {
        uint256 memeTokenAmount;
        uint256 leverageTokenAmount;
        uint256 minMemeTokenAmount;
        uint256 minLeverageTokenAmount;
        uint256 deadline;
    }

    struct LiquidityResult {
        uint256 usedMemeTokenAmount;
        uint256 usedLeverageTokenAmount;
        uint256 mintedLiquidity;
    }

    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event AdapterSet(address indexed adapter);
    event PricingModelSet(address indexed pricingModel);
    event FeeConfigSet(address indexed feeVault, uint16 protocolFeeBps, uint16 creatorFeeBps, uint16 keeperFeeBps);
    event CreatorSet(address indexed creator);
    event TradingRouterSet(address indexed router);
    event TradingEnabledSet(bool enabled);
    event GraduationStarted(
        address indexed trigger,
        uint256 reserveValue,
        uint256 memeTokenAmount,
        uint256 leverageTokenAmount,
        uint256 lpReserveBurned,
        uint256 unsoldCurveBurned
    );
    event TradingRulesSet(uint256 minBuyUsdc, uint256 minSellUsdc);
    event TradingDelaySet(uint256 launchBlock, uint256 delayBlocks);
    event GraduationRouterSet(address indexed router);
    event LPLockSet(address indexed lpLock);
    event Bought(
        address indexed buyer,
        uint256 usdcIn,
        uint256 leverageTokenOut,
        uint256 memeTokenOut
    );
    event Sold(
        address indexed seller,
        uint256 memeTokenIn,
        uint256 leverageTokenIn,
        uint256 usdcOut
    );
    event GraduationFinalized(
        address indexed hyperswapPair,
        uint256 memeTokenAmount,
        uint256 leverageTokenAmount,
        uint256 liquidity,
        address indexed lpRecipient
    );

    error TradingDisabled();
    error FeeTooHigh();
    error ZeroAddress();
    error ZeroAmount();
    error AmountTooSmall();
    error Slippage();
    error PricingModelNotSet();
    error GraduationConfigNotSet();
    error GraduationNotReady();
    error AlreadyGraduated();
    error AlreadyInitialized();
    error InvalidDeadline();
    error FeeVaultNotConfigured();
    error NotCreator();
    error TradingNotOpen();
    error Unauthorized();
    error MarketAlreadyActive();
    error GraduationPending();

    constructor() {
        initialized = true;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    modifier onlyBeforeFirstFill() {
        if (memeToken.totalSupply() != 0 || leverageTokenReserve != 0 || seedBuyUsed) revert MarketAlreadyActive();
        _;
    }

    function initialize(
        address usdc_,
        address leverageToken_,
        address memeToken_,
        address adapter_,
        address pricingModel_,
        address creator_,
        address feeVault_,
        uint16 protocolFeeBps_,
        uint16 creatorFeeBps_,
        uint16 keeperFeeBps_,
        address lpLock_,
        address tradingRouter_,
        address owner_
    ) external {
        if (initialized) revert AlreadyInitialized();
        if (
            usdc_ == address(0) ||
            leverageToken_ == address(0) ||
            memeToken_ == address(0) ||
            adapter_ == address(0) ||
            pricingModel_ == address(0) ||
            creator_ == address(0) ||
            feeVault_ == address(0) ||
            lpLock_ == address(0) ||
            tradingRouter_ == address(0) ||
            owner_ == address(0)
        ) revert ZeroAddress();
        if (uint256(protocolFeeBps_) + uint256(creatorFeeBps_) + uint256(keeperFeeBps_) > MAX_TOTAL_FEE_BPS) {
            revert FeeTooHigh();
        }

        initialized = true;
        owner = owner_;
        usdc = IERC20(usdc_);
        leverageToken = IERC20(leverageToken_);
        memeToken = RektToken(memeToken_);
        adapter = ILeverageTokenAdapter(adapter_);
        pricingModel = IRektPricingModel(pricingModel_);
        creator = creator_;
        feeVault = feeVault_;
        protocolFeeBps = protocolFeeBps_;
        creatorFeeBps = creatorFeeBps_;
        keeperFeeBps = keeperFeeBps_;
        lpLock = IRektLPLock(lpLock_);
        tradingRouter = tradingRouter_;
        minBuyUsdc = 10e6;
        minSellUsdc = 0;
        launchBlock = block.number;
        tradingDelayBlocks = 3;

        emit OwnershipTransferred(address(0), owner_);
        emit AdapterSet(adapter_);
        emit PricingModelSet(pricingModel_);
        emit FeeConfigSet(feeVault_, protocolFeeBps_, creatorFeeBps_, keeperFeeBps_);
        emit LPLockSet(lpLock_);
        emit TradingRouterSet(tradingRouter_);
        emit TradingRulesSet(minBuyUsdc, minSellUsdc);
        emit TradingDelaySet(launchBlock, tradingDelayBlocks);
    }

    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert ZeroAddress();
        address previousOwner = owner;
        owner = newOwner;
        emit OwnershipTransferred(previousOwner, newOwner);
    }

    function setAdapter(address adapter_) external onlyOwner onlyBeforeFirstFill {
        if (adapter_ == address(0)) revert ZeroAddress();
        adapter = ILeverageTokenAdapter(adapter_);
        emit AdapterSet(adapter_);
    }

    function setPricingModel(address pricingModel_) external onlyOwner onlyBeforeFirstFill {
        if (pricingModel_ == address(0)) revert ZeroAddress();
        pricingModel = IRektPricingModel(pricingModel_);
        emit PricingModelSet(pricingModel_);
    }

    function setFeeConfig(
        address feeVault_,
        uint16 protocolFeeBps_,
        uint16 creatorFeeBps_,
        uint16 keeperFeeBps_
    ) external onlyOwner onlyBeforeFirstFill {
        if (feeVault_ == address(0)) revert ZeroAddress();
        if (uint256(protocolFeeBps_) + uint256(creatorFeeBps_) + uint256(keeperFeeBps_) > MAX_TOTAL_FEE_BPS) {
            revert FeeTooHigh();
        }
        if (!IRektFeeVault(feeVault_).isDepositor(address(this))) revert FeeVaultNotConfigured();
        feeVault = feeVault_;
        protocolFeeBps = protocolFeeBps_;
        creatorFeeBps = creatorFeeBps_;
        keeperFeeBps = keeperFeeBps_;
        emit FeeConfigSet(feeVault_, protocolFeeBps_, creatorFeeBps_, keeperFeeBps_);
    }

    function setCreator(address creator_) external {
        if (msg.sender != creator) revert NotCreator();
        if (creator_ == address(0)) revert ZeroAddress();
        creator = creator_;
        emit CreatorSet(creator_);
    }

    function setTradingRouter(address tradingRouter_) external onlyOwner onlyBeforeFirstFill {
        if (tradingRouter_ == address(0)) revert ZeroAddress();
        tradingRouter = tradingRouter_;
        emit TradingRouterSet(tradingRouter_);
    }

    function setTradingEnabled(bool enabled) external onlyOwner {
        if (enabled && (graduated || graduationStarted)) revert AlreadyGraduated();
        tradingEnabled = enabled;
        emit TradingEnabledSet(enabled);
    }

    function setTradingRules(uint256 minBuyUsdc_, uint256 minSellUsdc_) external onlyOwner onlyBeforeFirstFill {
        minBuyUsdc = minBuyUsdc_;
        minSellUsdc = minSellUsdc_;
        emit TradingRulesSet(minBuyUsdc_, minSellUsdc_);
    }

    function setGraduationRouter(address graduationRouter_) external onlyOwner onlyBeforeFirstFill {
        if (graduationRouter_ == address(0)) revert ZeroAddress();
        graduationRouter = graduationRouter_;
        emit GraduationRouterSet(graduationRouter_);
    }

    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    function buy(
        uint256 usdcAmount,
        uint256 minLeverageTokenOut,
        uint256 minMemeTokenOut
    ) external nonReentrant whenNotPaused onlyTradingRouter {
        _buy(msg.sender, usdcAmount, minLeverageTokenOut, minMemeTokenOut);
    }

    function buyFor(
        address recipient,
        uint256 usdcAmount,
        uint256 minLeverageTokenOut,
        uint256 minMemeTokenOut
    ) external nonReentrant whenNotPaused onlyTradingRouter {
        if (recipient == address(0)) revert ZeroAddress();
        _buy(recipient, usdcAmount, minLeverageTokenOut, minMemeTokenOut);
    }

    function _buy(
        address recipient,
        uint256 usdcAmount,
        uint256 minLeverageTokenOut,
        uint256 minMemeTokenOut
    ) internal {
        if (!tradingEnabled) revert TradingDisabled();
        if (graduated) revert AlreadyGraduated();
        if (address(pricingModel) == address(0)) revert PricingModelNotSet();
        if (usdcAmount == 0) revert ZeroAmount();
        if (usdcAmount < minBuyUsdc) revert AmountTooSmall();
        _enforceTradingOpen(recipient);

        (
            uint256 grossUsdcUsed,
            uint256 baseToConvert,
            uint256 refundUsdc,
            uint256 protocolFee,
            uint256 creatorFee,
            uint256 keeperFee,
            uint256 maxLeverageTokenForCurve
        ) = _computeBuySpend(usdcAmount);
        if (baseToConvert < MIN_LEVERAGE_MINT_USDC) revert AmountTooSmall();

        usdc.safeTransferFrom(msg.sender, address(this), usdcAmount);

        usdc.forceApprove(address(adapter), baseToConvert);
        uint256 leverageTokenOut = adapter.mint(address(leverageToken), baseToConvert, minLeverageTokenOut, address(this));
        if (leverageTokenOut < minLeverageTokenOut) revert Slippage();
        usdc.forceApprove(address(adapter), 0);

        uint256 leverageTokenForCurve = leverageTokenOut;
        if (maxLeverageTokenForCurve != 0 && leverageTokenOut > maxLeverageTokenForCurve) {
            leverageTokenForCurve = maxLeverageTokenForCurve;
        }

        if (leverageTokenForCurve < leverageTokenOut) {
            uint256 effectiveBaseSpent = (leverageTokenForCurve * baseToConvert) / leverageTokenOut;
            protocolFee = (protocolFee * effectiveBaseSpent) / baseToConvert;
            creatorFee = (creatorFee * effectiveBaseSpent) / baseToConvert;
            keeperFee = (keeperFee * effectiveBaseSpent) / baseToConvert;
            refundUsdc = usdcAmount - baseToConvert - protocolFee - creatorFee - keeperFee;
            grossUsdcUsed = baseToConvert + protocolFee + creatorFee + keeperFee;
        }

        uint256 memeTokenOut = pricingModel.onBuy(address(this), grossUsdcUsed, baseToConvert, leverageTokenForCurve);
        if (memeTokenOut < minMemeTokenOut || memeTokenOut == 0) revert Slippage();

        _transferFees(protocolFee, creatorFee, keeperFee, true);
        leverageTokenReserve += leverageTokenForCurve;
        if (leverageTokenOut > leverageTokenForCurve) {
            leverageToken.safeTransfer(recipient, leverageTokenOut - leverageTokenForCurve);
        }
        if (refundUsdc > 0) {
            usdc.safeTransfer(recipient, refundUsdc);
        }
        memeToken.mint(recipient, memeTokenOut);
        _startGraduationIfReady();

        emit Bought(recipient, grossUsdcUsed, leverageTokenForCurve, memeTokenOut);
    }

    function sell(
        uint256 memeTokenIn,
        uint256 minUsdcOut
    ) external nonReentrant whenNotPaused onlyTradingRouter {
        _sell(msg.sender, memeTokenIn, minUsdcOut);
    }

    function sellTo(address recipient, uint256 memeTokenIn, uint256 minUsdcOut)
        external
        nonReentrant
        whenNotPaused
        onlyTradingRouter
    {
        if (recipient == address(0)) revert ZeroAddress();
        _sell(recipient, memeTokenIn, minUsdcOut);
    }

    function _sell(address recipient, uint256 memeTokenIn, uint256 minUsdcOut) internal {
        if (!tradingEnabled) revert TradingDisabled();
        if (graduated) revert AlreadyGraduated();
        if (address(pricingModel) == address(0)) revert PricingModelNotSet();
        if (memeTokenIn == 0) revert ZeroAmount();

        uint256 leverageTokenIn = pricingModel.onSell(address(this), memeTokenIn);
        if (leverageTokenIn == 0) revert Slippage();
        if (leverageTokenIn > leverageTokenReserve) revert Slippage();
        _enforceMinRedeemSize(leverageTokenIn);

        memeToken.burnFromPair(msg.sender, memeTokenIn);
        leverageTokenReserve -= leverageTokenIn;

        leverageToken.forceApprove(address(adapter), leverageTokenIn);
        uint256 grossUsdcOut = adapter.redeem(address(leverageToken), leverageTokenIn, minUsdcOut, address(this));
        leverageToken.forceApprove(address(adapter), 0);
        (uint256 protocolFee, uint256 creatorFee, uint256 keeperFee, uint256 usdcOut) = _splitFees(grossUsdcOut);
        if (usdcOut < minUsdcOut) revert Slippage();
        if (usdcOut < minSellUsdc) revert AmountTooSmall();

        _transferFees(protocolFee, creatorFee, keeperFee, false);
        usdc.safeTransfer(recipient, usdcOut);

        emit Sold(recipient, memeTokenIn, leverageTokenIn, usdcOut);
    }

    function finalizeGraduation(
        uint256 minMemeTokenAmount,
        uint256 minLeverageTokenAmount,
        uint256 deadline
    ) external nonReentrant returns (uint256 liquidity) {
        if (graduated) revert AlreadyGraduated();
        if (graduationRouter == address(0)) revert GraduationConfigNotSet();
        if (deadline < block.timestamp) revert InvalidDeadline();
        if (!graduationStarted) revert GraduationNotReady();

        (uint256 memeTokenAmount, uint256 leverageTokenAmount) = _startGraduation();
        (LiquidityResult memory result, address lpToken) = _addGraduationLiquidity(
            GraduationSeed({
                memeTokenAmount: memeTokenAmount,
                leverageTokenAmount: leverageTokenAmount,
                minMemeTokenAmount: minMemeTokenAmount,
                minLeverageTokenAmount: minLeverageTokenAmount,
                deadline: deadline
            })
        );

        hyperswapPair = lpToken;
        liquidity = result.mintedLiquidity;
        try IRektCurveBuyLimit(address(pricingModel)).markGraduated(address(this)) {} catch {}

        emit TradingEnabledSet(false);
        emit GraduationFinalized(
            lpToken,
            result.usedMemeTokenAmount,
            result.usedLeverageTokenAmount,
            result.mintedLiquidity,
            address(lpLock)
        );
    }

    function triggerGraduation() external nonReentrant {
        if (graduated) revert AlreadyGraduated();
        if (graduationStarted) revert GraduationPending();
        if (!_canGraduate()) revert GraduationNotReady();
        _startGraduationIfReady();
    }

    function canGraduate() external view returns (bool) {
        if (graduated || graduationStarted) return false;
        return _canGraduate();
    }

    function isGraduating() external view returns (bool) {
        return graduationStarted && !graduated;
    }

    function _startGraduationIfReady() internal {
        if (graduationStarted || !_canGraduate()) return;
        (
            uint256 memeTokenAmount,
            uint256 leverageTokenAmount,
            uint256 lpReserveBurned,
            uint256 unsoldCurveBurned
        ) = _graduationLiquidityDetails();
        if (memeTokenAmount == 0 || leverageTokenAmount == 0) revert ZeroAmount();

        pendingGraduationMemeTokenAmount = memeTokenAmount;
        pendingGraduationLeverageTokenAmount = leverageTokenAmount;
        pendingGraduationLpReserveBurned = lpReserveBurned;
        pendingGraduationUnsoldCurveBurned = unsoldCurveBurned;
        graduationStarted = true;
        tradingEnabled = false;
        uint256 reserveValue;
        try IRektGraduationPricingModel(address(pricingModel)).graduationReserveValue(address(this)) returns (
            uint256 value
        ) {
            reserveValue = value;
        } catch {}
        emit TradingEnabledSet(false);
        emit GraduationStarted(
            msg.sender,
            reserveValue,
            memeTokenAmount,
            leverageTokenAmount,
            lpReserveBurned,
            unsoldCurveBurned
        );
    }

    function _startGraduation() internal returns (uint256 memeTokenAmount, uint256 leverageTokenAmount) {
        memeTokenAmount = pendingGraduationMemeTokenAmount;
        leverageTokenAmount = pendingGraduationLeverageTokenAmount;
        if (memeTokenAmount == 0 || leverageTokenAmount == 0) {
            (memeTokenAmount, leverageTokenAmount,,) = _graduationLiquidityDetails();
        }
        if (memeTokenAmount == 0 || leverageTokenAmount == 0) revert ZeroAmount();
        if (leverageTokenAmount > leverageTokenReserve) revert Slippage();

        tradingEnabled = false;
        graduated = true;
        graduationStarted = false;
        pendingGraduationMemeTokenAmount = 0;
        pendingGraduationLeverageTokenAmount = 0;
        pendingGraduationLpReserveBurned = 0;
        pendingGraduationUnsoldCurveBurned = 0;
        leverageTokenReserve -= leverageTokenAmount;
        memeToken.mint(address(this), memeTokenAmount);
    }

    function _graduationLiquidityDetails()
        internal
        view
        returns (
            uint256 memeTokenAmount,
            uint256 leverageTokenAmount,
            uint256 lpReserveBurned,
            uint256 unsoldCurveBurned
        )
    {
        try IRektGraduationLiquidityModel(address(pricingModel)).graduationLiquidity(address(this)) returns (
            uint256 memeTokenAmount_,
            uint256 leverageTokenAmount_,
            uint256 lpReserveBurned_,
            uint256 unsoldCurveBurned_
        ) {
            return (memeTokenAmount_, leverageTokenAmount_, lpReserveBurned_, unsoldCurveBurned_);
        } catch {
            return (memeToken.maxSupply() - memeToken.totalSupply(), leverageTokenReserve, 0, 0);
        }
    }

    function _addGraduationLiquidity(GraduationSeed memory seed)
        internal
        returns (LiquidityResult memory result, address lpToken)
    {
        IHyperSwapV2Router router = IHyperSwapV2Router(graduationRouter);
        lpToken = _ensureHyperSwapPair(router);
        uint256 protectedLeverageToken = _protectedLeverageTokenBalance(seed.leverageTokenAmount);

        IHyperSwapV2Pair(lpToken).skim(address(this));
        (uint112 reserve0, uint112 reserve1,) = IHyperSwapV2Pair(lpToken).getReserves();

        if (reserve0 == 0 && reserve1 == 0) {
            if (
                seed.memeTokenAmount < seed.minMemeTokenAmount ||
                seed.leverageTokenAmount < seed.minLeverageTokenAmount
            ) revert Slippage();
            IERC20(address(memeToken)).safeTransfer(lpToken, seed.memeTokenAmount);
            leverageToken.safeTransfer(lpToken, seed.leverageTokenAmount);
            result.mintedLiquidity = IHyperSwapV2Pair(lpToken).mint(address(lpLock));
            result.usedMemeTokenAmount = seed.memeTokenAmount;
            result.usedLeverageTokenAmount = seed.leverageTokenAmount;
        } else {
            _rebalanceGraduationPair(lpToken, seed.memeTokenAmount, seed.leverageTokenAmount, protectedLeverageToken);
            result = _routerDepositAndDispose(router, protectedLeverageToken, seed);
        }

        if (lpToken == address(0) || result.mintedLiquidity == 0) revert Slippage();
        lpLock.recordLock(address(memeToken), lpToken, result.mintedLiquidity);
        _burnResidualMemeToken();
        _sweepResidualLeverageToken(protectedLeverageToken);
    }

    function _ensureHyperSwapPair(IHyperSwapV2Router router) internal returns (address lpToken) {
        IHyperSwapV2Factory factory = IHyperSwapV2Factory(router.factory());
        lpToken = factory.getPair(address(memeToken), address(leverageToken));
        if (lpToken == address(0)) {
            lpToken = factory.createPair(address(memeToken), address(leverageToken));
        }
    }

    function _protectedLeverageTokenBalance(uint256 graduationLeverageTokenAmount) internal view returns (uint256) {
        uint256 balance = leverageToken.balanceOf(address(this));
        return balance > graduationLeverageTokenAmount ? balance - graduationLeverageTokenAmount : 0;
    }

    function _rebalanceGraduationPair(
        address lpToken,
        uint256 memeTokenAmount,
        uint256 leverageTokenAmount,
        uint256 protectedLeverageToken
    ) internal {
        (uint112 reserve0, uint112 reserve1,) = IHyperSwapV2Pair(lpToken).getReserves();
        bool memeIsToken0 = IHyperSwapV2Pair(lpToken).token0() == address(memeToken);
        (uint256 reserveMeme, uint256 reserveLeverage) =
            memeIsToken0 ? (uint256(reserve0), uint256(reserve1)) : (uint256(reserve1), uint256(reserve0));

        if (reserveMeme * leverageTokenAmount > reserveLeverage * memeTokenAmount) {
            _pairRebalance(
                lpToken,
                address(leverageToken),
                !memeIsToken0,
                reserveLeverage,
                reserveMeme,
                leverageTokenAmount,
                memeTokenAmount,
                _swapBudget(_leverageTokenSwapInventory(protectedLeverageToken))
            );
        } else if (reserveMeme * leverageTokenAmount < reserveLeverage * memeTokenAmount) {
            _pairRebalance(
                lpToken,
                address(memeToken),
                memeIsToken0,
                reserveMeme,
                reserveLeverage,
                memeTokenAmount,
                leverageTokenAmount,
                _swapBudget(IERC20(address(memeToken)).balanceOf(address(this)))
            );
        }
    }

    function _routerDepositAndDispose(
        IHyperSwapV2Router router,
        uint256 protectedLeverageToken,
        GraduationSeed memory seed
    ) internal returns (LiquidityResult memory result) {
        uint256 memeBalance = IERC20(address(memeToken)).balanceOf(address(this));
        uint256 leverageBalance = leverageToken.balanceOf(address(this));
        uint256 usableLeverage = leverageBalance > protectedLeverageToken ? leverageBalance - protectedLeverageToken : 0;

        if (memeBalance == 0 || usableLeverage == 0) revert Slippage();

        address routerAddress = address(router);
        IERC20(address(memeToken)).forceApprove(routerAddress, memeBalance);
        leverageToken.forceApprove(routerAddress, usableLeverage);
        uint256 minMemeTokenAmount = seed.minMemeTokenAmount == 0 ? 1 : seed.minMemeTokenAmount;
        uint256 minLeverageTokenAmount = seed.minLeverageTokenAmount == 0 ? 1 : seed.minLeverageTokenAmount;
        (result.usedMemeTokenAmount, result.usedLeverageTokenAmount, result.mintedLiquidity) = router.addLiquidity(
            address(memeToken),
            address(leverageToken),
            memeBalance,
            usableLeverage,
            minMemeTokenAmount,
            minLeverageTokenAmount,
            address(lpLock),
            seed.deadline
        );
        IERC20(address(memeToken)).forceApprove(routerAddress, 0);
        leverageToken.forceApprove(routerAddress, 0);
    }

    function _pairRebalance(
        address lpToken,
        address tokenIn,
        bool tokenInIs0,
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 targetN,
        uint256 targetD,
        uint256 maxSwap
    ) internal {
        uint256 amountIn = _noFeeSwapInput(reserveIn, reserveOut, targetN, targetD, maxSwap);
        if (amountIn == 0) return;

        uint256 amountInWithFee = amountIn * 997;
        uint256 expectedOut = (amountInWithFee * reserveOut) / (reserveIn * 1000 + amountInWithFee);
        if (expectedOut == 0) return;

        IERC20(tokenIn).safeTransfer(lpToken, amountIn);
        (uint256 amount0Out, uint256 amount1Out) =
            tokenInIs0 ? (uint256(0), expectedOut) : (expectedOut, uint256(0));
        IHyperSwapV2Pair(lpToken).swap(amount0Out, amount1Out, address(this), new bytes(0));
    }

    function _swapBudget(uint256 budget) internal pure returns (uint256) {
        return (budget * 99) / 100;
    }

    function _leverageTokenSwapInventory(uint256 protectedLeverageToken) internal view returns (uint256) {
        uint256 balance = leverageToken.balanceOf(address(this));
        return balance > protectedLeverageToken ? balance - protectedLeverageToken : 0;
    }

    function _noFeeSwapInput(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 targetN,
        uint256 targetD,
        uint256 maxSwap
    ) internal pure returns (uint256) {
        if (reserveIn == 0 || reserveOut == 0 || targetN == 0 || targetD == 0 || maxSwap == 0) return 0;
        uint256 product = Math.mulDiv(reserveIn * reserveOut, targetN, targetD);
        uint256 newIn = Math.sqrt(product);
        if (newIn <= reserveIn) return 0;
        uint256 amountIn = newIn - reserveIn;
        return amountIn > maxSwap ? maxSwap : amountIn;
    }

    function _burnResidualMemeToken() internal {
        uint256 leftover = IERC20(address(memeToken)).balanceOf(address(this));
        if (leftover > 0) {
            memeToken.burnFromPair(address(this), leftover);
        }
    }

    function _sweepResidualLeverageToken(uint256 protectedLeverageToken) internal {
        uint256 balance = leverageToken.balanceOf(address(this));
        if (balance > protectedLeverageToken) {
            leverageToken.safeTransfer(owner, balance - protectedLeverageToken);
        }
    }

    function _canGraduate() internal view returns (bool ready) {
        if (address(pricingModel) == address(0)) return false;

        try IRektGraduationPricingModel(address(pricingModel)).canGraduate(address(this)) returns (bool canGraduate_) {
            return canGraduate_;
        } catch {
            return false;
        }
    }

    function _computeBuySpend(uint256 usdcAmount)
        internal
        view
        returns (
            uint256 grossUsdcUsed,
            uint256 baseToConvert,
            uint256 refundUsdc,
            uint256 protocolFee,
            uint256 creatorFee,
            uint256 keeperFee,
            uint256 maxLeverageTokenForCurve
        )
    {
        (protocolFee, creatorFee, keeperFee, baseToConvert) = _splitFees(usdcAmount);
        grossUsdcUsed = usdcAmount;

        uint256 maxLeverageTokenIn = _maxBuyLeverageTokenIn();
        if (_canGraduate()) {
            return _floorGraduationBuySpend(usdcAmount, maxLeverageTokenIn);
        }
        if (maxLeverageTokenIn == 0) return (grossUsdcUsed, baseToConvert, 0, protocolFee, creatorFee, keeperFee, 0);

        try ILeverageTokenQuote(address(leverageToken)).baseToLtAmount(baseToConvert) returns (uint256 fullLtOut) {
            if (fullLtOut <= maxLeverageTokenIn) {
                return (grossUsdcUsed, baseToConvert, 0, protocolFee, creatorFee, keeperFee, 0);
            }
        } catch {
            return (grossUsdcUsed, baseToConvert, 0, protocolFee, creatorFee, keeperFee, 0);
        }

        maxLeverageTokenForCurve = maxLeverageTokenIn;
        uint256 targetBase = ILeverageTokenQuote(address(leverageToken)).ltToBaseAmount(maxLeverageTokenIn);
        if (ILeverageTokenQuote(address(leverageToken)).baseToLtAmount(targetBase) < maxLeverageTokenIn) {
            targetBase += 1;
        }
        if (targetBase < MIN_LEVERAGE_MINT_USDC) {
            targetBase = MIN_LEVERAGE_MINT_USDC;
        }
        if (targetBase > baseToConvert) revert AmountTooSmall();

        uint256 feeBps = uint256(protocolFeeBps) + uint256(creatorFeeBps) + uint256(keeperFeeBps);
        grossUsdcUsed = Math.ceilDiv(targetBase * BPS, BPS - feeBps);
        if (grossUsdcUsed > usdcAmount) grossUsdcUsed = usdcAmount;

        (protocolFee, creatorFee, keeperFee, baseToConvert) = _splitFees(grossUsdcUsed);
        if (baseToConvert < targetBase) revert AmountTooSmall();
        baseToConvert = targetBase;
        refundUsdc = usdcAmount - protocolFee - creatorFee - keeperFee - baseToConvert;
    }

    function _floorGraduationBuySpend(uint256 usdcAmount, uint256 maxLeverageTokenIn)
        internal
        view
        returns (
            uint256 grossUsdcUsed,
            uint256 baseToConvert,
            uint256 refundUsdc,
            uint256 protocolFee,
            uint256 creatorFee,
            uint256 keeperFee,
            uint256 maxLeverageTokenForCurve
        )
    {
        uint256 feeBps = uint256(protocolFeeBps) + uint256(creatorFeeBps) + uint256(keeperFeeBps);
        grossUsdcUsed = Math.ceilDiv(MIN_LEVERAGE_MINT_USDC * BPS, BPS - feeBps);
        if (grossUsdcUsed > usdcAmount) revert AmountTooSmall();

        (protocolFee, creatorFee, keeperFee, baseToConvert) = _splitFees(grossUsdcUsed);
        if (baseToConvert < MIN_LEVERAGE_MINT_USDC) revert AmountTooSmall();
        baseToConvert = MIN_LEVERAGE_MINT_USDC;
        refundUsdc = usdcAmount - protocolFee - creatorFee - keeperFee - baseToConvert;
        maxLeverageTokenForCurve = maxLeverageTokenIn;
    }

    function _maxBuyLeverageTokenIn() internal view returns (uint256) {
        try IRektCurveBuyLimit(address(pricingModel)).maxBuyLeverageTokenIn(address(this)) returns (uint256 maxIn) {
            return maxIn;
        } catch {
            return 0;
        }
    }

    function _splitFees(uint256 grossAmount)
        internal
        view
        returns (uint256 protocolFee, uint256 creatorFee, uint256 keeperFee, uint256 netAmount)
    {
        protocolFee = (grossAmount * protocolFeeBps) / BPS;
        creatorFee = (grossAmount * creatorFeeBps) / BPS;
        keeperFee = (grossAmount * keeperFeeBps) / BPS;
        netAmount = grossAmount - protocolFee - creatorFee - keeperFee;
    }

    function _enforceTradingOpen(address recipient) internal {
        if (block.number > launchBlock + tradingDelayBlocks) return;
        if (seedBuyUsed || recipient != creator) revert TradingNotOpen();
        seedBuyUsed = true;
    }

    function _enforceMinRedeemSize(uint256 leverageTokenAmount) internal view {
        try ILeverageTokenQuote(address(leverageToken)).ltToBaseAmount(leverageTokenAmount) returns (uint256 baseAmount) {
            if (baseAmount < MIN_LEVERAGE_REDEEM_USDC) revert AmountTooSmall();
        } catch (bytes memory reason) {
            if (reason.length != 0) {
                assembly {
                    revert(add(reason, 32), mload(reason))
                }
            }
        }
    }

    function _transferFees(uint256 protocolFee, uint256 creatorFee, uint256 keeperFee, bool isBuy) internal {
        uint256 totalFee = protocolFee + creatorFee + keeperFee;
        if (totalFee == 0) return;
        usdc.safeTransfer(feeVault, totalFee);
        IRektFeeVault(feeVault).accrue(address(memeToken), creator, creatorFee, protocolFee, keeperFee, isBuy);
    }

    modifier onlyTradingRouter() {
        if (msg.sender != tradingRouter) revert Unauthorized();
        _;
    }
}
