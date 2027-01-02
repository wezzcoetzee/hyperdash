import SwiftUI

struct PositionGroupsSection: View {
    static let previewCount = 3

    let groups: [PositionGroup]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Positions").font(.headline)
                Spacer()
                if groups.count > Self.previewCount {
                    NavigationLink("See all \(groups.count)") { AllPositionGroupsView() }
                        .font(.caption.weight(.semibold))
                }
            }
            ForEach(Array(groups.prefix(Self.previewCount).enumerated()), id: \.element.id) { index, group in
                if index > 0 { Divider() }
                NavigationLink(value: group.key) { PositionGroupRow(group: group) }
                    .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface,
                    in: RoundedRectangle(cornerRadius: Theme.surfaceRadius))
    }
}

struct PositionGroupRow: View {
    @EnvironmentObject private var alerts: AlertStore
    let group: PositionGroup

    private var nearLiquidation: Bool {
        group.nearestLiquidationPct.map { $0 < alerts.config.liquidationThresholdPct } ?? false
    }

    private var summary: String {
        let wallets = group.walletCount == 1 ? "wallet" : "wallets"
        return "\(Format.size(group.totalSize, for: group.key.coin)) · \(group.walletCount) \(wallets)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(Market.ticker(group.key.coin)).font(.headline)
                if !group.key.dex.isEmpty { DexTag(dex: group.key.dex) }
                DirectionTag(isLong: group.key.isLong)
                Spacer(minLength: 8)
                Text(Format.signedUSD(group.unrealizedPnl))
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(.directionText(isPositive: group.unrealizedPnl >= 0))
                    .privacySensitive()
            }
            HStack {
                Text(summary)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .privacySensitive()
                Spacer(minLength: 8)
                if let liq = group.nearestLiquidationPct {
                    Text("liq \(Format.number(liq, fractionDigits: 1))%")
                        .monospacedDigit()
                        .foregroundStyle(nearLiquidation ? Color.cautionText : .secondary)
                }
            }
            .font(.caption)
        }
        .contentShape(Rectangle())
    }
}

struct AllPositionGroupsView: View {
    @EnvironmentObject private var store: WalletStore
    @EnvironmentObject private var walletData: WalletDataStore

