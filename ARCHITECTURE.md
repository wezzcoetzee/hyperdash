# Architecture

Hyperdash is a SwiftUI iOS app its owner uses to watch Hyperliquid wallets and trade them from a phone. It has no backend: the app and its widget talk straight to Hyperliquid, and agent keys sign on the device.

Terms used here are defined in [CONTEXT.md](CONTEXT.md). Product and visual intent live in [PRODUCT.md](PRODUCT.md) and [DESIGN.md](DESIGN.md).

## Topology

```mermaid
flowchart LR
    subgraph device["iPhone"]
        Views["Views and view models"]
        Data["WalletDataStore"]
        Saved[("Local wallet cache")]
        Desk["TradeDesk"]
        Vault["Vault"]
        Alerts["Alert runner"]
        Widget["Widget extension"]
        Keys[("Keychain")]
        Defaults[("UserDefaults")]
        Group[("App Group")]
    end
    Info["Hyperliquid /info"]
    Socket["Hyperliquid WebSocket"]
    Exchange["Hyperliquid /exchange"]
    Cloud["iCloud"]

    Views -->|"read"| Data
    Views -->|"charts, fills, funding"| Info
    Views -->|"submit reviewed trade"| Desk
    Data -->|"poll every 30s"| Info
    Data <-->|"restore and save snapshots"| Saved
    Socket -->|"live mids"| Data
    Socket -->|"fixed price targets"| Alerts
    Desk -->|"price and metadata"| Info
    Desk -->|"request key"| Vault
    Vault -->|"read after Face ID"| Keys
    Desk -->|"signed action"| Exchange
    Alerts -->|"mids, candles and positions"| Info
    Alerts -->|"alert config"| Defaults
    Views -->|"wallet list, watchlist and settings"| Defaults
    Views -->|"addresses, network, privacy flag"| Group
    Widget -->|"read feed"| Group
    Widget -->|"public data"| Info
    Defaults -.->|"wallet list, opt-in"| Cloud
    Keys -.->|"agent keys, opt-in"| Cloud
```

| Part | Job | Where |
|---|---|---|
| App | Owns the stores, and runs the poll and live feed | [Hyperdash/App](Hyperdash/App) |
| Views and view models | Screens and their state | [Hyperdash/Views](Hyperdash/Views), [Hyperdash/Store](Hyperdash/Store) |
| `WalletDataStore` | Shared snapshots and portfolios for Dashboard, Wallets, wallet detail and Orders. Orders filters cached data locally; actions stay in wallet detail | [WalletDataStore.swift](Hyperdash/Store/WalletDataStore.swift) |
| Networking | `/info`, `/exchange` and WebSocket clients, asset metadata | [Hyperdash/Networking](Hyperdash/Networking) |
| `TradeDesk` | Turns a trade intent into a plan, then signs and submits it | [TradeDesk.swift](Hyperdash/Trading/TradeDesk.swift) |
| Vault and Keychain | Hold agent keys and release one for a trade | [Hyperdash/Security](Hyperdash/Security) |
| Signing | msgpack, EIP-712, secp256k1 and order wire formats | [Hyperdash/Signing](Hyperdash/Signing) |
| Watchlist | Stores starred core perps and `xyz` stocks, in the user's order, and visible SMA/EMA overlays locally per network, independent of wallets; optional hourly funding rates and asset detail 24H/7D/30D funding history come from `metaAndAssetCtxs` and `fundingHistory` | [WatchlistStore](Hyperdash/Store/WatchlistStore.swift) |
| Alert runner | Checks price, moving average and liquidation alerts, posts local notifications | [Hyperdash/Alerts](Hyperdash/Alerts) |
| Widget extension | Home and lock screen totals, fetched on its own | [HyperdashWidgets](HyperdashWidgets) |

## Main flow: placing a trade

Every trade takes this path.

