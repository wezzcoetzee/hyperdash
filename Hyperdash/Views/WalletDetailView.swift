import SwiftUI

struct WalletDetailView: View {
    let wallet: Wallet

    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var store: WalletStore
    @EnvironmentObject private var expiryStore: AgentKeyExpiryStore
    @EnvironmentObject private var walletData: WalletDataStore
    @StateObject private var model: WalletDetailViewModel
    @State private var tradeContext: TradeContext?
    @State private var ticketCoin: TicketCoin?
    @State private var protecting: ProtectionTarget?
    @State private var priceAlertCoin: AlertCoin?
    @State private var editingAgentKey = false
    @State private var renaming = false
    @State private var draftName = ""

    private struct AlertCoin: Identifiable { let coin: String; var id: String { coin } }
    private struct TicketCoin: Identifiable { let coin: String; var id: String { coin } }
    private struct ProtectionTarget: Identifiable {
        let position: Position
        let mark: Double
        var id: String { position.coin }
    }

    init(wallet: Wallet) {
        self.wallet = wallet
        _model = StateObject(wrappedValue: WalletDetailViewModel(wallet: wallet))
    }

    private var canTrade: Bool { store.hasAgentKey(wallet) }

    /// Trading acts on the snapshot's sizes and orders, so a wallet whose last
    /// refresh failed is shown as last known and not traded until it syncs.
    private var isStale: Bool { walletData.isStale(wallet) }
    private var canAct: Bool { canTrade && !isStale }

    private var currentWallet: Wallet {
        store.wallets.first { $0.id == wallet.id } ?? wallet
    }

