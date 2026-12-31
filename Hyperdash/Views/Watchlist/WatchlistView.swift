import SwiftUI

struct WatchlistView: View {
    @StateObject private var store: WatchlistStore
    @State private var adding = false
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var alerts: AlertStore

    init(network: HyperliquidNetwork) {
        _store = StateObject(wrappedValue: WatchlistStore(network: network))
    }

    var body: some View {
        NavigationStack {
            List {
                if store.coins.isEmpty {
                    ContentUnavailableView {
                        Label("Watchlist", systemImage: "star")
                    } description: {
                        Text("Follow crypto and stocks without opening a position.")
                    } actions: {
                        Button("Add assets") { adding = true }.buttonStyle(.borderedProminent)
                            .tint(Theme.mint).foregroundStyle(Theme.ocean)
                    }
                    .listRowBackground(Theme.surface)
                } else {
                    let counts = Dictionary(grouping: active, by: \.coin).mapValues(\.count)
                    Section {
                        ForEach(store.coins, id: \.self) { coin in
                            NavigationLink {
                                WatchDetailView(coin: coin, store: store)
                            } label: {
                                WatchRow(coin: coin, alertCount: counts[coin, default: 0])
                            }
                            .swipeActions {
                                Button("Remove", role: .destructive) { store.toggle(coin) }
                            }
                        }
                        .onMove { store.coins.move(fromOffsets: $0, toOffset: $1) }
                    } header: {
                        HStack {
                            Text("Your order")
                            Spacer()
                            Text("Price / 24h")
                        }.textCase(nil)
                    }
                    .listRowBackground(Theme.surface)
                }
                WatchAlerts(coins: store.coins, store: store)
            }
            .tidalScreen()
            .navigationTitle("Watchlist")
            .toolbar {
                if !store.coins.isEmpty { ReorderButton() }
                Button("Add assets", systemImage: "plus") { adding = true }
            }
            .sheet(isPresented: $adding) { MarketPicker(store: store) }
        }
    }

    private var active: [PriceAlert] {
        alerts.config.priceAlerts(on: settings.network).filter(\.isPending)
    }
}

/// `EditButton` with a clearer label. It drives the list's own edit mode: supplying
/// a binding from `WatchlistView` makes a dropped row snap back until relaunch.
private struct ReorderButton: View {
    @Environment(\.editMode) private var editMode

    var body: some View {
        let editing = editMode?.wrappedValue.isEditing == true
        Button(editing ? "Done" : "Reorder") {
            withAnimation { editMode?.wrappedValue = editing ? .inactive : .active }
        }
    }
}

private struct MarketIcon: View {
    let coin: String

    var body: some View {
        let symbols = ["BTC": "₿", "ETH": "♦", "SOL": "≋", "HYPE": "∿", "LINK": "⬡"]
        let colors: [String: Color] = ["BTC": .orange, "ETH": .indigo, "SOL": .purple,
                                       "HYPE": .teal, "LINK": .blue]
        let palette: [Color] = [.green, .blue, .purple, .orange, .pink, .indigo, .teal, .brown]
        let ticker = Market.ticker(coin)
        let shade = ticker.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palette.count
        Text(symbols[coin] ?? String(ticker.prefix(1)))
            .font(.system(.title3, design: .rounded).bold()).foregroundStyle(.white)
            .frame(width: 30, height: 30).background(colors[coin] ?? palette[shade], in: Circle())
            .accessibilityHidden(true)
    }
}

private struct MarketPicker: View {
    @ObservedObject var store: WatchlistStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var markets: Loadable<[Market]> = .loading
    @State private var retry = 0

    var body: some View {
        NavigationStack {
            List {
                switch markets {
                case .loading: Text("Loading markets…").listRowBackground(Theme.surface)
                case .failed:
                    ChartRetryRow(message: "Couldn’t load markets.") { retry += 1 }
                        .listRowBackground(Theme.surface)
                case .loaded(let all):
                    let matches = all.filter { $0.matches(query) }
                    if matches.isEmpty { ContentUnavailableView.search(text: query).listRowBackground(Theme.surface) }
                    Section("All markets, by volume") {
                        ForEach(matches) { market in
                            let coin = market.coin
                            Button { store.toggle(coin) } label: {
                                HStack {
                                    MarketIcon(coin: coin)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(Market.ticker(coin)).bold().foregroundStyle(.primary)
                                        Text([Market.name(coin), Market.kind(coin)].compactMap { $0 }.joined(separator: " · "))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: store.coins.contains(coin) ? "star.fill" : "star")
                                        .foregroundStyle(Theme.mint)
                                }
                            }
                            .tint(.primary)
                            .accessibilityValue(store.coins.contains(coin) ? "Watching" : "Not watching")
                        }
                    }
                    .listRowBackground(Theme.surface)
                }
            }
            .tidalScreen()
            .searchable(text: $query, prompt: "Search by name or symbol")
            .navigationTitle("Add assets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .task(id: retry) {
                markets = .loading
                do { markets = .loaded(try await settings.session.info.markets()) }
                catch { markets = .failed }
            }
        }
    }
}

private struct WatchRow: View {
    let coin: String
    let alertCount: Int
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var data: WalletDataStore
    @Environment(\.scenePhase) private var phase
    @StateObject private var chart = CoinChartModel()

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(Market.ticker(coin)).font(.headline)
                Text(alertCount == 0 ? Market.kind(coin) : alertCount == 1 ? "1 alert" : "\(alertCount) alerts")
                    .font(.caption).foregroundStyle(alertCount == 0 ? Color.secondary : Theme.mint)
            }
            .frame(minWidth: 60, alignment: .leading)
            Spacer(minLength: 4)
            if let bars = chart.candles.value, !bars.isEmpty {
                CoinChart(candles: bars, style: .line, chrome: .backdrop)
                    .frame(maxWidth: 100).frame(height: 32)
            } else if case .failed = chart.candles {
                Text("Unavailable").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing) {
                if let price = data.liveMids[coin] ?? chart.candles.value?.last?.close {
                    Text(Format.price(price)).bold()
                    if let open = chart.candles.value?.first?.open, open > 0 {
                        Text(Format.signedPercent((price / open - 1) * 100))
                            .font(.caption).foregroundStyle(Color.directionText(isPositive: price >= open))
                    }
                } else { Text("—") }
            }.monospacedDigit().frame(minWidth: 84, alignment: .trailing)
        }
        .lineLimit(1).minimumScaleFactor(0.7).frame(minHeight: 46)
        .task(id: phase) {
            let request = CoinChartModel.Request(coin: coin, range: .day, network: settings.network)
            while phase == .active && !Task.isCancelled {
                await chart.load(request, session: settings.session, keepingPrevious: true)
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}