    var body: some View {
        let groups = PositionGroup.groups(wallets: store.wallets, data: walletData.data)
        List {
            ForEach(groups) { group in
                NavigationLink(value: group.key) { PositionGroupRow(group: group) }
            }
            .listRowBackground(Theme.surface)
        }
        .overlay {
            if groups.isEmpty {
                ContentUnavailableView("No open positions", systemImage: "chart.bar")
            }
        }
        .tidalScreen()
        .navigationTitle("Positions")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One market across every wallet: the price chart and stats, then each
/// wallet's holding with its own TP/SL and close controls. A holding row still
/// opens its wallet.
struct PositionGroupDetailView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var store: WalletStore
    @EnvironmentObject private var walletData: WalletDataStore
    @EnvironmentObject private var alerts: AlertStore
    let key: PositionGroupKey

    @State private var protecting: ProtectionTarget?
    @State private var closing: CloseTarget?
    @State private var addingAlert = false

    private struct ProtectionTarget: Identifiable {
        let wallet: Wallet
        let position: Position
        let mark: Double
        let orders: [OpenOrder]
        var id: UUID { wallet.id }
    }

    private struct CloseTarget: Identifiable {
        let wallet: Wallet
        let position: Position
        var id: UUID { wallet.id }
    }

    private var group: PositionGroup? {
        PositionGroup.group(for: key, wallets: store.wallets, data: walletData.data)
    }

    /// Trading and price alerts resolve coins against the core DEX only.
    private var isCore: Bool { key.dex.isEmpty }

    var body: some View {
        List {
            if let group {
                // Builder-DEX coins are named and served differently; no chart for them.
                if isCore { CoinMarketSection(coin: key.coin).listRowBackground(Theme.surface) }
                let issues = SyncIssues(wallets: group.holdings.map(\.wallet), data: walletData.data,
                                        failures: walletData.failures)
                if let message = issues.message() {
                    Section {
                        StaleNotice(message: message) {
                            for wallet in issues.wallets {
                                try? await walletData.refresh(wallet, session: settings.session)
                            }
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                    .listRowBackground(Theme.surface)
                }
                let hasSaved = group.holdings.contains { walletData.isSaved($0.wallet) }
                let title: String = !issues.stale.isEmpty
                    ? "Your positions · last known"
                    : hasSaved ? "Your positions · saved" : "Your positions"
                Section(title) {
                    PositionGroupRow(group: group)
                }
                .listRowBackground(Theme.surface)
                ForEach(group.holdings) { holding in
                    Section {
                        NavigationLink(value: holding.wallet) { holdingRow(holding) }
                        holdingActions(holding)
                    }
                    .listRowBackground(Theme.surface)
                }
            }
        }
        .overlay {
            if group == nil {
                ContentUnavailableView("Position closed", systemImage: "checkmark.circle")
            }
        }
        .tidalScreen()
        .navigationTitle(Market.ticker(key.coin))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isCore {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Price alert", systemImage: "bell.badge") { addingAlert = true }
                }
            }
        }
        .sheet(isPresented: $addingAlert) {
            AddPriceAlertView(coin: key.coin)
        }
        .sheet(item: $protecting) { target in
            PositionProtectionView(wallet: target.wallet, position: target.position, mark: target.mark,
                                   orders: target.orders) { refresh(target.wallet) }
        }
        .sheet(item: $closing) { target in
            TradeConfirmationView(wallet: target.wallet, context: .closePosition(target.position),
                                  session: settings.session) { refresh(target.wallet) }
        }
    }

    private func refresh(_ wallet: Wallet) {
        Task { try? await walletData.refresh(wallet, session: settings.session) }
    }

    private func holdingRow(_ holding: PositionGroup.Holding) -> some View {
        let pnl = holding.position.unrealizedPnlValue
        let near = holding.liquidationPct.map { $0 < alerts.config.liquidationThresholdPct } ?? false
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(holding.wallet.name).font(.headline)
                Spacer(minLength: 8)
                Text(Format.signedUSD(pnl))
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(.directionText(isPositive: pnl >= 0))
                    .privacySensitive()
            }
            HStack {
                Text(Format.size(holding.position.absoluteSize, for: key.coin))
                    .monospacedDigit().foregroundStyle(.secondary)
                    .privacySensitive()
                Spacer(minLength: 8)
                if let liq = holding.liquidationPct {
                    Text("liq \(Format.number(liq, fractionDigits: 1))%")
                        .monospacedDigit()
                        .foregroundStyle(near ? Color.cautionText : .secondary)
                }
            }
            .font(.caption)
            if isCore { ProtectionStatusLabel(levels: holding.protection, coin: key.coin) }
        }
    }

    /// Each holding's own controls, gated the same way wallet detail gates
    /// them: an agent key, the core DEX, and data that synced on its last try.
    @ViewBuilder
    private func holdingActions(_ holding: PositionGroup.Holding) -> some View {
        let wallet = holding.wallet
        if !isCore {
            Label("Read-only on the \(key.dex.uppercased()) DEX", systemImage: "eye")
                .font(.caption).foregroundStyle(.secondary)
        } else if !store.hasAgentKey(wallet) {
            Label("Read-only. Add an agent key to trade.", systemImage: "eye")
                .font(.caption).foregroundStyle(.secondary)
        } else if walletData.isStale(wallet) {
            Label("Refresh \(wallet.name) to manage this holding.", systemImage: "arrow.clockwise")
                .font(.caption).foregroundStyle(.cautionText)
        } else {
            HStack(spacing: 10) {
                Button {
                    guard let mark = holding.mark else { return }
                    protecting = ProtectionTarget(
                        wallet: wallet, position: holding.position, mark: mark,
                        orders: walletData.data[wallet.id]?.snapshot.openOrders ?? [])
                } label: {
                    Label("Edit TP/SL", systemImage: "shield.lefthalf.filled").frame(maxWidth: .infinity)
                }
                .disabled(holding.mark == nil)
                Button(role: .destructive) {
                    closing = CloseTarget(wallet: wallet, position: holding.position)
                } label: {
                    Label("Close…", systemImage: "xmark.circle").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            .font(.subheadline.weight(.semibold))
        }
    }
}
