// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Ownable2StepUpgradeable} from "@openzeppelin/contracts-upgradeable/access/Ownable2StepUpgradeable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";

/// @notice Alt-style LP locker for graduated markets. No withdraw in v1.
contract RektLPLock is Ownable2StepUpgradeable, UUPSUpgradeable {
    struct LockInfo {
        address lpPair;
        uint256 amount;
        uint256 lockedAt;
    }

    mapping(address token => LockInfo) private _locks;
    mapping(address account => bool) private _isLocker;
    address public registrar;

    event LPLocked(address indexed token, address indexed lpPair, uint256 amount);
    event LockerAdded(address indexed locker);
    event RegistrarSet(address indexed registrar);

    error AlreadyLocked();
    error InsufficientLPBalance();
    error LockerAlreadyAdded();
    error NotAuthorized();
    error ZeroAddress();

    constructor() {
        _disableInitializers();
    }

    function initialize(address owner_) external initializer {
        if (owner_ == address(0)) revert ZeroAddress();
        __Ownable_init(owner_);
    }

    function setRegistrar(address registrar_) external onlyOwner {
        if (registrar_ == address(0)) revert ZeroAddress();
        registrar = registrar_;
        emit RegistrarSet(registrar_);
    }

    function addLocker(address locker) external onlyOwner {
        _addLocker(locker);
    }

    function registerLocker(address locker) external {
        if (msg.sender != registrar) revert NotAuthorized();
        _addLocker(locker);
    }

    function recordLock(address token, address lpPair, uint256 amount) external {
        if (!_isLocker[msg.sender]) revert NotAuthorized();
        if (_locks[token].amount != 0) revert AlreadyLocked();
        if (IERC20(lpPair).balanceOf(address(this)) < amount) revert InsufficientLPBalance();

        _locks[token] = LockInfo({lpPair: lpPair, amount: amount, lockedAt: block.timestamp});
        emit LPLocked(token, lpPair, amount);
    }

    function locks(address token) external view returns (address lpPair, uint256 amount, uint256 lockedAt) {
        LockInfo storage info = _locks[token];
        return (info.lpPair, info.amount, info.lockedAt);
    }

    function isLocker(address account) external view returns (bool) {
        return _isLocker[account];
    }

    function getLock(address token) external view returns (address lpPair, uint256 amount, uint256 lockedAt) {
        LockInfo storage info = _locks[token];
        return (info.lpPair, info.amount, info.lockedAt);
    }

    function _addLocker(address locker) internal {
        if (locker == address(0)) revert ZeroAddress();
        if (_isLocker[locker]) revert LockerAlreadyAdded();
        _isLocker[locker] = true;
        emit LockerAdded(locker);
    }

    function _authorizeUpgrade(address) internal override onlyOwner {}
}
