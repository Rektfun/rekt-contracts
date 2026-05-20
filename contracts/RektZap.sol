// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Permit.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable2StepUpgradeable} from "@openzeppelin/contracts-upgradeable/access/Ownable2StepUpgradeable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IRektFactory} from "./interfaces/IRektFactory.sol";
import {IRektPair} from "./interfaces/IRektPair.sol";
import {IRektPostGraduationPair} from "./interfaces/IRektPostGraduationPair.sol";
import {IHyperSwapV2Pair} from "./interfaces/IHyperSwapV2Pair.sol";
import {ILeverageTokenAdapter} from "./interfaces/ILeverageTokenAdapter.sol";
import {IRektFeeVault} from "./interfaces/IRektFeeVault.sol";

contract RektZap is Ownable2StepUpgradeable, UUPSUpgradeable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint256 public constant MIN_USDC_AMOUNT = 10e6;
    uint256 public constant MIN_SEED_USDC = 20e6;
    uint256 public constant MAX_NAME_BYTES = 96;
    uint256 public constant MAX_SYMBOL_BYTES = 24;
    uint256 public constant MAX_METADATA_URI_BYTES = 12_000;

    IRektFactory public factory;
    IERC20 public usdc;

    struct CreateParams {
        string name;
        string symbol;
        string metadataURI;
        address leverageToken;
    }

    struct PermitData {
        uint256 value;
        uint256 deadline;
        uint8 v;
        bytes32 r;
        bytes32 s;
    }

    event TokenCreated(address indexed token, address indexed pair, address indexed creator, address leverageToken);
    event Buy(address indexed pair, address indexed buyer, uint256 usdcIn);
    event Sell(address indexed pair, address indexed seller, uint256 tokenIn);
    event FactoryUpdated(address indexed oldFactory, address indexed newFactory);

    error BelowMinAmount();
    error BelowMinSeed();
    error InvalidInput();
    error Slippage();
    error FactoryNotConfigured();
    error ZeroAddress();
    error TokenIsGraduating();
    error PairNotTrading();

    constructor() {
        _disableInitializers();
    }

    function initialize(address factory_, address usdc_, address owner_) external initializer {
        if (factory_ == address(0) || usdc_ == address(0) || owner_ == address(0)) revert ZeroAddress();
        __Ownable_init(owner_);
        factory = IRektFactory(factory_);
        usdc = IERC20(usdc_);
    }

    function createToken(CreateParams calldata params, uint256 seedUsdcAmount)
        external
        nonReentrant
        returns (address token, address pair)
    {
        return _createToken(params, seedUsdcAmount);
    }

    function createTokenWithPermit(
        CreateParams calldata params,
        uint256 seedUsdcAmount,
        PermitData calldata permit
    ) external nonReentrant returns (address token, address pair) {
        _tryPermit(address(usdc), msg.sender, permit);
        return _createToken(params, seedUsdcAmount);
    }

    function buy(
        address pair,
        uint256 usdcAmount,
        uint256 minLeverageTokenOut,
        uint256 minMemeTokenOut
    ) external nonReentrant {
        _buy(pair, msg.sender, usdcAmount, minLeverageTokenOut, minMemeTokenOut);
    }

    function buyWithPermit(
        address pair,
        uint256 usdcAmount,
        uint256 minLeverageTokenOut,
        uint256 minMemeTokenOut,
        PermitData calldata permit
    ) external nonReentrant {
        _tryPermit(address(usdc), msg.sender, permit);
        _buy(pair, msg.sender, usdcAmount, minLeverageTokenOut, minMemeTokenOut);
    }

    function sell(
        address pair,
        address token,
        uint256 tokenAmount,
        uint256 minUsdcOut
    ) external nonReentrant {
        _sell(pair, token, msg.sender, tokenAmount, minUsdcOut);
    }

    function sellWithPermit(
        address pair,
        address token,
        uint256 tokenAmount,
        uint256 minUsdcOut,
        PermitData calldata permit
    ) external nonReentrant {
        _tryPermit(token, msg.sender, permit);
        _sell(pair, token, msg.sender, tokenAmount, minUsdcOut);
    }

    function setFactory(address factory_) external onlyOwner {
        if (factory_ == address(0)) revert ZeroAddress();
        if (!IRektFactory(factory_).isCreatorRouter(address(this))) revert FactoryNotConfigured();
        address oldFactory = address(factory);
        factory = IRektFactory(factory_);
        emit FactoryUpdated(oldFactory, factory_);
    }

    function _createToken(CreateParams calldata params, uint256 seedUsdcAmount)
        internal
        returns (address token, address pair)
    {
        if (params.leverageToken == address(0)) revert InvalidInput();
        if (
            bytes(params.name).length == 0 ||
            bytes(params.name).length > MAX_NAME_BYTES ||
            bytes(params.symbol).length == 0 ||
            bytes(params.symbol).length > MAX_SYMBOL_BYTES ||
            bytes(params.metadataURI).length > MAX_METADATA_URI_BYTES
        ) revert InvalidInput();
        if (seedUsdcAmount < MIN_SEED_USDC) revert BelowMinSeed();

        (token, pair) = factory.createMarketFor(
            msg.sender,
            params.name,
            params.symbol,
            params.metadataURI,
            params.leverageToken
        );
        emit TokenCreated(token, pair, msg.sender, params.leverageToken);

        _buy(pair, msg.sender, seedUsdcAmount, 0, 0);
    }

    function _buy(
        address pair,
        address buyer,
        uint256 usdcAmount,
        uint256 minLeverageTokenOut,
        uint256 minMemeTokenOut
    ) internal {
        if (pair == address(0)) revert ZeroAddress();
        _requireFactoryPair(pair);
        if (usdcAmount < MIN_USDC_AMOUNT) revert BelowMinAmount();

        if (IRektPostGraduationPair(pair).graduated()) {
            _buyGraduated(pair, buyer, usdcAmount, minLeverageTokenOut, minMemeTokenOut);
            return;
        }
        if (_isGraduating(pair)) revert TokenIsGraduating();

        usdc.safeTransferFrom(buyer, address(this), usdcAmount);
        usdc.forceApprove(pair, usdcAmount);
        IRektPair(pair).buyFor(buyer, usdcAmount, minLeverageTokenOut, minMemeTokenOut);
        usdc.forceApprove(pair, 0);

        emit Buy(pair, buyer, usdcAmount);
    }

    function _sell(
        address pair,
        address token,
        address seller,
        uint256 tokenAmount,
        uint256 minUsdcOut
    ) internal {
        if (pair == address(0) || token == address(0)) revert ZeroAddress();
        _requireFactoryPair(pair);
        if (tokenAmount == 0) revert InvalidInput();

        if (IRektPostGraduationPair(pair).graduated()) {
            _sellGraduated(pair, token, seller, tokenAmount, minUsdcOut);
            return;
        }
        if (_isGraduating(pair)) revert TokenIsGraduating();

        IERC20(token).safeTransferFrom(seller, address(this), tokenAmount);
        IRektPair(pair).sellTo(seller, tokenAmount, minUsdcOut);

        emit Sell(pair, seller, tokenAmount);
    }

    function _buyGraduated(
        address pair,
        address buyer,
        uint256 usdcAmount,
        uint256 minLeverageTokenOut,
        uint256 minMemeTokenOut
    ) internal {
        IRektPostGraduationPair market = IRektPostGraduationPair(pair);
        address meme = market.memeToken();
        address lt = market.leverageToken();
        address v2Pair = market.hyperswapPair();
        if (meme == address(0) || lt == address(0) || v2Pair == address(0)) revert ZeroAddress();

        (uint256 protocolFee, uint256 creatorFee, uint256 keeperFee, uint256 netUsdc) = _splitFees(market, usdcAmount);
        if (netUsdc < MIN_USDC_AMOUNT) revert BelowMinAmount();

        usdc.safeTransferFrom(buyer, address(this), usdcAmount);
        ILeverageTokenAdapter adapter = market.adapter();
        usdc.forceApprove(address(adapter), netUsdc);
        uint256 leverageTokenOut = adapter.mint(lt, netUsdc, minLeverageTokenOut, address(this));
        usdc.forceApprove(address(adapter), 0);
        if (leverageTokenOut < minLeverageTokenOut) revert Slippage();

        uint256 memeTokenOut = _swapOnV2(v2Pair, lt, meme, leverageTokenOut);
        if (memeTokenOut < minMemeTokenOut || memeTokenOut == 0) revert Slippage();

        IERC20(meme).safeTransfer(buyer, memeTokenOut);
        _accrueFee(market, meme, protocolFee, creatorFee, keeperFee, true);

        emit Buy(pair, buyer, usdcAmount);
    }

    function _sellGraduated(
        address pair,
        address token,
        address seller,
        uint256 tokenAmount,
        uint256 minUsdcOut
    ) internal {
        IRektPostGraduationPair market = IRektPostGraduationPair(pair);
        address meme = market.memeToken();
        address lt = market.leverageToken();
        address v2Pair = market.hyperswapPair();
        if (token != meme) revert InvalidInput();
        if (lt == address(0) || v2Pair == address(0)) revert ZeroAddress();

        IERC20(meme).safeTransferFrom(seller, address(this), tokenAmount);
        uint256 leverageTokenOut = _swapOnV2(v2Pair, meme, lt, tokenAmount);

        ILeverageTokenAdapter adapter = market.adapter();
        if (adapter.valueInUsdc(lt, leverageTokenOut) < MIN_USDC_AMOUNT) revert BelowMinAmount();
        IERC20(lt).forceApprove(address(adapter), leverageTokenOut);
        uint256 grossUsdcOut = adapter.redeem(lt, leverageTokenOut, 0, address(this));
        IERC20(lt).forceApprove(address(adapter), 0);

        (uint256 protocolFee, uint256 creatorFee, uint256 keeperFee, uint256 usdcOut) = _splitFees(market, grossUsdcOut);
        if (usdcOut < minUsdcOut) revert Slippage();

        usdc.safeTransfer(seller, usdcOut);
        _accrueFee(market, meme, protocolFee, creatorFee, keeperFee, false);

        emit Sell(pair, seller, tokenAmount);
    }

    function _swapOnV2(
        address v2Pair,
        address tokenIn,
        address tokenOut,
        uint256 amountIn
    ) internal returns (uint256 amountOut) {
        if (v2Pair == address(0) || tokenIn == address(0) || tokenOut == address(0)) revert ZeroAddress();
        if (amountIn == 0) revert InvalidInput();

        IHyperSwapV2Pair pair = IHyperSwapV2Pair(v2Pair);
        (uint112 reserve0, uint112 reserve1,) = pair.getReserves();
        address token0 = pair.token0();
        address token1 = pair.token1();
        bool inIsToken0 = token0 == tokenIn;
        if (!inIsToken0 && token1 != tokenIn) revert InvalidInput();
        address actualTokenOut = inIsToken0 ? token1 : token0;
        if (actualTokenOut != tokenOut) revert InvalidInput();
        (uint256 reserveIn, uint256 reserveOut) =
            inIsToken0 ? (uint256(reserve0), uint256(reserve1)) : (uint256(reserve1), uint256(reserve0));
        if (reserveIn == 0 || reserveOut == 0) revert Slippage();

        uint256 amountInWithFee = amountIn * 997;
        amountOut = (amountInWithFee * reserveOut) / (reserveIn * 1000 + amountInWithFee);
        if (amountOut == 0) revert Slippage();

        IERC20(tokenIn).safeTransfer(v2Pair, amountIn);
        (uint256 amount0Out, uint256 amount1Out) =
            inIsToken0 ? (uint256(0), amountOut) : (amountOut, uint256(0));
        pair.swap(amount0Out, amount1Out, address(this), new bytes(0));
    }

    function _splitFees(IRektPostGraduationPair market, uint256 grossAmount)
        internal
        view
        returns (uint256 protocolFee, uint256 creatorFee, uint256 keeperFee, uint256 netAmount)
    {
        protocolFee = (grossAmount * market.protocolFeeBps()) / 10_000;
        creatorFee = (grossAmount * market.creatorFeeBps()) / 10_000;
        uint16 keeperFeeBps;
        try market.keeperFeeBps() returns (uint16 keeperFeeBps_) {
            keeperFeeBps = keeperFeeBps_;
        } catch {}
        keeperFee = (grossAmount * keeperFeeBps) / 10_000;
        netAmount = grossAmount - protocolFee - creatorFee - keeperFee;
    }

    function _accrueFee(
        IRektPostGraduationPair market,
        address meme,
        uint256 protocolFee,
        uint256 creatorFee,
        uint256 keeperFee,
        bool isBuy
    ) internal {
        uint256 totalFee = protocolFee + creatorFee + keeperFee;
        if (totalFee == 0) return;
        address feeVault = market.feeVault();
        usdc.safeTransfer(feeVault, totalFee);
        IRektFeeVault(feeVault).accrue(meme, market.creator(), creatorFee, protocolFee, keeperFee, isBuy);
    }

    function _isGraduating(address pair) internal view returns (bool) {
        try IRektPostGraduationPair(pair).isGraduating() returns (bool graduating) {
            return graduating;
        } catch {
            return false;
        }
    }

    function _requireFactoryPair(address pair) internal view {
        if (!factory.isPair(pair)) revert PairNotTrading();
    }

    function _tryPermit(address token, address owner_, PermitData calldata permit) internal {
        if (permit.deadline == 0) return;
        try IERC20Permit(token).permit(owner_, address(this), permit.value, permit.deadline, permit.v, permit.r, permit.s) {}
        catch {}
    }

    function _authorizeUpgrade(address) internal override onlyOwner {}
}
