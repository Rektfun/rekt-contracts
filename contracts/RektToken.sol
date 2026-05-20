// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

contract RektToken is ERC20, Ownable {
    uint256 public immutable maxSupply;
    bytes32 public immutable DOMAIN_SEPARATOR;
    bytes32 public constant PERMIT_TYPEHASH =
        keccak256("Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)");
    string public metadataURI;
    address public pair;
    mapping(address owner => uint256) public nonces;

    error PairAlreadySet();
    error NotPair();
    error MaxSupplyExceeded();
    error PermitExpired();
    error InvalidPermit();

    event PairSet(address indexed pair);

    constructor(
        string memory name_,
        string memory symbol_,
        string memory metadataURI_,
        uint256 maxSupply_,
        address owner_
    ) ERC20(name_, symbol_) Ownable(owner_) {
        maxSupply = maxSupply_;
        metadataURI = metadataURI_;
        DOMAIN_SEPARATOR = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256(bytes(name_)),
                keccak256(bytes("1")),
                block.chainid,
                address(this)
            )
        );
    }

    modifier onlyPair() {
        if (msg.sender != pair) revert NotPair();
        _;
    }

    function setPair(address pair_) external onlyOwner {
        if (pair != address(0)) revert PairAlreadySet();
        pair = pair_;
        emit PairSet(pair_);
    }

    function mint(address to, uint256 amount) external onlyPair {
        if (totalSupply() + amount > maxSupply) revert MaxSupplyExceeded();
        _mint(to, amount);
    }

    function burnFromPair(address from, uint256 amount) external onlyPair {
        _burn(from, amount);
    }

    function permit(
        address owner_,
        address spender,
        uint256 value,
        uint256 deadline,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external {
        if (block.timestamp > deadline) revert PermitExpired();
        bytes32 digest = keccak256(
            abi.encodePacked(
                "\x19\x01",
                DOMAIN_SEPARATOR,
                keccak256(abi.encode(PERMIT_TYPEHASH, owner_, spender, value, nonces[owner_]++, deadline))
            )
        );
        address recovered = ecrecover(digest, v, r, s);
        if (recovered == address(0) || recovered != owner_) revert InvalidPermit();
        _approve(owner_, spender, value);
    }
}
