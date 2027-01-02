import SwiftUI
import UIKit

struct WalletsListView: View {
    @EnvironmentObject private var store: WalletStore
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var expiryStore: AgentKeyExpiryStore
    @EnvironmentObject private var walletData: WalletDataStore
    @EnvironmentObject private var alerts: AlertStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("wallets.groupByAccess") private var groupByAccess = true
    @State private var showingAdd = false
    /// True only while a finger is down on the eye; resets on release or cancel.
    @GestureState private var holdingPeek = false
    /// VoiceOver can't press and hold, so its action toggles the peek instead.
    @State private var peekToggled = false
    /// Owned here so changing the sort can leave edit mode; reordering only
    /// makes sense in the custom order.
    @State private var editMode: EditMode = .inactive

    private var isPeeking: Bool { holdingPeek || peekToggled }

    var body: some View {
        NavigationStack {
            Group {
                if store.wallets.isEmpty {
                    emptyState
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.ocean)
                } else {
                    list
                }
            }
            .overlay {
                if isPeeking {
                    WalletPeekOverlay(wallets: store.wallets, data: walletData.data,
                                      staleIDs: walletData.staleIDs)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isPeeking)
            .navigationTitle("Wallets")
            .toolbar {
                TestnetToolbarItem(network: settings.network)
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !store.wallets.isEmpty {
                        peekButton
                        sortMenu
                        if settings.walletSort == .custom {
                            EditButton()
                        }
                    }
                    Button { showingAdd = true } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add wallet")
                }
            }
            .environment(\.editMode, $editMode)
            .onChange(of: settings.walletSort) { editMode = .inactive }
            .sensoryFeedback(.impact(weight: .light), trigger: isPeeking) { _, peeking in peeking }
            .onChange(of: isPeeking) { _, peeking in
                guard peeking, !walletData.hasData else { return }
                Task { await walletData.load(wallets: store.wallets, session: settings.session) }
            }
            .sheet(isPresented: $showingAdd) {
                AddWalletView()
            }
        }
    }

    /// A plain view rather than a `Button`: a button claims the touch and never
    /// reports press and release separately. A zero-distance drag does, and its
    /// `@GestureState` resets itself if the system cancels the touch, so the
    /// overlay can't get stuck open.
    private var peekButton: some View {
        Image(systemName: isPeeking ? "eye.fill" : "eye")
            .foregroundStyle(.tint)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).updating($holdingPeek) { _, holding, _ in
                holding = true
            })
            .accessibilityElement()
            .accessibilityLabel("Peek at wallet values")
            .accessibilityHint("Press and hold to show every wallet's value")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { peekToggled.toggle() }
    }

    private var sortMenu: some View {
        Menu {
            Toggle("Group by trading access", isOn: $groupByAccess)
            Picker("Sort by", selection: $settings.walletSort) {
                ForEach(WalletSort.allCases) { Text($0.label).tag($0) }
            }
        } label: {
            Label("Sort", systemImage: "arrow.up.arrow.down")
        }
    }

    private enum Access: String {
        case trading = "Trading"
        case watch = "Watch only"
    }

    private var list: some View {
        let ordered = settings.walletSort.sorted(store.wallets, data: walletData.data)
        let trading = ordered.filter { store.hasAgentKey($0) }
        let watch = ordered.filter { !store.hasAgentKey($0) }
        let grouped = groupByAccess && !editMode.isEditing
        return List {
            Section {
                HStack {
                    Text(ordered.count == 1 ? "1 wallet" : "\(ordered.count) wallets")
                    Spacer()
                    Text("Balance / 24h change")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .listRowBackground(Theme.surface)
            }
            if grouped && !trading.isEmpty {
                walletSection(trading, access: .trading, last: watch.isEmpty)
            }
            if grouped && !watch.isEmpty {
                walletSection(watch, access: .watch, last: true)
            }
            if !grouped {
                walletSection(ordered, access: nil, last: true)
            }
        }
        .tidalScreen()
        .navigationDestination(for: Wallet.self) { wallet in
            WalletDetailView(wallet: wallet)
        }
        .refreshable {
            await walletData.load(wallets: store.wallets, session: settings.session)
        }
        .task(id: refreshKey) {
            await expiryStore.refresh(wallets: store.wallets, session: settings.session,
                                      keyProvider: store.agentKey)
        }
    }

    private func walletSection(_ wallets: [Wallet], access: Access?, last: Bool) -> some View {
        let balances = wallets.compactMap { walletData.data[$0.id]?.value }
        let stale = wallets.contains { walletData.isStale($0) }
        return Section {
            ForEach(wallets) { wallet in
                let data = walletData.data[wallet.id]
                let isStale = walletData.isStale(wallet)
                NavigationLink(value: wallet) {
                    WalletRow(wallet: wallet, hasKey: store.hasAgentKey(wallet),
                              expiry: expiryStore.expiries[wallet.id], data: data, isStale: isStale,
                              liquidationThresholdPct: alerts.config.liquidationThresholdPct)
                }
                .contextMenu {
                    Button("Copy Address", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = wallet.address
                    }
                } preview: {
                    WalletPreview(wallet: wallet, data: data, isStale: isStale)
                }
            }
            .onDelete { offsets in offsets.map { wallets[$0] }.forEach(store.remove) }
            .onMove(perform: access == nil && settings.walletSort == .custom ? reorder : nil)
        } header: {
            if let access {
                HStack {
                    Text(access.rawValue).font(.headline).foregroundStyle(.primary)
                    Spacer()
                    if balances.count == wallets.count {
                        if stale { WalletSyncLabel(hasData: true) }
                        Text(Format.usd(balances.reduce(0, +))).monospacedDigit().privacySensitive()
                    }
                }
                .textCase(nil)
            }
        } footer: {
            if last {
                VStack(alignment: .leading, spacing: 6) {
                    if access == .watch {
                        Text("Watch-only wallets count toward your portfolio, not your trading balance.")
                    }
                    UpdatedLabel(
                        date: walletData.updatedAt,
                        isSavedRefreshing: walletData.dashboardSyncState(for: store.wallets) == .savedRefreshing
                    )
                }
            }
        }
        .listRowBackground(Theme.surface)
    }

    private func reorder(_ source: IndexSet, _ destination: Int) {
        groupByAccess = false
        store.move(fromOffsets: source, toOffset: destination)
    }

    /// Sorted so reordering wallets doesn't trigger a refresh.
    private var refreshKey: String {
        "\(settings.network.rawValue)-\(store.wallets.map(\.id.uuidString).sorted().joined())"
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No wallets yet", systemImage: "wallet.bifold")
        } description: {
            Text("Add a Hyperliquid wallet by its public address to start monitoring.")
        } actions: {
            Button("Add Wallet") { showingAdd = true }
                .buttonStyle(.borderedProminent)
        }
    }
}

/// Plain text because iOS 26 draws its own glass capsule around toolbar items.
struct TestnetToolbarItem: ToolbarContent {
    let network: HyperliquidNetwork

    var body: some ToolbarContent {
        if network == .testnet {
            ToolbarItem(placement: .topBarLeading) {
                Text(network.displayName)
                    .fixedSize()
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.cautionText)
                    .padding(.horizontal, 8)
            }
        }
    }
}

struct NetworkBadge: View {
    let network: HyperliquidNetwork

    private var fillColor: Color { network == .mainnet ? .gain : .caution }
    private var textColor: Color { network == .mainnet ? .gainText : .cautionText }

    var body: some View {
        Text(network.displayName)
            .fixedSize()
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(fillColor.opacity(Theme.networkFillOpacity))
            .foregroundStyle(textColor)
            .clipShape(Capsule())
    }
}
