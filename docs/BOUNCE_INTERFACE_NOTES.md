# Bounce Interface Notes

Date: 2026-05-16

## Scope

These notes record the current Bounce leveraged-token interface observed on HyperEVM by read-only calls.

Sample token:

- HYPE5L: `0x18b8539261cf9e760e7fec4a8a73c50f0ae7babe`

The token is a small proxy. It resolves implementation through a registry/beacon-style contract at:

- Registry/beacon: `0xa07d06383c1863c8a54d427ac890643d76cc03ff`
- Current HYPE5L implementation observed: `0xc92c434aa77b98807108e038871b3caba654e84e`

## Confirmed Read Functions

Observed working read functions on the sampled HYPE5L token:

- `name() returns (string)`
- `symbol() returns (string)`
- `decimals() returns (uint8)`
- `totalSupply() returns (uint256)`
- `totalAssets() returns (uint256)`
- `exchangeRate() returns (uint256)`
- `targetLeverage() returns (uint256)` where 5x is returned as `5e18`
- `isLong() returns (bool)`
- `targetAsset() returns (string)`
- `baseToLtAmount(uint256 baseAmount) returns (uint256 ltAmount)`
- `ltToBaseAmount(uint256 ltAmount) returns (uint256 baseAmount)`

Observed unavailable or reverting functions on the sampled HYPE5L token:

- `baseAsset() returns (address)`
- `asset() returns (address)`
- ERC4626 functions such as `previewDeposit()`, `previewRedeem()`, `convertToShares()`, and `convertToAssets()`

This means Rekt must not depend on `baseAsset()` for live valuation. Use `ltToBaseAmount()` for current USDC value and `baseToLtAmount()` for quotes.

## Confirmed Write Selectors

The sampled implementation contains these relevant selectors:

- `0x156e29f6`: `mint(address,uint256,uint256)`
- `0x2b83cccd`: `redeem(address,uint256,uint256)`

The current adapter assumes:

```solidity
function mint(address to, uint256 baseAmount, uint256 minLtAmount) external returns (uint256 ltAmount);
function redeem(address to, uint256 ltAmount, uint256 minBaseAmount) external returns (uint256 baseAmount);
```

## Safety Notes

- Keep `BounceDirectAdapter` allowlisted token by token.
- Prefer strict allowlisting that verifies `baseAsset()` equals the configured USDC when the token supports it.
- Some current Bounce tokens revert on `baseAsset()`. For those, use the unchecked allowlist path only after manually verifying the token through Bounce docs/UI, successful read-only quotes, and a small end-to-end mint/redeem test.
- Keep core deployment on `DisabledLeverageTokenAdapter` until the first small-value end-to-end transaction is manually checked.
- Re-check selectors before mainnet launch because Bounce tokens are proxy-based and implementation can change.

## Test Discipline

Any real-chain integration test that moves user funds should be a closed loop:

- Start from USDC.
- Approve only the exact test amount.
- Mint or buy the Bounce-backed asset.
- Redeem or sell back to USDC in the same test session.
- Confirm the wallet ends with no leftover Bounce LT or Rekt market token, except unavoidable HYPE gas spent.
