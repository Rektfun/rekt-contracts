# ALT comparison review

Date: 2026-05-18

Scope: compare current Rekt contracts against public alt.fun docs, current alt.fun frontend bundle, and sampled HyperEVM on-chain behavior.

## Confirmed ALT behavior

- Pre-graduation trades use USDC in the UI.
- Buy path mints BounceTech LT, then swaps LT into the launched token.
- Sell path swaps token into LT, then redeems LT into USDC.
- Minimum buy is 20 USDC.
- Minimum sell is 12 USDC.
- Default UI slippage is 10%.
- Pre-graduation swap fee is 0.75% on USDC notional.
- Fee split is effectively 0.5% protocol and 0.25% creator.
- ALT zap has both `buyFeeBps = 75` and `sellFeeBps = 75`.
- ALT zap has `creatorFeeBps = 3333`, meaning creator gets roughly one third of the 75 bps fee.
- Rekt maps this to 0.50% protocol + 0.25% creator and adds 0.01% keeper reserve, so configured total trade fee is 0.76%.
- Total supply is 1,000,000,000.
- 75% enters the bonding curve.
- 25% is reserved for post-graduation LP.
- Graduation threshold is 9,000 USD worth of LTs, not a fixed LT token amount.
- Graduation can happen from LT appreciation even without new buys.
- Graduation can move backward if the LT loses value.
- After graduation, token trades in a HyperSwap V2 token/LT pool.
- ALT uses an `lpLock` contract. Current implementation stores `lpToken`, `amount`, and `lockedAt`; it does not expose an unlock timestamp. The `lpLock` is UUPS upgradeable.
- ALT frontend says graduation usually completes under 2 minutes and disables buys/sells while graduating.
- Creators make a minimum 20 USDC seed buy when launching.
- Metadata is documented as immutable after token creation.
- Creator can change the fee recipient wallet after launch.
- Creator fees continue after graduation according to docs.

## Remaining Rekt gaps

### P1

1. Direct HyperSwap swaps cannot collect Rekt creator fees
   - LP burn does not prevent creator fees by itself.
   - Zap-routed post-graduation buys/sells collect creator/protocol/keeper fees.
   - Standard direct HyperSwap swaps bypass Rekt fee accounting unless we later add a mandatory router or transfer-tax design.

### P2

2. No Bounce mint pause awareness
   - ALT frontend disables buys when Bounce minting is paused.
   - Current adapter just reverts if Bounce reverts.

3. No large-sell UX guard
   - ALT warns large sells can be non-atomic/revert.
   - Current contracts can revert, but UI/indexer still needs sell buffer warnings.

4. No vanity token address generation
   - ALT token addresses end with `00000`.
   - Rekt currently deploys normal addresses.

5. Owner trust surface is broad
   - Owner can change adapter, pricing model, fees, and router.
   - This should be multisig/timelock before main launch.

## Fixed locally

- Sell path now redeems USDC to the pair, charges the configured protocol/creator fees, then sends net USDC to the seller.
- Current creator can update the creator fee recipient with `setCreator`.
- `setTradingEnabled(true)` now reverts after graduation, and buy/sell also reject graduated markets.
- `RektFactory` stores `RULE_VERSION = 1` per market for future rule iteration.
- Rekt pricing now checks held LT value through the adapter. The default graduation threshold now matches ALT's 9,000 USD value trigger; lower values are only for controlled tests or explicit config.
- Closing buys are capped against the nearer ALT-style graduation trigger and unused USDC is refunded.
- Graduation finalization is permissionless. The threshold-crossing buy enters `graduating` on-chain, then a keeper watcher calls `finalizeGraduation`; anyone can call the same function as a rescue path. This mirrors ALT's two-phase graduation model instead of making users pay phase-two gas inside a buy.
- Graduation LP sizing follows ALT's zero-gap formula and does not assume the full 25% reserve is always used.
- Creation follows ALT's 20 USDC minimum creator seed buy in the same Zap flow.
- Future token metadata is immutable after creation, matching ALT docs.
- Zap has permit variants for create, buy, and sell, with failed permits swallowed like ALT's permit-front-run DoS guard.
- Default Bounce target discovery now mirrors ALT's current public list, including `BRENTOIL` and `GOLD`.
- Image upload limit is 5MB to match ALT's create flow.

## Recommendation before real launch

Keep the ALT-style 20 USDC seed buy for v1. Remaining P1 can be stated clearly in product copy; P2 can be frontend/indexer backlog.
