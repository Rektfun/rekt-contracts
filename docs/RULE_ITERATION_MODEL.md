# Rule iteration model

Date: 2026-05-16

Goal: keep Rekt flexible like a launchpad business, without making users feel that admins can rewrite the rules after users deposit assets.

## Core principle

Rules should be versioned, not silently mutated.

- New experiments launch as new rule versions.
- Existing live markets keep their core economic rules.
- Emergency controls can pause risk, but should not let admins seize assets or change redemption math without notice.

## Rule categories

### Safe to customize for future markets

These can be changed in new market versions with low user-trust risk:

- Creator seed buy requirement: v1 follows ALT with a 20 USDC minimum seed buy.
- Minimum buy and sell sizes.
- Default UI slippage.
- Supported LT list.
- Fee schedule, within a public maximum.
- Creator/protocol fee split.
- Graduation threshold.
- Bonding curve formula.
- Supply split between curve and graduation LP.
- LP handling: burn, lock, or other policy.
- Metadata policy: immutable, editable before first buy, or editable off-chain listing only.
- Frontend ranking/listing rules.

Implementation pattern:

- Store a `ruleVersion` for each market.
- Deploy a new pricing model or factory version for materially different economics.
- Keep old markets readable and sellable under their original rule version.

### Safe to adjust for existing markets

These are operational settings and usually do not threaten user assets:

- Pause/unpause buys when Bounce minting is broken.
- Hide or delist a token from the frontend while still allowing sells.
- Creator fee recipient update by the creator.
- UI/indexer display logic.
- Keeper configuration for graduation execution.

Constraints:

- Sells should remain available when possible.
- Admin changes should be emitted as events.
- Frontend should show the active rule version and key settings.

### Needs caps or timelock

These affect user economics and should not be instantly mutable:

- Fee increases.
- Graduation router changes.
- Minimum sell size increases.
- Adapter change for an active market.
- Pricing model change before graduation.

Recommended rule:

- Allow decreases immediately when they favor users.
- Require timelock/multisig for increases or riskier changes.
- Prefer applying changes only to new markets.

### Should be immutable after first buy

These directly affect user asset safety and trust:

- Leverage token address.
- Meme token max supply.
- Curve accounting state.
- Pricing model for an already active market.
- Adapter used to redeem the pair's held LT, unless there is an emergency migration process with public review.
- LP burn recipient.
- Admin withdrawal ability over pair reserves.

Current Rekt should preserve:

- No admin withdrawal of pair reserves.
- Graduation LP goes into LP Locker; v1 has no withdrawal path.
- Users can verify the paired LT and meme token on-chain.

## Zero-buy creation

Rekt can add a future zero-buy rule version, but v1 keeps the ALT-style seed buy.

Reasoning:

- It lowers creation friction.
- It avoids forcing creators to hold inventory.
- Spam can be handled outside the bonding-curve economics.

Anti-spam options:

- Creation fee.
- Frontend listing filter.
- Rate limits on the indexer/API.
- Optional verified creator badge.
- Hide tokens until image/social/basic metadata checks pass.

Optional later:

- Keep `createToken` as create-and-seed for v1. A future rule version can add zero-buy creation if product risk/reward changes.

Pump.fun lesson:

- Zero-buy creation should behave like a draft from the public UI perspective.
- First buy or reviewed publish should be the moment the market becomes public in search/rankings.
- This keeps creation free/cheap without letting empty markets dominate discovery.

Recommended lifecycle:

- `draft`: metadata exists, no public trading/ranking.
- `active`: first buy or reviewed publish completed.
- `graduating`: bonding trades disabled while graduation is being finalized.
- `graduated`: HyperSwap meme/LT pool is live and LP is burned.
- `hidden`: frontend moderation state; sells should remain available if the market is still pre-graduation.

Current contract support:

- `RektFactory.RULE_VERSION` is stored per market.
- `RektPair` supports 0-buy creation through `createMarket`.
- Indexer/frontend still need to enforce draft/live visibility.

## Creator fee and LP burn

LP burn and creator fee are mostly separate.

LP burn means:

- The graduation liquidity cannot be rugged by withdrawing LP.
- The LP cannot be migrated later.
- There is no lock-duration or locker-upgrade trust issue.

LP burn does not automatically stop creator fees.

What matters is trade routing:

- Pre-graduation trades go through `RektPair`, so creator fees are enforceable.
- Post-graduation direct HyperSwap trades do not call Rekt contracts, so Rekt cannot enforce extra creator fees on every trade.

Ways to support post-graduation creator fees:

- UI-routed post-grad router: collect fee only when users trade through our UI/router. Users can bypass it.
- Custom AMM/pool: heavier engineering and liquidity fragmentation.
- Token transfer tax: enforceable but bad UX and can break integrations.
- Do not promise post-grad creator fees in v1.

Recommended v1:

- Promise creator fees only on pre-graduation bonding-curve trades.
- If we later add a post-grad router, describe it as fees on Rekt-routed post-grad volume, not all HyperSwap volume.

Current contract support:

- Buy and sell both charge the configured protocol/creator fee split.
- The current creator can call `setCreator` to update the fee recipient.

## Upgrade path

Versioning approach:

1. `RektFactoryV1` creates V1 markets.
2. `RektFactoryV2` creates V2 markets with new rule defaults.
3. Indexer tracks `factory`, `pair`, and `ruleVersion`.
4. Frontend shows rule version and uses the matching ABI/quoting logic.
5. Old markets stay on old contracts unless users are given an explicit migration flow.

Do not use proxy upgrades for core pair accounting in v1.

Reason:

- Immutable pair contracts are easier for users to trust.
- New versions can be launched with new contracts.
- If a bug is found, pause and migrate deliberately instead of silently changing accounting.
