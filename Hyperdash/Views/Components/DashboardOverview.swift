import SwiftUI

struct DashboardOverview: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var store: WalletStore
    @EnvironmentObject private var cache: WalletDataStore
    @EnvironmentObject private var alerts: AlertStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var sort = Ranking.impact
    let totals: DashboardViewModel.Totals
    let history: [PortfolioPoint]
    let groups: [PositionGroup]
    var showsRowSyncLabels = true

    private enum Ranking: String, CaseIterable {
        case impact = "24h impact"
        case change = "24h return"
        case balance = "Balance"
    }

    private var ranked: [Wallet] {
        let wallets = store.wallets
        switch sort {
        case .impact:
            return wallets.sorted {
                abs(cache.data[$0.id]?.dayChange?.amount ?? 0) > abs(cache.data[$1.id]?.dayChange?.amount ?? 0)
            }
        case .change: return WalletSort.dayChange.sorted(wallets, data: cache.data)
        case .balance: return WalletSort.value.sorted(wallets, data: cache.data)
        }
    }

    private var tradingValue: Double? {
        let trading = store.wallets.filter(store.hasAgentKey)
        let values = trading.compactMap { cache.data[$0.id]?.value }
        return values.count == trading.count ? values.reduce(0, +) : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            balances
            if !settings.privacyMode, history.count > 1 {
                TidalTrend(points: history, color: Theme.mint, filled: true)
                    .frame(height: 90)
                    .padding(.horizontal, -12)
            }
            if let risk = groups.first?.holdings.min(by: {
                ($0.liquidationPct ?? .infinity) < ($1.liquidationPct ?? .infinity)
            }), let distance = risk.liquidationPct, distance <= alerts.config.liquidationThresholdPct {
                NavigationLink(value: risk.wallet) {
                    HStack {
                        Image(systemName: "exclamationmark.triangle")
                        Text("\(risk.wallet.name) · \(Market.ticker(risk.position.coin)) \(Format.percent(distance)) from liquidation")
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").imageScale(.small)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.cautionText)
                    .frame(minHeight: 44)
                    .overlay(alignment: .top) { Color.cautionText.opacity(0.3).frame(height: 1) }
                    .overlay(alignment: .bottom) { Color.cautionText.opacity(0.3).frame(height: 1) }
                }
            }
            HStack {
                Text("Wallets").font(.title3.bold())
                Spacer()
                Menu {
                    Picker("Sort wallets", selection: $sort) {
                        ForEach(Ranking.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    HStack { Text(sort.rawValue); Image(systemName: "chevron.down") }.font(.subheadline)
                }
            }
            VStack(spacing: 0) {
                ForEach(ranked) { wallet in
                    Divider()
                    NavigationLink(value: wallet) { row(wallet) }.buttonStyle(.plain)
                }
            }
            SummaryMetricsRow(metrics: [
                .init("Open PnL", Format.signedUSD(totals.openPnl),
                      tint: totals.openPnl == 0 ? .primary : .directionText(isPositive: totals.openPnl > 0)),
                .init("Open exposure", Format.usd(totals.openExposure)),
                .init("Wallets", "\(totals.walletCount)")
            ])
        }
    }

    private var balances: some View {
        let changes = store.wallets.compactMap { cache.data[$0.id]?.dayChange }
        return VStack(alignment: .leading, spacing: 4) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                                                     : AnyLayout(HStackLayout(alignment: .bottom))
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Portfolio").font(.subheadline).foregroundStyle(.secondary)
                    Text(Format.usd(totals.balance)).font(.largeTitle.weight(.medium)).privacySensitive()
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 6) }
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
                    Text("Trading").font(.subheadline).foregroundStyle(.secondary)
                    Text(tradingValue.map { Format.usd($0) } ?? "—").font(.headline).privacySensitive()
                }
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            .contentShape(Rectangle())
            .onTapGesture { settings.privacyMode.toggle() }
            .sensoryFeedback(.impact(weight: .light), trigger: settings.privacyMode)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(settings.privacyMode ? "Shows balances" : "Hides balances")
            HStack {
                if changes.count == store.wallets.count {
                    DayChangeText(change: DayChange.combined(changes), showsAmount: true)
                        .font(.subheadline.weight(.semibold)).privacySensitive()
                } else {
                    Text("Incomplete history").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("24 hours").font(.caption).foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
    }

    private func row(_ wallet: Wallet) -> some View {
        let data = cache.data[wallet.id]
        let change = data?.dayChange
        let color: Color = change?.amount == 0 ? .secondary : .directionText(isPositive: change?.isPositive == true)
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(wallet.name).font(.headline).lineLimit(1)
                Text(data.map { Format.usd($0.value) } ?? "—").font(.caption).foregroundStyle(.secondary).privacySensitive()
                if showsRowSyncLabels, cache.isStale(wallet) { WalletSyncLabel(hasData: data != nil) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !settings.privacyMode, !typeSize.isAccessibilitySize, let data, change != nil {
                TidalTrend(points: data.portfolio.pnlSeries(.day), color: color)
                    .frame(minWidth: 42, maxWidth: 100, minHeight: 30, maxHeight: 30)
            }
            Group {
                if let change {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(Format.signedUSD(change.amount)).font(.headline)
                        if let percent = change.percent { Text(Format.signedPercent(percent)).font(.caption) }
                    }
                    .foregroundStyle(color).privacySensitive()
                } else {
                    Text("—").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .monospacedDigit().padding(.vertical, 10).contentShape(Rectangle())
    }
}
