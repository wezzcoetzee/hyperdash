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
                        Text("Follow Hyperliquid markets without opening a position.")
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
                            Text("Perpetuals")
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
                if !store.coins.isEmpty { EditButton() }
                Button("Add assets", systemImage: "plus") { adding = true }
            }
            .sheet(isPresented: $adding) { MarketPicker(store: store) }
        }
    }

    private var active: [PriceAlert] {
        alerts.config.priceAlerts(on: settings.network).filter(\.isPending)
    }
}

private let marketNames = ["BTC": "Bitcoin", "ETH": "Ethereum", "SOL": "Solana",
                           "HYPE": "Hyperliquid", "LINK": "Chainlink", "AVAX": "Avalanche",
                           "DOGE": "Dogecoin", "BNB": "BNB", "SUI": "Sui", "XRP": "XRP"]

private struct MarketIcon: View {
    let coin: String

    var body: some View {
        let symbols = ["BTC": "₿", "ETH": "♦", "SOL": "≋", "HYPE": "∿", "LINK": "⬡"]
        let colors: [String: Color] = ["BTC": .orange, "ETH": .indigo, "SOL": .purple,
                                       "HYPE": .teal, "LINK": .blue]
        Text(symbols[coin] ?? String(coin.prefix(1)))
            .font(.system(.title3, design: .rounded).bold()).foregroundStyle(.white)
            .frame(width: 30, height: 30).background(colors[coin] ?? .gray, in: Circle())
            .accessibilityHidden(true)
    }
}

private struct MarketPicker: View {
    @ObservedObject var store: WatchlistStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var markets: Loadable<[String]> = .loading
    @State private var retry = 0

    var body: some View {
        NavigationStack {
            List {
                switch markets {
                case .loading: Text("Loading markets…").listRowBackground(Theme.surface)
                case .failed:
                    ChartRetryRow(message: "Couldn’t load markets.") { retry += 1 }
                        .listRowBackground(Theme.surface)
                case .loaded(let coins):
                    let matches = coins.filter {
                        query.isEmpty || $0.localizedCaseInsensitiveContains(query) ||
                        marketNames[$0]?.localizedCaseInsensitiveContains(query) == true
                    }
                    if matches.isEmpty { ContentUnavailableView.search(text: query).listRowBackground(Theme.surface) }
                    Section("Hyperliquid perpetuals") {
                        ForEach(matches, id: \.self) { coin in
                            Button { store.toggle(coin) } label: {
                                HStack {
                                    MarketIcon(coin: coin)
                                    Text(coin).bold().foregroundStyle(.primary)
                                    if let name = marketNames[coin] { Text(name).foregroundStyle(.secondary) }
                                    Spacer()
                                    Image(systemName: store.coins.contains(coin) ? "star.fill" : "star")
                                        .foregroundStyle(Theme.mint)
                                }
                            }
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
                do { markets = .loaded(try await settings.session.meta.tradablePerpCoins()) }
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
                Text(coin).font(.headline)
                Text(alertCount == 0 ? "Perp" : alertCount == 1 ? "1 alert" : "\(alertCount) alerts")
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
                if let price = data.liveCoreMids[coin] ?? chart.candles.value?.last?.close {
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
