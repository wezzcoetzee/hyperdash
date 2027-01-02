# Hyperdash

A native SwiftUI iOS app for monitoring and trading Hyperliquid wallets.

## What it does (v1)

- **Dashboard** compares total portfolio value with the balance of wallets that have an agent key. Rank by 24-hour dollar impact, return or balance. The main curve tracks account value; wallet trends and signed daily changes use PnL, not deposits.
- **Orders** shows open orders across wallets, filterable by trading access. Tap through to the wallet to review or cancel; stale snapshots remain read-only.
- **Monitor** any wallet by public address: total value, perp positions (leverage,
  liquidation price + distance, funding, uPnL), spot balances, open orders.
- **Watchlist**: star crypto and stock perpetuals without a position, and
  drag them into your own order. Optionally enable **Show funding rates** in
  Settings to display each perpetual's signed hourly funding rate inline with a
  shared next-payment countdown in the header. Tap a market for line or candle
  charts, custom SMA/EMA overlays, current funding rate + payer direction +
  24H/7D/30D funding history with average, and one-time or repeating price
  targets, touches, and crosses. Verified thousand-token perpetuals (such as
  `kPEPE`) display normalized per-token names and compact prices (`$0.0₅346`)
  while preserving canonical exchange IDs and execution. Local alerts can be
  late or missed, especially while iOS suspends the app.
- **Trade** with an approved agent (API) wallet key: open market or limit
  positions with leverage and TP/SL, set TP/SL on a position from a price
  ladder, close 25/50/75/100% of a position (the review shows the wallet,
  network, exact size, what stays open and estimated PnL; the receipt reports
  what actually filled), cancel orders, sell spot → USDC. Every trade is
  confirmed and gated by Face ID. Wallets whose last refresh failed are shown
  as last known and can't be traded until they sync.
- **Storage**: wallet metadata in UserDefaults + iCloud key-value store; agent
  keys in the Keychain (optionally iCloud-synced).

## Requirements

- **Full Xcode** (App Store) — the Command Line Tools alone cannot build iOS apps.
- A free Apple ID is enough to sideload to your own device (7-day rebuild cycle).
  TestFlight and push notifications need the paid Apple Developer Program.
- The widgets read wallet addresses through the App Group
  `group.com.wcoetzee.hyperdash`. Free provisioning may refuse App Groups; if
  signing fails, remove the group from both entitlements files (the app still
  runs, the widgets just show no wallets).

## Build & run

```sh
brew install xcodegen          # already installed if you followed setup
xcodegen generate              # regenerate Hyperdash.xcodeproj after adding files
open Hyperdash.xcodeproj
```

In Xcode: select the **Hyperdash** scheme → your device → set your Team under
*Signing & Capabilities* (Automatic) → Run.

Run the tests (`⌘U`) first — `SigningTests` proves the crypto pipeline works on
your machine before you trust it with real orders.

## Architecture

See [ARCHITECTURE.md](ARCHITECTURE.md) for how the app fits together and the rules to keep when changing it.

## Safety

- Start on **Testnet** (Settings → Network). Verify signing end to end before
  switching to Mainnet — see `docs/SIGNING_NOTES.md`.
- Agent keys can trade but **cannot withdraw** (Hyperliquid design). Generate one
  at https://app.hyperliquid.xyz/API.

## Roadmap

- Phase 5: monitoring backend + APNs push for liquidation/leverage alerts,
  TestFlight distribution (requires Apple Developer Program).
- Later: add to a position from its ladder, isolated margin adjustment.
