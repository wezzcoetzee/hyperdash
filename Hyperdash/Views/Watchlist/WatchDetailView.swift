import SwiftUI

struct WatchDetailView: View {
    let coin: String
    @ObservedObject var store: WatchlistStore
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var data: WalletDataStore
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var range = CandleRange.day
    @State private var selectedInterval = BarInterval.hour
    @State private var style = ChartStyle.standard
    @State private var history: Loadable<[Candle]> = .loading
    @State private var scrubbed: Candle?
    @State private var editing = false
    @State private var retry = 0

    private var indicators: [Indicator] { store.indicators[coin] ?? [] }
    private var warmup: Int { indicators.filter(\.visible).map(\.average.warmup).max() ?? 0 }
    private var span: TimeInterval { range.duration }
    private var interval: BarInterval {
        intervals.contains(selectedInterval) ? selectedInterval : range.interval
    }
    private var intervals: [BarInterval] {
        BarInterval.allCases.filter { (12...1000).contains(span / $0.seconds) }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    chart
                    ChartRangePicker(selection: $range, options: CandleRange.allCases)
                    HStack {
                        Picker("Candle interval", selection: Binding(get: { interval }, set: { selectedInterval = $0 })) {
                            ForEach(intervals, id: \.self) { Text("\($0.rawValue) candles").tag($0) }
                        }
                        Spacer()
                        Picker("Style", selection: $style) {
                            ForEach([ChartStyle.line, .candles]) { Text($0.label).tag($0) }
                        }.pickerStyle(.segmented)
                    }.pickerStyle(.menu).labelsHidden()
                }
                .buttonStyle(.borderless)
                .tint(Theme.mint)
            }
            .listRowBackground(Theme.surface)
            AssetFundingSection(coin: coin)
            WatchAlerts(coins: [coin], store: store, interval: interval, detail: true)
        }
        .tidalScreen()
        .navigationTitle(Market.isPerp(coin) ? "\(Market.ticker(coin)) perp" : Market.ticker(coin)).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Remove from Watchlist", systemImage: "star.fill") {
                store.toggle(coin)
                dismiss()
            }
            NavigationLink {
                PriceAlertsView()
            } label: {
                Label("Manage alerts", systemImage: "bell")
            }
        }
        .sheet(isPresented: $editing) {
            IndicatorEditor(coin: coin, interval: interval, indicators: Binding(
                get: { indicators }, set: { store.indicators[coin] = $0 }
            ))
        }
        .task(id: "\(phase)-\(range)-\(interval)-\(warmup)-\(retry)") {
            guard phase == .active else { return }
            history = .loading
            scrubbed = nil
            while !Task.isCancelled {
                let now = Date()
                let start = now.addingTimeInterval(-span - Double(warmup) * interval.seconds)
                do {
                    let bars = try await settings.session.info.candles(coin: coin, interval: interval, from: start, to: now)
                    guard !Task.isCancelled else { return }
                    history = .loaded(bars)
                } catch {
                    if !Task.isCancelled { history = .failed }
                }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    @ViewBuilder private var chart: some View {
        switch history {
        case .loading: ChartPlaceholder().frame(height: 260)
        case .failed: ChartRetryRow { retry += 1 }
        case .loaded(let bars):
            let candles = Array(bars.suffix(Int(span / interval.seconds)))
            let overlays = lines(bars, count: candles.count)
            if let last = candles.last, let first = candles.first {
                let price = scrubbed?.close ?? data.liveMids[coin] ?? last.close
                HStack {
                    Text(Format.price(price, for: coin)).font(.largeTitle.bold()).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Spacer()
                    if let scrubbed {
                        Text(scrubbed.openTime, format: CoinChart.scrubDateFormat(for: range)).font(.caption)
                    } else if first.open > 0 {
                        VStack(alignment: .trailing) {
                            let change = Format.signedPercent((price / first.open - 1) * 100)
                            Text("\(change) · \(range == .day ? "24h" : range.label)").bold()
                            Text(Format.signedPrice(price - first.open, for: coin)).font(.caption)
                        }.foregroundStyle(Color.directionText(isPositive: price >= first.open))
                    }
                }
                HStack {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(overlays) { line in
                                Button { editing = true } label: {
                                    VStack(alignment: .leading) {
                                        Text("━ \(line.id)").bold()
                                        if let value = line.values[(scrubbed ?? last).openTime] {
                                            Text(Format.price(value, for: coin))
                                        } else { Text("Not enough data") }
                                    }.foregroundStyle(line.color)
                                }
                            }
                        }
                    }
                    Button("Indicators", systemImage: "plus") { editing = true }
                        // The list's own label style wraps the title into a tall sliver here.
                        .labelStyle(.titleAndIcon)
                        .fixedSize()
                }.font(.subheadline)
                CoinChart(candles: candles, style: style, coin: coin, overlays: overlays, scrubbed: $scrubbed)
                    .frame(height: 190)
            } else { Text("No price history yet.") }
        }
    }

    private func lines(_ bars: [Candle], count: Int) -> [CoinChart.Overlay] {
        indicators.enumerated().compactMap { index, indicator in
            guard indicator.visible else { return nil }
            let values = indicator.average.values(bars)
            var points: [Date: Double] = [:]
            for i in bars.indices.suffix(count) { points[bars[i].openTime] = values[i] }
            return CoinChart.Overlay(id: indicator.id, color: Indicator.color(index), values: points)
        }
    }
}

private extension Indicator {
    static func color(_ index: Int) -> Color {
        let palette: [Color] = [.cautionText, .purple, .blue, .pink, .teal]
        return palette[index % palette.count]
    }
}

private struct IndicatorEditor: View {
    let coin: String
    let interval: BarInterval
    @Binding var indicators: [Indicator]
    @Environment(\.dismiss) private var dismiss
    @State private var kind = MovingAverage.Kind.exponential
    @State private var period = "20"

    var body: some View {
        NavigationStack {
            Form {
                Section("On \(Market.ticker(coin)) · \(interval.rawValue) candles") {
                    ForEach($indicators) { $indicator in
                        let index = indicators.firstIndex(of: indicator) ?? 0
                        Toggle(isOn: $indicator.visible) {
                            Text("━ \(indicator.id)").foregroundStyle(Indicator.color(index))
                        }
                    }.onDelete { indicators.remove(atOffsets: $0) }
                }
                .listRowBackground(Theme.surface)
                Section {
                    Picker("Average", selection: $kind) {
                        Text("Simple").tag(MovingAverage.Kind.simple)
                        Text("Exponential").tag(MovingAverage.Kind.exponential)
                    }.pickerStyle(.segmented)
                    LabeledContent("Period") {
                        TextField("2–500", text: $period).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                    let average = MovingAverage(kind: kind, period: Int(period) ?? 0)
                    Button("Add \(average.id)") { indicators.append(Indicator(average: average)) }
                        .disabled(!(2...500).contains(average.period) || indicators.contains { $0.average == average })
                } header: { Text("Add moving average") } footer: {
                    Text("Use 2–500 candles. Hiding or removing a line won’t turn off its alerts.")
                }
                .listRowBackground(Theme.surface)
            }
            .tidalScreen()
            .navigationTitle("Indicators").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
