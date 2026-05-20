// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable2StepUpgradeable} from "@openzeppelin/contracts-upgradeable/access/Ownable2StepUpgradeable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

contract RektFeeVault is Ownable2StepUpgradeable, UUPSUpgradeable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    IERC20 public usdc;
    address public feeTo;
    address public registrar;
    uint256 public protocolBalance;
    uint256 public totalAccruedCreator;
    uint256 public lifetimeProtocolEarned;
    mapping(address creator => uint256) public creatorBalance;
    mapping(address creator => uint256) public lifetimeCreatorEarned;
    mapping(address depositor => bool) public isDepositor;
    uint256 public keeperReserveBalance;
    uint256 public lifetimeKeeperReserveEarned;
    address public keeperReserveTo;

    event DepositorAdded(address indexed depositor);
    event FeeAccrued(
        address indexed token,
        address indexed creator,
        uint256 creatorAmount,
        uint256 protocolAmount,
        uint256 keeperAmount,
        bool isBuy
    );
    event FeeToUpdated(address indexed oldFeeTo, address indexed newFeeTo);
    event CreatorFeesClaimed(address indexed creator, uint256 amount);
    event ProtocolFeesClaimed(address indexed feeTo, uint256 amount);
    event KeeperReserveClaimed(address indexed keeperReserveTo, uint256 amount);
    event KeeperReserveToUpdated(address indexed oldKeeperReserveTo, address indexed newKeeperReserveTo);
    event DonationsSwept(address indexed feeTo, uint256 amount);
    event RegistrarSet(address indexed registrar);

    error NotAuthorized();
    error NothingToClaim();
    error UnderfundedAccrual();
    error ZeroAddress();

    constructor() {
        _disableInitializers();
    }

    function initialize(address owner_, address usdc_) external initializer {
        if (owner_ == address(0) || usdc_ == address(0)) revert ZeroAddress();
        __Ownable_init(owner_);
        usdc = IERC20(usdc_);
        feeTo = owner_;
        keeperReserveTo = owner_;
    }

    function setRegistrar(address registrar_) external onlyOwner {
        if (registrar_ == address(0)) revert ZeroAddress();
        registrar = registrar_;
        emit RegistrarSet(registrar_);
    }

    function setFeeTo(address feeTo_) external onlyOwner {
        if (feeTo_ == address(0)) revert ZeroAddress();
        address oldFeeTo = feeTo;
        feeTo = feeTo_;
        emit FeeToUpdated(oldFeeTo, feeTo_);
    }

    function setKeeperReserveTo(address keeperReserveTo_) external onlyOwner {
        if (keeperReserveTo_ == address(0)) revert ZeroAddress();
        address oldKeeperReserveTo = keeperReserveTo;
        keeperReserveTo = keeperReserveTo_;
        emit KeeperReserveToUpdated(oldKeeperReserveTo, keeperReserveTo_);
    }

    function registerDepositor(address depositor) external {
        if (msg.sender != registrar && msg.sender != owner()) revert NotAuthorized();
        if (depositor == address(0)) revert ZeroAddress();
        if (isDepositor[depositor]) return;
        isDepositor[depositor] = true;
        emit DepositorAdded(depositor);
    }

    function accrue(
        address token,
        address creator,
        uint256 creatorAmount,
        uint256 protocolAmount,
        bool isBuy
    ) external {
        _accrue(token, creator, creatorAmount, protocolAmount, 0, isBuy);
    }

    function accrue(
        address token,
        address creator,
        uint256 creatorAmount,
        uint256 protocolAmount,
        uint256 keeperAmount,
        bool isBuy
    ) external {
        _accrue(token, creator, creatorAmount, protocolAmount, keeperAmount, isBuy);
    }

    function _accrue(
        address token,
        address creator,
        uint256 creatorAmount,
        uint256 protocolAmount,
        uint256 keeperAmount,
        bool isBuy
    ) internal {
        if (!isDepositor[msg.sender]) revert NotAuthorized();
        if (creatorAmount > 0 && creator == address(0)) revert ZeroAddress();

        if (creatorAmount > 0) {
            creatorBalance[creator] += creatorAmount;
            lifetimeCreatorEarned[creator] += creatorAmount;
            totalAccruedCreator += creatorAmount;
        }
        if (protocolAmount > 0) {
            protocolBalance += protocolAmount;
            lifetimeProtocolEarned += protocolAmount;
        }
        if (keeperAmount > 0) {
            keeperReserveBalance += keeperAmount;
            lifetimeKeeperReserveEarned += keeperAmount;
        }
        if (usdc.balanceOf(address(this)) < totalAccruedCreator + protocolBalance + keeperReserveBalance) {
            revert UnderfundedAccrual();
        }

        emit FeeAccrued(token, creator, creatorAmount, protocolAmount, keeperAmount, isBuy);
    }

    function claimCreator() external nonReentrant returns (uint256 amount) {
        amount = creatorBalance[msg.sender];
        if (amount == 0) revert NothingToClaim();
        creatorBalance[msg.sender] = 0;
        totalAccruedCreator -= amount;
        usdc.safeTransfer(msg.sender, amount);
        emit CreatorFeesClaimed(msg.sender, amount);
    }

    function claimProtocol() external nonReentrant returns (uint256 amount) {
        amount = protocolBalance;
        if (amount == 0) revert NothingToClaim();
        protocolBalance = 0;
        usdc.safeTransfer(feeTo, amount);
        emit ProtocolFeesClaimed(feeTo, amount);
    }

    function claimKeeperReserve() external onlyOwner nonReentrant returns (uint256 amount) {
        amount = keeperReserveBalance;
        if (amount == 0) revert NothingToClaim();
        keeperReserveBalance = 0;
        address recipient = keeperReserveTo == address(0) ? feeTo : keeperReserveTo;
        usdc.safeTransfer(recipient, amount);
        emit KeeperReserveClaimed(recipient, amount);
    }

    function sweepDonations() external nonReentrant returns (uint256 amount) {
        uint256 backed = totalAccruedCreator + protocolBalance + keeperReserveBalance;
        uint256 balance = usdc.balanceOf(address(this));
        if (balance <= backed) revert NothingToClaim();
        amount = balance - backed;
        usdc.safeTransfer(feeTo, amount);
        emit DonationsSwept(feeTo, amount);
    }

    function _authorizeUpgrade(address) internal override onlyOwner {}
}
