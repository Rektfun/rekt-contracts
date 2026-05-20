// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {ILeverageTokenAdapter} from "../interfaces/ILeverageTokenAdapter.sol";
import {IBounceFactory} from "../interfaces/IBounceFactory.sol";
import {IBounceGlobalStorage} from "../interfaces/IBounceGlobalStorage.sol";

interface IBounceLeveragedToken is IERC20 {
    function mint(address to, uint256 baseAmount, uint256 minLtAmount) external returns (uint256 ltAmount);
    function redeem(address to, uint256 ltAmount, uint256 minBaseAmount) external returns (uint256 baseAmount);
    function baseAsset() external view returns (address);
    function baseToLtAmount(uint256 baseAmount) external view returns (uint256 ltAmount);
    function ltToBaseAmount(uint256 ltAmount) external view returns (uint256 baseAmount);
    function totalAssets() external view returns (uint256);
    function exchangeRate() external view returns (uint256);
    function targetLeverage() external view returns (uint256);
    function isLong() external view returns (bool);
    function targetAsset() external view returns (string memory);
}

contract BounceDirectAdapter is Ownable, Pausable, ReentrancyGuard, ILeverageTokenAdapter {
    using SafeERC20 for IERC20;

    IERC20 public immutable usdc;
    IBounceGlobalStorage public bounceGlobalStorage;
    mapping(address => bool) private manualAllowedLeverageToken;

    event LeverageTokenAllowed(address indexed leverageToken, bool allowed);
    event LeverageTokenAllowedUnchecked(address indexed leverageToken, bool allowed);
    event BounceGlobalStorageUpdated(address indexed oldGlobalStorage, address indexed newGlobalStorage);

    error LeverageTokenNotAllowed();
    error BaseAssetMismatch();
    error Slippage();
    error ZeroAddress();

    constructor(address usdc_, address owner_, address bounceGlobalStorage_) Ownable(owner_) {
        if (usdc_ == address(0)) revert ZeroAddress();
        usdc = IERC20(usdc_);
        bounceGlobalStorage = IBounceGlobalStorage(bounceGlobalStorage_);
    }

    function setLeverageTokenAllowed(address leverageToken, bool allowed) external onlyOwner {
        if (leverageToken == address(0)) revert ZeroAddress();
        if (allowed && IBounceLeveragedToken(leverageToken).baseAsset() != address(usdc)) {
            revert BaseAssetMismatch();
        }
        manualAllowedLeverageToken[leverageToken] = allowed;
        emit LeverageTokenAllowed(leverageToken, allowed);
    }

    function setLeverageTokenAllowedUnchecked(address leverageToken, bool allowed) external onlyOwner {
        if (leverageToken == address(0)) revert ZeroAddress();
        manualAllowedLeverageToken[leverageToken] = allowed;
        emit LeverageTokenAllowedUnchecked(leverageToken, allowed);
    }

    function setBounceGlobalStorage(address bounceGlobalStorage_) external onlyOwner {
        address oldGlobalStorage = address(bounceGlobalStorage);
        bounceGlobalStorage = IBounceGlobalStorage(bounceGlobalStorage_);
        emit BounceGlobalStorageUpdated(oldGlobalStorage, bounceGlobalStorage_);
    }

    function allowedLeverageToken(address leverageToken) public view returns (bool) {
        return manualAllowedLeverageToken[leverageToken] || _bounceLtExists(leverageToken);
    }

    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    function mint(
        address leverageToken,
        uint256 usdcAmount,
        uint256 minLeverageTokenOut,
        address recipient
    ) external nonReentrant whenNotPaused returns (uint256 leverageTokenOut) {
        if (!allowedLeverageToken(leverageToken)) revert LeverageTokenNotAllowed();
        if (recipient == address(0)) revert ZeroAddress();

        usdc.safeTransferFrom(msg.sender, address(this), usdcAmount);
        usdc.forceApprove(leverageToken, usdcAmount);

        uint256 balanceBefore = IERC20(leverageToken).balanceOf(recipient);
        uint256 returnedAmount = IBounceLeveragedToken(leverageToken).mint(
            recipient,
            usdcAmount,
            minLeverageTokenOut
        );
        usdc.forceApprove(leverageToken, 0);
        uint256 balanceDelta = IERC20(leverageToken).balanceOf(recipient) - balanceBefore;
        leverageTokenOut = returnedAmount == 0 ? balanceDelta : returnedAmount;

        if (leverageTokenOut < minLeverageTokenOut || balanceDelta < minLeverageTokenOut) revert Slippage();
    }

    function redeem(
        address leverageToken,
        uint256 leverageTokenAmount,
        uint256 minUsdcOut,
        address recipient
    ) external nonReentrant whenNotPaused returns (uint256 usdcOut) {
        if (!allowedLeverageToken(leverageToken)) revert LeverageTokenNotAllowed();
        if (recipient == address(0)) revert ZeroAddress();

        IERC20(leverageToken).safeTransferFrom(msg.sender, address(this), leverageTokenAmount);

        uint256 balanceBefore = usdc.balanceOf(recipient);
        uint256 returnedAmount = IBounceLeveragedToken(leverageToken).redeem(
            recipient,
            leverageTokenAmount,
            minUsdcOut
        );
        uint256 balanceDelta = usdc.balanceOf(recipient) - balanceBefore;
        usdcOut = returnedAmount == 0 ? balanceDelta : returnedAmount;

        if (usdcOut < minUsdcOut || balanceDelta < minUsdcOut) revert Slippage();
    }

    function valueInUsdc(address leverageToken, uint256 leverageTokenAmount) external view returns (uint256 usdcAmount) {
        if (!allowedLeverageToken(leverageToken)) revert LeverageTokenNotAllowed();
        try IBounceLeveragedToken(leverageToken).ltToBaseAmount(leverageTokenAmount) returns (uint256 quotedUsdc) {
            return quotedUsdc;
        } catch {
            return (leverageTokenAmount * IBounceLeveragedToken(leverageToken).exchangeRate()) / 1e30;
        }
    }

    function _bounceLtExists(address leverageToken) internal view returns (bool) {
        if (leverageToken == address(0) || address(bounceGlobalStorage) == address(0)) return false;
        address bounceFactory = bounceGlobalStorage.factory();
        if (bounceFactory == address(0)) return false;
        return IBounceFactory(bounceFactory).ltExists(leverageToken);
    }
}
