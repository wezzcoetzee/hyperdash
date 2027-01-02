---
name: Hyperdash
description: A native iOS Hyperliquid trading client with the calm of a precision instrument.
colors:
  hyperliquid-mint: "#74F2DC"
  mint-pressed: "#22B8A3"
  gain: "#80F4CF"
  loss: "#FFA099"
  caution: "#FFCE7A"
  ink: "#071D25"
  ink-muted: "#6C7A78"
  paper: "#EDF6F5"
  paper-raised: "#FFFFFF"
typography:
  display:
    fontFamily: "SF Pro Rounded, -apple-system, system-ui, sans-serif"
    fontSize: "34pt"
    fontWeight: 700
    lineHeight: 1.05
    letterSpacing: "normal"
  title:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "22pt"
    fontWeight: 700
    lineHeight: 1.1
  headline:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "17pt"
    fontWeight: 600
    lineHeight: 1.2
  body:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "17pt"
    fontWeight: 400
    lineHeight: 1.3
  mono:
    fontFamily: "SF Mono, ui-monospace, monospace"
    fontSize: "15pt"
    fontWeight: 600
    lineHeight: 1.2
  label:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "11pt"
    fontWeight: 700
    lineHeight: 1.1
    letterSpacing: "0.02em"
rounded:
  pill: "4px"
  surface: "16px"
spacing:
  xs: "2px"
  sm: "4px"
  md: "8px"
  lg: "12px"
  xl: "16px"
components:
  button-primary:
    backgroundColor: "{colors.hyperliquid-mint}"
    textColor: "{colors.ink}"
    rounded: "{rounded.surface}"
    padding: "12px 20px"
  button-primary-pressed:
    backgroundColor: "{colors.mint-pressed}"
    textColor: "{colors.ink}"
  badge-long:
    textColor: "{colors.gain}"
    rounded: "{rounded.pill}"
    padding: "2px 6px"
  badge-short:
    textColor: "{colors.loss}"
    rounded: "{rounded.pill}"
    padding: "2px 6px"
  badge-testnet:
    textColor: "{colors.caution}"
    rounded: "{rounded.pill}"
    padding: "3px 8px"
---

# Design System: Hyperdash

## 1. Overview

**Creative North Star: "Tidal"**

Hyperdash is a finely-machined trading tool, not a crypto app. The scene it is built for is exact: one person, one hand on an iPhone, checking a perps position or firing an order, sometimes in bright daylight and sometimes at 2am with real money on the line. Everything answers to that moment. The interface stays quiet so the numbers can be trusted at a glance, and the single mint accent behaves like the one live indicator on an otherwise calm instrument face.

The system leans on iOS itself. Native grouped lists, SF typography, system materials, and standard sheets do the structural work, which is what earns the app its "shipped alongside Wallet and Stocks" feel. Design here is close to invisible: its job is legibility and dependability, never persuasion. There is nothing to sell, so nothing decorates. Portfolio and trading balances sit above a filled 24-hour account-value chart. The nearest liquidation warning and ranked wallet movements follow, with supporting metrics below.

This system explicitly rejects the **neon crypto casino**: no glowing gradients, no hype-green candles, no gamified dopamine, no confetti, no saturated neon on black. It equally rejects the **cluttered pro-trader terminal** (a wall of tiny numbers) and the **generic fintech / neobank** look (interchangeable rounded cards and hero-metric templates). Restraint is the identity.

**Key Characteristics:**
- Native-first: iOS grouped lists, SF type, system semantic colors, standard sheets.
- One brand voice: Hyperliquid mint (`#74F2DC`) as the sole accent, used sparingly.
- Money reads first: SF with tabular digits for the balance, monospaced figures for sizes and addresses.
- Adaptive: full light and dark support; legible in daylight and in the dark.
- Flat and calm: tonal grouping for depth, never shadows or glows.

## 2. Colors

[Theme.swift](Hyperdash/Views/Theme.swift) adapts Tidal to the chosen appearance. The screen fades from teal into ocean, with flat raised rows. Price direction uses both a sign and a color. Amber identifies liquidation risk, Testnet and warnings.

| Token | Dark | Light |
|---|---|---|
| Tide | `#104F58` | `#BEECE6` |
| Ocean | `#071D25` | `#EDF6F5` |
| Surface | `#102E36` | `#FFFFFF` |
| Mint | `#74F2DC` | `#006C68` |
| Gain | `#80F4CF` | `#006A4F` |
| Loss | `#FFA099` | `#B62742` |
| Caution | `#FFCE7A` | `#854700` |

**The Signal-Not-Decoration Rule.** Green, red, and orange only ever encode state. They never style a heading, a border, or a background for looks. If a color is not reporting a fact, it is not allowed.

## 3. Typography

**Display Font:** SF Pro Rounded (with `-apple-system` fallback)
**Body Font:** SF Pro (system default)
**Mono Font:** SF Mono (with `ui-monospace` fallback)

**Character:** Pure Apple system type. SF Rounded softens the single hero number so it reads as approachable rather than austere; SF Mono keeps every price, size, and address in perfect vertical alignment so figures can be scanned and compared without drift. Everything else is stock SF, which is the point: it disappears into the OS.

