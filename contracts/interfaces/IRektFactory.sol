// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IRektFactory {
    function isCreatorRouter(address router) external view returns (bool);

    function isPair(address pair) external view returns (bool);

    function createMarketFor(
        address creator,
        string calldata name,
        string calldata symbol,
        string calldata metadataURI,
        address leverageToken
    ) external returns (address token, address pair);
}
