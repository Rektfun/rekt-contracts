// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {BeaconProxy} from "@openzeppelin/contracts/proxy/beacon/BeaconProxy.sol";
import {UpgradeableBeacon} from "@openzeppelin/contracts/proxy/beacon/UpgradeableBeacon.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {RektToken} from "./RektToken.sol";
import {RektPair} from "./RektPair.sol";
import {ILeverageTokenQuote} from "./interfaces/ILeverageTokenQuote.sol";
import {IRektCurveConfigurator} from "./interfaces/IRektCurveConfigurator.sol";
import {IRektFeeVault} from "./interfaces/IRektFeeVault.sol";
import {IRektLPLock} from "./interfaces/IRektLPLock.sol";
import {IBounceFactory} from "./interfaces/IBounceFactory.sol";
import {IBounceGlobalStorage} from "./interfaces/IBounceGlobalStorage.sol";

contract RektFactory is Ownable2Step, Pausable {
    struct Market {
        address token;
        address pair;
        address creator;
        address leverageToken;
        string metadataURI;
        uint256 createdAt;
        uint16 ruleVersion;
    }

    struct CreateArgs {
        address creator;
        string name;
        string symbol;
        string metadataURI;
        address leverageToken;
    }

    uint256 public constant DEFAULT_MAX_SUPPLY = 1_000_000_000 ether;
    uint256 public constant MAX_TOTAL_FEE_BPS = 200;
    uint256 public constant MAX_NAME_BYTES = 96;
    uint256 public constant MAX_SYMBOL_BYTES = 24;
    uint256 public constant MAX_METADATA_URI_BYTES = 12_000;
    uint16 public constant RULE_VERSION = 1;

    address public pairBeacon;
    address public usdc;
    address public adapter;
    address public pricingModel;
    address public feeVault;
    address public lpLock;
    address public graduationRouter;
    IBounceGlobalStorage public bounceGlobalStorage;
    uint16 public protocolFeeBps = 50;
    uint16 public creatorFeeBps = 25;
    uint16 public keeperFeeBps = 1;
    uint256 public virtualLiquidityUsdc = 3_000e6;
    uint256 public curveSupply = DEFAULT_MAX_SUPPLY;
    uint256 public graduationSupply = 250_000_000 ether;
    uint256 public graduationUsdcValue = 9_000e6;

    address[] public pairs;
    mapping(address => bool) private manualAllowedLeverageToken;
    mapping(address => Market) public marketByToken;
    mapping(address => bool) public isPair;
    mapping(address => bool) public isCreatorRouter;

    event LeverageTokenAllowed(address indexed leverageToken, bool allowed);
    event BounceGlobalStorageUpdated(address indexed oldGlobalStorage, address indexed newGlobalStorage);
    event CoreConfigSet(
        address indexed usdc,
        address indexed adapter,
        address indexed pricingModel,
        address feeVault,
        address lpLock
    );
    event FeeConfigSet(uint16 protocolFeeBps, uint16 creatorFeeBps, uint16 keeperFeeBps);
    event PairImplementationUpdated(address indexed oldImplementation, address indexed newImplementation);
    event CreatorRouterAllowed(address indexed router, bool allowed);
    event GraduationRouterSet(address indexed router);
    event CurveConfigSet(
        uint256 virtualLiquidityUsdc,
        uint256 curveSupply,
        uint256 graduationSupply,
        uint256 graduationUsdcValue
    );
    event MarketCreated(
        address indexed token,
        address indexed pair,
        address indexed creator,
        address leverageToken,
        string metadataURI,
        uint16 ruleVersion
    );

    error ZeroAddress();
    error LeverageTokenNotAllowed();
    error FeeTooHigh();
    error InvalidInput();
    error NotCreatorRouter();
    error PairImplementationFrozen();

    constructor(
        address usdc_,
        address adapter_,
        address pricingModel_,
        address feeVault_,
        address lpLock_,
        address pairImplementation_,
        address owner_,
        address bounceGlobalStorage_
    ) Ownable(owner_) {
        if (pairImplementation_ == address(0)) revert ZeroAddress();
        pairBeacon = address(new UpgradeableBeacon(pairImplementation_, address(this)));
        _setCoreConfig(usdc_, adapter_, pricingModel_, feeVault_, lpLock_);
        bounceGlobalStorage = IBounceGlobalStorage(bounceGlobalStorage_);
    }

    function createMarket(
        string calldata name,
        string calldata symbol,
        string calldata metadataURI,
        address leverageToken
    ) external whenNotPaused returns (address token, address pair) {
        if (!isCreatorRouter[msg.sender]) revert NotCreatorRouter();
        return _createMarket(
            CreateArgs({
                creator: msg.sender,
                name: name,
                symbol: symbol,
                metadataURI: metadataURI,
                leverageToken: leverageToken
            })
        );
    }

    function createMarketFor(
        address creator,
        string calldata name,
        string calldata symbol,
        string calldata metadataURI,
        address leverageToken
    ) external whenNotPaused returns (address token, address pair) {
        if (!isCreatorRouter[msg.sender]) revert NotCreatorRouter();
        if (creator == address(0)) revert ZeroAddress();
        return _createMarket(
            CreateArgs({
                creator: creator,
                name: name,
                symbol: symbol,
                metadataURI: metadataURI,
                leverageToken: leverageToken
            })
        );
    }

    function _createMarket(CreateArgs memory args) internal returns (address token, address pair) {
        if (!allowedLeverageToken(args.leverageToken)) revert LeverageTokenNotAllowed();
        if (graduationRouter == address(0)) revert ZeroAddress();
        if (
            bytes(args.name).length == 0 ||
            bytes(args.name).length > MAX_NAME_BYTES ||
            bytes(args.symbol).length == 0 ||
            bytes(args.symbol).length > MAX_SYMBOL_BYTES ||
            bytes(args.metadataURI).length > MAX_METADATA_URI_BYTES
        ) revert InvalidInput();

        RektToken memeToken = new RektToken(args.name, args.symbol, args.metadataURI, DEFAULT_MAX_SUPPLY, address(this));
        bytes memory initData = abi.encodeCall(
            RektPair.initialize,
            (
                usdc,
                args.leverageToken,
                address(memeToken),
                adapter,
                pricingModel,
                args.creator,
                feeVault,
                protocolFeeBps,
                creatorFeeBps,
                keeperFeeBps,
                lpLock,
                msg.sender,
                address(this)
            )
        );
        pair = address(new BeaconProxy(pairBeacon, initData));

        token = address(memeToken);

        memeToken.setPair(pair);

        pairs.push(pair);
        isPair[pair] = true;
        IRektFeeVault(feeVault).registerDepositor(pair);
        IRektLPLock(lpLock).registerLocker(pair);
        uint256 virtualLtReserve = ILeverageTokenQuote(args.leverageToken).baseToLtAmount(virtualLiquidityUsdc);
        IRektCurveConfigurator(pricingModel).configurePairCustomWithValue(
            pair,
            virtualLtReserve,
            curveSupply,
            graduationSupply,
            graduationUsdcValue
        );
        RektPair(pair).setGraduationRouter(graduationRouter);
        RektPair(pair).setTradingEnabled(true);
        RektPair(pair).transferOwnership(owner());
        marketByToken[token] = Market({
            token: token,
            pair: pair,
            creator: args.creator,
            leverageToken: args.leverageToken,
            metadataURI: args.metadataURI,
            createdAt: block.timestamp,
            ruleVersion: RULE_VERSION
        });

        emit MarketCreated(token, pair, args.creator, args.leverageToken, args.metadataURI, RULE_VERSION);
    }

    function setLeverageTokenAllowed(address leverageToken, bool allowed) external onlyOwner {
        if (leverageToken == address(0)) revert ZeroAddress();
        manualAllowedLeverageToken[leverageToken] = allowed;
        emit LeverageTokenAllowed(leverageToken, allowed);
    }

    function setBounceGlobalStorage(address bounceGlobalStorage_) external onlyOwner {
        address oldGlobalStorage = address(bounceGlobalStorage);
        bounceGlobalStorage = IBounceGlobalStorage(bounceGlobalStorage_);
        emit BounceGlobalStorageUpdated(oldGlobalStorage, bounceGlobalStorage_);
    }

    function allowedLeverageToken(address leverageToken) public view returns (bool) {
        return manualAllowedLeverageToken[leverageToken] || _bounceLtExists(leverageToken);
    }

    function setCoreConfig(
        address usdc_,
        address adapter_,
        address pricingModel_,
        address feeVault_,
        address lpLock_
    ) external onlyOwner {
        _setCoreConfig(usdc_, adapter_, pricingModel_, feeVault_, lpLock_);
    }

    function setFeeConfig(uint16 protocolFeeBps_, uint16 creatorFeeBps_, uint16 keeperFeeBps_) external onlyOwner {
        if (uint256(protocolFeeBps_) + uint256(creatorFeeBps_) + uint256(keeperFeeBps_) > MAX_TOTAL_FEE_BPS) {
            revert FeeTooHigh();
        }
        protocolFeeBps = protocolFeeBps_;
        creatorFeeBps = creatorFeeBps_;
        keeperFeeBps = keeperFeeBps_;
        emit FeeConfigSet(protocolFeeBps_, creatorFeeBps_, keeperFeeBps_);
    }

    function setPairImplementation(address pairImplementation_) external onlyOwner {
        if (pairImplementation_ == address(0)) revert ZeroAddress();
        if (pairs.length != 0) revert PairImplementationFrozen();
        address oldImplementation = pairImplementation();
        UpgradeableBeacon(pairBeacon).upgradeTo(pairImplementation_);
        emit PairImplementationUpdated(oldImplementation, pairImplementation_);
    }

    function pairImplementation() public view returns (address) {
        return UpgradeableBeacon(pairBeacon).implementation();
    }

    function setCreatorRouterAllowed(address router, bool allowed) external onlyOwner {
        if (router == address(0)) revert ZeroAddress();
        isCreatorRouter[router] = allowed;
        emit CreatorRouterAllowed(router, allowed);
    }

    function setGraduationRouter(address graduationRouter_) external onlyOwner {
        if (graduationRouter_ == address(0)) revert ZeroAddress();
        graduationRouter = graduationRouter_;
        emit GraduationRouterSet(graduationRouter_);
    }

    function setCurveConfig(
        uint256 virtualLiquidityUsdc_,
        uint256 curveSupply_,
        uint256 graduationSupply_,
        uint256 graduationUsdcValue_
    ) external onlyOwner {
        if (
            virtualLiquidityUsdc_ == 0 ||
            curveSupply_ == 0 ||
            graduationSupply_ == 0 ||
            graduationSupply_ >= curveSupply_ ||
            graduationUsdcValue_ == 0
        ) revert ZeroAddress();
        virtualLiquidityUsdc = virtualLiquidityUsdc_;
        curveSupply = curveSupply_;
        graduationSupply = graduationSupply_;
        graduationUsdcValue = graduationUsdcValue_;
        emit CurveConfigSet(virtualLiquidityUsdc_, curveSupply_, graduationSupply_, graduationUsdcValue_);
    }

    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    function pairCount() external view returns (uint256) {
        return pairs.length;
    }

    function _setCoreConfig(
        address usdc_,
        address adapter_,
        address pricingModel_,
        address feeVault_,
        address lpLock_
    ) internal {
        if (
            usdc_ == address(0) ||
            adapter_ == address(0) ||
            pricingModel_ == address(0) ||
            feeVault_ == address(0) ||
            lpLock_ == address(0)
        ) {
            revert ZeroAddress();
        }
        usdc = usdc_;
        adapter = adapter_;
        pricingModel = pricingModel_;
        feeVault = feeVault_;
        lpLock = lpLock_;
        emit CoreConfigSet(usdc_, adapter_, pricingModel_, feeVault_, lpLock_);
    }

    function _bounceLtExists(address leverageToken) internal view returns (bool) {
        if (leverageToken == address(0) || address(bounceGlobalStorage) == address(0)) return false;
        address bounceFactory = bounceGlobalStorage.factory();
        if (bounceFactory == address(0)) return false;
        return IBounceFactory(bounceFactory).ltExists(leverageToken);
    }
}