### Hierarchy
- **Display** (SF Rounded, Bold, 34pt): The account balance only. One per screen, the app's single visual headline.
- **Title** (SF, Bold, 22pt / `.title2`): Trade confirmation and result screen titles.
- **Headline** (SF, Semibold, 17pt / `.headline`): Coin symbols, wallet names, empty-state titles, section anchors.
- **Body** (SF, Regular, 17pt / `.body`): Standard row and sheet content. Its monospaced sibling (`.body.monospaced()`) renders wallet addresses.
- **Mono** (SF Mono, Semibold, 15pt / `.subheadline.monospaced` weighted): PnL values, position sizes, spot amounts, order figures. All money is monospaced.
- **Label** (SF, Bold, 11pt / `.caption2`): Uppercase-weight pills and tags (Long/Short, network, order side), with slight tracking.

### Named Rules
**The Monospaced Money Rule.** Use tabular digits for monetary values and SF Mono for addresses. Prose and labels are proportional SF; figures are never proportional. Columns of numbers must align on the digit.

**The One Headline Rule.** SF Rounded at display size is spent on exactly one element per screen: the balance. Nothing else earns that weight.

## 4. Elevation

Flat by default. Depth comes entirely from iOS tonal layering: the grouped-list backdrop (`Paper`) sits behind slightly lighter rows (`Paper Raised`), and sheets slide over a system dim. There are no drop shadows, no glows, no glassmorphism. A row is distinguished from its background by tone and inset, the way native Settings and Wallet do it, not by a floating shadow.

Sheets (Add Wallet, Trade Confirmation) use the standard iOS sheet presentation and its system material; that system-provided separation is the only "elevation" in the app.

### Named Rules
**The No-Glow Rule.** Nothing glows. The instant an element has a colored halo or blur behind it, the app has drifted toward the neon-casino aesthetic it rejects. Separation is tonal, never luminous.

## 5. Components

### Buttons
- **Shape:** Continuous iOS corners at the system default (~`{rounded.surface}`, 16px).
- **Primary:** SwiftUI `.borderedProminent` tinted mint. Mint fill, `Ink` label, used for the single committing action per screen (Unlock, Confirm Trade, Add). Pressed state deepens to `Mint Pressed`.
- **Secondary:** `.bordered` / plain, label in `.tint` mint on a neutral surface.
- **Destructive:** Red-tinted swipe actions and buttons for Close Position and Delete Wallet. Destructive intent is always red and always requires a deliberate gesture.
- **Side (Long / Short):** The order ticket's two final actions, `.borderedProminent` tinted `Gain` and `Loss`. The colour reports the side, and the word carries it too. Both lead to the confirmation sheet; neither sends anything.

### Badges / Pills
- **Style:** Small `{rounded.pill}` (4px) rectangles, colored text over the same color at ~18–25% opacity fill. No border.
- **Long / Short:** `Gain`/`Loss` text on a matching 18% tint.
- **Order side (Buy / Sell):** `Gain`/`Loss` `.caption2` bold text.
- **Network:** The Dashboard and Wallets toolbars show `Testnet` as plain `Caution` text, with no fill because iOS 26 adds its own glass capsule, and show nothing on Mainnet. The trade confirmation always names the network in a capsule, `Gain` for Mainnet and `Caution` for Testnet, both at a 22% fill, so environment is unmistakable before any trade.

### Cards / Containers
- **Corner Style:** System grouped-list corners (~10px). Cards outside a grouped list, such as those on the dashboard and the portfolio charts, are rounded rectangles using `Theme.surfaceRadius`.
- **The Account Summary is not a floating card.** It is section content inside a grouped list (balance, then a metrics row for margin/leverage/PnL). Leverage tints from `Gain` toward `Loss` as it climbs, as a risk read.
- **Background:** `Paper Raised` rows on a `Paper` backdrop; detail lists use `.listRowBackground(Theme.surface)` to sit directly on the grouped surface.
- **Shadow Strategy:** None. See Elevation.
- **Internal Padding:** Vertical rhythm at `{spacing.sm}`–`{spacing.xl}` (4–16px); rows breathe with `.padding(.vertical, 4)`.