```mermaid
sequenceDiagram
    participant Sheet as "Confirmation sheet"
    participant Desk as "TradeDesk"
    participant Vault as "Vault"
    participant HL as "Hyperliquid"

    Sheet->>Desk: "prepare(context)"
    Desk->>HL: "fetch asset metadata and mids as needed"
    Desk-->>Sheet: "TradePlan: review rows and unsigned actions"
    Sheet->>Desk: "execute(plan) after the user confirms"
    Desk->>Vault: "signingKey(for wallet)"
    Vault->>Vault: "Face ID or passcode"
    Vault-->>Desk: "agent key"
    loop "each action, in order"
        Desk->>HL: "POST /exchange, signed"
        HL-->>Desk: "statuses"
    end
    Desk-->>Sheet: "TradeReceipt"
    Sheet->>HL: "refresh the wallet"
```

On reopen, the dashboard can show saved figures while the first poll runs. The timestamp reflects the oldest fetch, not the time the app reopened. A failed refresh keeps those figures visible with a retry notice. Restored balances are for display only until refreshed.

Reading is separate. While the app is active and unlocked, `/info` is polled every 30s and is the source of truth. The WebSocket only reprices cached core-DEX wallet data and watched markets between polls, because it carries mids and nothing else.

## Boundaries and constraints

**Money and keys**

- **Signed bytes and posted JSON must describe the same action.** msgpack field order and price/size rounding follow the Python SDK. A mismatch gets the order rejected. Run the checks in [SIGNING_NOTES.md](docs/SIGNING_NOTES.md) after touching this.
- **Trade signing gets its key only through `Vault`.** The Face ID gate is app code in `DeviceVault`, not a Keychain access control, so `KeyStore.agentKey` returns a key without prompting. It is also read to match agent expiry and to move keys in or out of iCloud Keychain. A new signing path that calls it directly skips Face ID.
- **Multi-action trades are not atomic.** Opening sets leverage, then orders. Changing TP/SL places the new triggers, then cancels the old. Close-all orders, then cancels. A later failure leaves the earlier steps applied, and the sheet shows only the error. Keep protection in place-then-cancel order, or a failure leaves a position unguarded.
- **Stale wallets cannot be traded, and only the views enforce it.** `TradeDesk` does not check. The confirmation sheet is the last gate, so anything else that calls `execute` must check `WalletDataStore.isStale`.

**Market coverage**

- **Trading, wallet repricing and liquidation alerts cover the core DEX only.** The watchlist, its charts and price alerts also cover stocks on the `xyz` builder DEX, stored under their full name (`xyz:NVDA`). Asset ids and coin names are scoped to a DEX. Builder-DEX (HIP-3) positions are shown, but offering an action on one would resolve it against core metadata.
- **Account value depends on the account abstraction.** Under unified account or portfolio margin, spot balances already include perp collateral, so adding perps equity counts it twice. Price wallets through `WalletSnapshot`.

**State**

- **Data from one network must never show under another.** `WalletDataStore` clears on a switch and drops late responses and socket mids. New caches need the network in their key or the same reset.
- **Money figures need `.privacySensitive()`.** Privacy mode redacts only views marked with it. Trade review rows are redacted unless `TradePlan.isPrivate(row:)` lists their label as public.

**Widget and background**

- **The widget target compiles a hand-picked list of app files** ([project.yml](project.yml)). A new dependency in one of them has to be added to the list or the widget stops building. Nothing that touches signing or the Keychain goes in it, and only public data goes in the App Group.
- **A widget total is all wallets or nothing.** One failed wallet fails the entry, because a partial total reads as a loss.
- **Alerts are best-effort.** Active, unlocked sessions check fixed prices on live mids and poll every 30 seconds. Moving-average rules keep their own interval and replay available closed candles since the last check. A cross compares consecutive closes to their respective averages; a touch checks the full candle range against the prior average. Removing a favorite or hiding its line leaves rules intact. iOS decides when the background task runs, so a liquidation warning can be late or missing. Price alerts carry their network and fired-liquidation keys are stored per network; only the selected network's alerts are checked.

## Key decisions

| Decision | Instead of | Why |
|---|---|---|
| Sign with an approved agent (API) wallet key | | An agent key can trade but cannot withdraw |
| Poll `/info`, reprice from the `allMids` socket | Polling alone | Marks could be 30s stale while watching a position |
| Widget compiles shared source files | Duplicating them | One copy of the models and networking |
| One `WalletDataStore` behind every wallet screen | Each screen fetching its own copy | Numbers agree, and a later screen renders immediately |
| 24h change from portfolio PnL history | | Deposits and withdrawals don't count as gains |
