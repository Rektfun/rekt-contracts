require("@nomicfoundation/hardhat-toolbox");
require("dotenv").config();

const PRIVATE_KEY = process.env.PRIVATE_KEY || process.env.private || "";
const HYPEREVM_WRITE_RPC =
  process.env.HYPEREVM_WRITE_RPC ||
  process.env.HYPEREVM_RPC ||
  "https://rpc.hyperliquid.xyz/evm";
const GAS_PRICE = process.env.GAS_PRICE_GWEI
  ? Math.floor(Number(process.env.GAS_PRICE_GWEI) * 1e9)
  : undefined;

module.exports = {
  solidity: {
    version: "0.8.24",
    settings: {
      optimizer: {
        enabled: true,
        runs: 200
      },
      viaIR: true
    }
  },
  networks: {
    hyperevm: {
      url: HYPEREVM_WRITE_RPC,
      chainId: 999,
      accounts: PRIVATE_KEY ? [PRIVATE_KEY] : [],
      ...(GAS_PRICE ? { gasPrice: GAS_PRICE } : {})
    }
  }
};