    var body: some View {
        List {
            if let snapshot = model.snapshot {
                content(snapshot)
            } else if case .failed(let message) = model.state {
                errorRow(message)
            } else {
                loadingSkeleton
            }
        }
        .listStyle(.insetGrouped)
        .tidalScreen()
        .navigationTitle(currentWallet.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if canAct, model.snapshot != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Trade", systemImage: "plus") {
                        ticketCoin = TicketCoin(coin: model.snapshot?.perps.openPositions.first?.coin ?? "BTC")
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Rename", systemImage: "pencil") {
                        draftName = currentWallet.name
                        renaming = true
                    }
                    Picker("Wallet icon", selection: iconSelection) {
                        ForEach(WalletIcon.allCases) { icon in
                            Label(icon.label, systemImage: icon.rawValue).tag(icon)
                        }
                    }
                } label: {
                    Image(systemName: currentWallet.icon.rawValue)
                }
                .accessibilityLabel("Edit wallet")
            }
        }
        .alert("Rename Wallet", isPresented: $renaming) {
            TextField("Name", text: $draftName)
            Button("Cancel", role: .cancel) {}
            Button("Save", action: saveName)
                .disabled(draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .refreshable { await model.refresh(session: settings.session, store: walletData) }
        .task(id: settings.network) { await model.refresh(session: settings.session, store: walletData) }
        .task(id: settings.network) {
            await expiryStore.refresh(wallets: store.wallets, session: settings.session,
                                      keyProvider: store.agentKey)
        }
        .sheet(item: $tradeContext) { context in
            TradeConfirmationView(wallet: wallet, context: context, session: settings.session, onCompleted: reload)
        }
        .sheet(item: $ticketCoin) { item in
            if let snapshot = model.snapshot {
                OrderTicketView(wallet: wallet, coin: item.coin, available: snapshot.availableToTrade,
                                positions: snapshot.perps.openPositions, onCompleted: reload)
            }
        }
        .sheet(item: $protecting) { target in
            PositionProtectionView(wallet: wallet, position: target.position, mark: target.mark,
                                   orders: model.snapshot?.openOrders ?? [], onCompleted: reload)
        }
        .sheet(item: $priceAlertCoin) { item in
            AddPriceAlertView(coin: item.coin)
        }
        .sheet(isPresented: $editingAgentKey) {
            EditAgentKeyView(wallet: currentWallet) {
                Task {
                    await expiryStore.refresh(wallets: store.wallets, session: settings.session,
                                              keyProvider: store.agentKey)
                }
            }
        }
    }

    private func reload() {
        Task { await model.load(session: settings.session, store: walletData) }
    }

    private var iconSelection: Binding<WalletIcon> {
        Binding(
            get: { currentWallet.icon },
            set: { newIcon in
                var updated = currentWallet
                updated.icon = newIcon
                store.update(updated)
            }
        )
    }

    private func saveName() {
        let name = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var updated = currentWallet
        updated.name = name
        store.update(updated)
    }

    private static let cardInsets = EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)

    private func walletValue(_ snapshot: WalletSnapshot?) -> some View {
        let data = walletData.data[wallet.id]
        return Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Wallet value")
                    Spacer()
                    Text(canTrade ? "Trading" : "Watch only")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Text(snapshot.map { Format.usd($0.accountBalanceUSDC) } ?? "$00,000.00")
                    .font(.system(.largeTitle, design: .rounded).bold())
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .privacySensitive()
                if let change = data?.dayChange, snapshot != nil {
                    HStack {
                        DayChangeText(change: change, showsAmount: true)
                        Text("· 24h").foregroundStyle(.secondary)
                    }
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .privacySensitive()
                    if !settings.privacyMode {
                        TidalTrend(points: model.pnlChart(.day), color: .directionText(isPositive: change.isPositive), filled: true)
                            .frame(height: 62)
                    }
                } else if snapshot == nil {
                    ChartPlaceholder().frame(height: 62)
                }
            }
            .padding(.vertical, 4)
            .redacted(reason: snapshot == nil ? .placeholder : [])
            if let snapshot {
                DisclosureGroup("Account breakdown") {
                    AccountSummaryCard(snapshot: snapshot)
                }
                .font(.subheadline)
            }
        } footer: {
            UpdatedLabel(
                date: model.fetchedAt,
                isSavedRefreshing: walletData.isSaved(wallet) && walletData.failures[wallet.id] == nil
            )
        }
        .listRowBackground(Theme.surface)
    }

    @ViewBuilder
    private func content(_ snapshot: WalletSnapshot) -> some View {
        if let message = SyncIssues(wallets: [currentWallet], data: walletData.data,
                                    failures: walletData.failures).message() {
            Section {
                StaleNotice(
                    message: message,
                    detail: canTrade ? "Trading is paused until it refreshes." : nil
                ) {
                    await model.load(session: settings.session, store: walletData)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Theme.surface)
            }
        } else if walletData.isSaved(wallet) {
            Section {
                SavedBalancesNotice(
                    title: "Showing saved balances",
                    detail: canTrade ? "Refreshing… Trading is paused until it refreshes." : "Refreshing…"
                )
                .listRowInsets(EdgeInsets())
                .listRowBackground(Theme.surface)
            }
        }

        walletValue(snapshot)

        if !snapshot.openPositions.isEmpty {
            Section("Positions") {
                ForEach(snapshot.openPositions) { entry in
                    positionRow(entry, in: snapshot)
                }
            }
            .listRowBackground(Theme.surface)
        }

        Section("Open orders") {
            if snapshot.openOrders.isEmpty {
                Text("No open orders").foregroundStyle(.secondary)
            } else {
                ForEach(snapshot.openOrders) { order in
                    OpenOrderRow(order: order)
                        .swipeActions(edge: .trailing) {
                            if canAct {
                                Button {
                                    tradeContext = .cancelOrder(order)
                                } label: { Label("Cancel", systemImage: "xmark") }
                                .tint(.red)
                            }
                        }
                }
            }
        }
        .listRowBackground(Theme.surface)

        let spot = snapshot.spot.nonZeroBalances
        if !spot.isEmpty {
            Section("Spot") {
                ForEach(spot) { balance in
                    SpotBalanceRow(balance: balance, usdValue: snapshot.usdValue(of: balance))
                        .swipeActions(edge: .trailing) {
                            if canAct && !balance.isUSDC {
                                Button {
                                    tradeContext = .sellSpot(balance)
                                } label: { Label("Sell", systemImage: "dollarsign.arrow.circlepath") }
                                .tint(.orange)
                            }
                        }
                }
            }
            .listRowBackground(Theme.surface)
        }

        if !snapshot.openPositions.isEmpty {
            Section {
                ShortLongRatioCard(exposure: snapshot.sideExposure)
            }
            .listRowBackground(Theme.surface)
        }

        Section {
            PortfolioChartCard(title: "Account Value", period: $model.chartPeriod,
                               points: model.accountValueChart(model.chartPeriod), kind: .accountValue)
                .listRowInsets(Self.cardInsets)
                .listRowBackground(Theme.surface)
            PortfolioChartCard(title: "PnL", period: $model.chartPeriod,
                               points: model.pnlChart(model.chartPeriod), kind: .pnl)
                .listRowInsets(Self.cardInsets)
                .listRowBackground(Theme.surface)
        }

        FundingSummarySection(state: model.funding) {
            Task { await model.loadFunding(session: settings.session) }
        }
        .listRowBackground(Theme.surface)

        ActivitySection(wallet: wallet)
            .listRowBackground(Theme.surface)

        // Trading and price alerts both resolve coins against the core DEX's
        // asset ids, so builder-DEX positions are read-only here.
        let corePositions = snapshot.openPositions.filter(\.isCore).map(\.position)
        if canAct && (!corePositions.isEmpty || !snapshot.openOrders.isEmpty) {
            Section {
                Button("Close all positions & orders…", role: .destructive) {
                    tradeContext = .closeAll(positions: corePositions, orders: snapshot.openOrders)
                }
            } footer: {
                Text(corePositions.count < snapshot.openPositions.count
                     ? "Markets out every Hyperliquid position and cancels every resting order. Positions on other DEXs are not included."
                     : "Markets out every open position and cancels every resting order.")
            }
            .listRowBackground(Theme.surface)
        }

        Section {
            LabeledContent("Address", value: wallet.shortAddress)
                .font(.footnote)
            if canTrade, let expiry = expiryStore.expiries[wallet.id] {
                LabeledContent("Agent key") {
                    AgentKeyBadge(expiry: expiry)
                }
                .font(.footnote)
                if expiry.source == .estimated {
                    Text("Estimated from key add date.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if !canTrade {
                Label("Read-only — add an agent key to trade", systemImage: "eye")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button(canTrade ? "Replace agent key…" : "Add agent key…") {
                editingAgentKey = true
            }
            .font(.footnote)
        }
        .listRowBackground(Theme.surface)
    }

    /// The position with its TP/SL underneath. Tapping anywhere on it opens the
    /// TP/SL editor when the position can be traded; the chevron says so.
    private func positionRow(_ entry: DexPosition, in snapshot: WalletSnapshot) -> some View {
        let mark = snapshot.mark(for: entry)
        let target = canAct && entry.isCore
            ? mark.map { ProtectionTarget(position: entry.position, mark: $0) } : nil
        return VStack(alignment: .leading, spacing: 10) {
            PositionRow(position: entry.position, dex: entry.isCore ? nil : entry.dex, markPrice: mark)
            if entry.isCore {
                Divider()
                HStack {
                    ProtectionStatusLabel(
                        levels: ProtectionLevels(coin: entry.position.coin, orders: snapshot.openOrders),
                        coin: entry.position.coin
                    )
                    Spacer(minLength: 8)
                    if target != nil {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if let target { protecting = target } }
        .accessibilityAction(named: "Take profit and stop loss") { if let target { protecting = target } }
        .swipeActions(edge: .trailing) {
            if canAct && entry.isCore {
                Button {
                    tradeContext = .closePosition(entry.position)
                } label: { Label("Close", systemImage: "xmark.circle") }
                .tint(.red)
            }
        }
        .swipeActions(edge: .leading) {
            if entry.isCore {
                Button {
                    priceAlertCoin = AlertCoin(coin: entry.position.coin)
                } label: { Label("Alert", systemImage: "bell") }
                .tint(.indigo)
            }
        }
    }

    @ViewBuilder
    private var loadingSkeleton: some View {
        walletValue(nil)

        Section("Positions") {
            ForEach(0..<2, id: \.self) { _ in skeletonRow }
        }
        .listRowBackground(Theme.surface)

        Section {
            ForEach(["Account Value", "PnL"], id: \.self) { title in
                PortfolioChartCard.Placeholder(title: title)
                    .listRowInsets(Self.cardInsets)
                    .listRowBackground(Theme.surface)
            }
        }
    }

    private var skeletonRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("COIN").font(.headline)
                Spacer()
                Text("+$0,000.00").font(.subheadline.weight(.semibold)).monospacedDigit()
            }
            HStack(spacing: 16) {
                Text("0.0000")
                Text("$00,000")
                Text("$00,000")
            }
            .font(.caption)
        }
        .padding(.vertical, 4)
        .redacted(reason: .placeholder)
        .accessibilityLabel("Loading position")
    }

    private func errorRow(_ message: String) -> some View {
        VStack(spacing: 12) {
            Label("Couldn't load wallet", systemImage: "wifi.exclamationmark")
                .font(.headline)
            Text(message).font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Retry") { Task { await model.load(session: settings.session, store: walletData) } }
                .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .listRowBackground(Theme.surface)
    }
}
