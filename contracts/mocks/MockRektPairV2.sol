// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {RektPair} from "../RektPair.sol";

contract MockRektPairV2 is RektPair {
    function version() external pure returns (uint256) {
        return 2;
    }
}
