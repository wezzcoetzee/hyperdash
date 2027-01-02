import SwiftUI

struct OrdersView: View {
    @EnvironmentObject private var store: WalletStore
    @EnvironmentObject private var walletData: WalletDataStore
    @EnvironmentObject private var settings: AppSettings
    @State private var filter = WalletFilter.all
    @State private var sort = OrderSort.newest

    private enum WalletFilter: String, CaseIterable {
        case all = "All wallets"
        case trading = "Trading"
        case watch = "Watch only"
    }

    private enum OrderSort: String, CaseIterable {
        case newest = "Newest first"
        case asset = "Asset"
        case wallet = "Wallet"
    }

    private var wallets: [Wallet] {
        store.wallets.filter { wallet in
            switch filter {
            case .all: true
            case .trading: store.hasAgentKey(wallet)
            case .watch: !store.hasAgentKey(wallet)
            }
        }
    }

    private func entries(for wallets: [Wallet]) -> [OrderEntry] {
        wallets.flatMap { wallet in
            let orders = walletData.data[wallet.id]?.snapshot.openOrders ?? []
            return orders.map { OrderEntry(wallet: wallet, order: $0) }
        }.sorted { lhs, rhs in
            switch sort {
            case .newest: lhs.order.timestamp > rhs.order.timestamp
            case .asset: Market.ticker(lhs.order.coin).localizedStandardCompare(Market.ticker(rhs.order.coin)) == .orderedAscending
            case .wallet: lhs.wallet.name.localizedStandardCompare(rhs.wallet.name) == .orderedAscending
            }
        }
    }

    var body: some View {
        let selected = wallets
        let orders = entries(for: selected)
        let stale = selected.filter { walletData.isStale($0) }
        let pending = selected.contains { walletData.data[$0.id] == nil && !walletData.isStale($0) }

        NavigationStack {
            List {
                Picker("Wallets", selection: $filter) {
                    ForEach(WalletFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Theme.surface)

                if !stale.isEmpty {
                    Section {
                        ForEach(stale) { wallet in
                            let status = walletData.data[wallet.id] == nil ? "Orders unavailable" : "Last known orders"
                            Label("\(wallet.name) · \(status)", systemImage: "exclamationmark.triangle")
                                .font(.subheadline)
                                .foregroundStyle(Color.cautionText)
                        }
                    } footer: {
                        Text("Pull to refresh.")
                    }
                    .listRowBackground(Theme.surface)
                }

                Section {
                    ForEach(orders) { entry in
                        NavigationLink(value: entry.wallet) {
                            OpenOrderRow(order: entry.order, walletName: entry.wallet.name,
                                         watchOnly: !store.hasAgentKey(entry.wallet), stale: walletData.isStale(entry.wallet))
                        }
                    }
                    if pending {
                        Text("Loading orders…").foregroundStyle(.secondary)
                    } else if orders.isEmpty && !stale.isEmpty {
                        Text("No confirmed open orders").foregroundStyle(.secondary)
                    } else if orders.isEmpty {
                        Text(selected.isEmpty ? "No wallets in this group" : "No open orders")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    if !orders.isEmpty {
                        HStack {
                            Text(orders.count == 1 ? "1 open order" : "\(orders.count) open orders")
                                .privacySensitive()
                            Spacer()
                            Text("Price / Size")
                        }
                        .textCase(nil)
                    }
                } footer: {
                    if !orders.isEmpty {
                        Text("Open a wallet to review or cancel its orders.")
                    }
                }
                .listRowBackground(Theme.surface)
            }
            .tidalScreen()
            .navigationTitle("Orders")
            .navigationDestination(for: Wallet.self) { WalletDetailView(wallet: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Sort by", selection: $sort) {
                            ForEach(OrderSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    } label: {
                        Label("Sort orders", systemImage: "arrow.up.arrow.down")
                    }
                }
            }
            .refreshable {
                await walletData.load(wallets: store.wallets, session: settings.session)
            }
        }
    }
}

private struct OrderEntry: Identifiable {
    let wallet: Wallet
    let order: OpenOrder
    var id: String { "\(wallet.id):\(order.id)" }
}