### Charts
- **Overview:** A mint line and area fill show the portfolio value over time. Wallet sparklines use 24h PnL, excluding transfers. Hide wallet and portfolio charts in privacy mode.
- **Headline:** The card's figure is set in SF Rounded and becomes the scrubbed value while a finger is down; the subline shows the window's signed change, or the scrubbed date.
- **Line:** 2pt, coloured `Gain`/`Loss` by the window's direction (secondary when flat). No area fill, no gridlines, no y-axis labels; only the high and low are annotated, and a faint dotted rule marks the period-open value.
- **Bars (PnL only):** Per-bucket deltas (hourly on 1D, daily otherwise, monthly for long all-time spans), diverging from zero, with rounded ends and a 2px gap. A small line/bars toggle sits in the card header.
- **Range picker:** Plain text buttons under the plot, never a segmented control. The chosen period and PnL style persist.
- **Coin chart:** A coin's price as candles (body plus wick, `Gain`/`Loss` by close against open) or a 2pt line of closes coloured by the range's direction, no gridlines or y labels, high and low annotated, scrubbing on touch. Candles and Line are plain text buttons beside the headline; the choice is one setting shared by every coin chart. The coin detail leads with the price as its only headline, the signed change over the range, then the chart, a 1D to 1Y range row, a Funding section (current hourly rate, payer direction, next payment countdown, and a 24H / 7D / 30D mint funding-history line chart with dashed average rule and scrubbing), and Open interest and 24h volume. Tiny prices with 4+ leading zeros use compact subscript notation (`$0.0₅346`). When Settings → Show funding rates is on, each watchlist perpetual replaces its subtitle with its signed hourly funding rate while keeping its price sparkline, and the watchlist header shows one shared `Next payment` countdown in mint. Loading is a static grey block, never a spinner; a failure is one quiet retry row.
- **Ladder background:** On the TP/SL ladder the coin chart is drawn bare (no axes, annotations or gestures) at 45% opacity, from the price axis to the trailing edge, on the ladder's own scale so a candle sits at the same height as its price line. The scale also covers the loaded candles' high and low, so only 1D and 1W are offered; marks beyond it ride its edge. Changing range keeps the old candles up until the new ones land. Level lines and handles stay the most prominent thing.

### Inputs / Fields
- **Style:** Standard iOS text fields inside grouped `Form` sections. Address and key entry uses `.body.monospaced()` so hex is legible and verifiable.
- **Validation:** Errors surface in `Loss` red as inline `.caption`; storage/security notices use `Caution` orange.
- **Focus:** System default focus treatment; no custom glow.
- **Order ticket:** Amount-first. One SF Rounded dollar figure fed by a custom 3×4 keypad, never the system keyboard. Percent chips fill a share of buying power; leverage and TP/SL are compact menus in one row. Limit mode adds a price figure, and the keypad edits whichever figure is focused (the other dims to secondary). The reason it can't be sent shows inline in `Caution`.
- **Price ladder (TP/SL):** A vertical price axis drawn to scale, highest at the top: liquidation (`Caution`, dashed), entry (secondary, dashed), mark (primary, solid), and draggable TP (`Gain`) and SL (`Loss`) handles. A faint 10% band fills from the mark to each trigger. Handles can't cross to the wrong side of the mark. The scale refits when a drag ends, never during one. VoiceOver adjusts each handle in 0.5% steps.
- **Partial close:** A segmented picker in the close confirmation offering 25/50/75/100%, starting at 100%.

### Navigation
- **Structure:** Root `TabView` with five tabs: Dashboard, Watchlist, Wallets, Orders and Settings. Orders links to the owning wallet for review and cancellation. Wallet detail pushes in a navigation stack; Add Wallet, the order ticket (toolbar `plus`), the TP/SL ladder (tap a position) and Trade Confirmation present as sheets. The confirmation stacks over the ticket and ladder, and a completed trade closes both.
- **Peek:** Pressing and holding the eye in the Wallets toolbar overlays every wallet's value, ranked, and hides on release. Long-pressing a single row opens the native context-menu preview.
- **States:** System tab-bar tint (mint) for the active tab. Large titles except for the compact dashboard header with its update time.
- **Lock:** A full-screen lock gate (`lock.shield`, mint) precedes the tabs when biometric lock is on; Face ID unlock is a prominent mint button.

## 6. Do's and Don'ts

### Do:
- **Do** keep mint to ~10% of any screen: actions, navigation and the portfolio trend.
- **Do** set every price, size, PnL, and address with tabular figures, aligned on the digit (The Monospaced Money Rule).
- **Do** reinforce gain/loss with a `+`/`-` sign or a word ("Long", "Buy"), never hue alone.
- **Do** convey depth through tonal grouping and insets, the way native Settings and Wallet do.
- **Do** gate every money-spending action behind explicit, deliberate confirmation (sheet + biometric), and color destructive paths red.
- **Do** faintly tint custom neutral surfaces toward the mint hue rather than using flat gray.
- **Do** support light and dark equally; verify legibility in bright daylight and in a dark room.

### Don't:
- **Don't** build the **neon crypto casino**: no glowing gradients, no hype-green candles, no gamified dopamine, no confetti, no saturated neon on black.
- **Don't** let anything glow, blur, or float on a colored halo (The No-Glow Rule); no glassmorphism.
- **Don't** drift into the **cluttered pro-trader terminal**: no wall of tiny numbers that trades legibility for coverage.
- **Don't** ship the **generic fintech / neobank** look: no interchangeable rounded-card grids, no hero-metric template (big number + gradient accent + supporting stat cards). The balance is a native Stocks-style figure, not a marketing hero.
- **Don't** use gradient text (`background-clip: text`) or side-stripe accent borders anywhere.
- **Don't** introduce a second accent hue. Mint is the only voice; green/red/orange are signals, not styling.
- **Don't** use fixed light-mode surfaces in dark mode.
- **Don't** animate for decoration; motion is functional feedback only, and must respect Reduce Motion.
