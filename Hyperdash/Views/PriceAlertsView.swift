import SwiftUI

struct PriceAlertsView: View {
    @EnvironmentObject private var alerts: AlertStore
    @EnvironmentObject private var settings: AppSettings
    @State private var adding = false

    var body: some View {
        let shown = alerts.config.priceAlerts(on: settings.network)
        return List {
            if shown.isEmpty {
                ContentUnavailableView(
                    "No price alerts",
                    systemImage: "bell",
                    description: Text("Add an alert to be notified when a coin crosses a price.")
                )
                .listRowBackground(Theme.surface)
            } else {
                ForEach(shown) { alert in
                    PriceAlertRow(alert: alert)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                alerts.removePriceAlert(alert)
                            } label: { Label("Delete", systemImage: "trash") }
                        }
                        .swipeActions(edge: .leading) {
                            if alert.triggeredAt != nil {
                                Button {
                                    alerts.resetPriceAlert(alert)
                                } label: { Label("Reset", systemImage: "arrow.clockwise") }
                                .tint(Theme.mint)
                            }
                        }
                }
                .listRowBackground(Theme.surface)
            }
        }
        .tidalScreen()
        .navigationTitle("Price Alerts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add alert", systemImage: "plus") { adding = true }
            }
        }
        .sheet(isPresented: $adding) {
            AddPriceAlertView()
        }
    }
}

struct PriceAlertRow: View {
    let alert: PriceAlert
    var showCoin = true

    private var title: String {
        guard let rule = alert.averageRule else { return alert.summary }
        return "\(rule.condition.rawValue) \(rule.average.id)"
    }

    private var source: String {
        guard let rule = alert.averageRule else { return "Price target" }
        return "\(rule.interval.rawValue) candle \(rule.condition == .touch ? "range" : "close")"
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: alert.isPending ? "bell" : "bell.slash")
                .foregroundStyle(alert.isPending ? Theme.mint : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(showCoin ? "\(Market.ticker(alert.coin)) · \(title)" : title)
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                Text("\(source) · \(alert.repeats == true ? "Repeats" : "Once")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(alert.triggeredAt != nil ? "Triggered" : alert.isEnabled ? "Active" : "Off")
                .font(.caption.weight(.medium))
                .foregroundStyle(alert.isPending ? Theme.mint : Color.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct AddPriceAlertView: View {
    @EnvironmentObject private var alerts: AlertStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @EnvironmentObject private var data: WalletDataStore
    private let coins: [String]
    private let indicators: [String: [Indicator]]
    @State private var coin: String
    @State private var direction: PriceAlert.Direction = .above
    @State private var targetText = ""
    @State private var useAverage = false
    @State private var average: MovingAverage
    @State private var interval: BarInterval
    @State private var condition = AverageRule.Condition.touch
    @State private var repeats = false
    @State private var denied = false
    @State private var saving = false

    init(coin: String = "", coins: [String] = [], indicators: [String: [Indicator]] = [:], interval: BarInterval = .hour) {
        self.coins = coin.isEmpty ? coins : [coin]
        self.indicators = indicators
        let initial = coin.isEmpty ? coins.first ?? "" : coin
        _coin = State(initialValue: initial)
        _interval = State(initialValue: interval)
        _average = State(initialValue: indicators[initial]?.first?.average ?? MovingAverage.presets[0])
    }

    private var choices: [MovingAverage] {
        let saved = indicators[coin]?.map(\.average) ?? []
        return saved + MovingAverage.presets.filter { !saved.contains($0) }
    }

    private var target: Double? {
        guard let value = Double(targetText.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")), value.isFinite, value > 0 else { return nil }
        return value
    }

    private var symbol: String {
        coins.isEmpty ? Market.canonicalCoin(for: coin) : coin.trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        NavigationStack {
            Form {
                if coins.isEmpty {
                    TextField("Coin (e.g. BTC)", text: $coin)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .listRowBackground(Theme.surface)
                } else if coins.count > 1 {
                    Picker("Market", selection: $coin) {
                        ForEach(coins, id: \.self) { Text(Market.ticker($0)).tag($0) }
                    }.onChange(of: coin) { average = choices[0] }
                    .listRowBackground(Theme.surface)
                }
                Section("Compare price with") {
                    Picker("Compare price with", selection: $useAverage) {
                        Text("Fixed price").tag(false)
                        Text("Moving average").tag(true)
                    }.pickerStyle(.segmented)
                    if useAverage {
                        Picker("Average", selection: $average) {
                            ForEach(choices) { Text($0.id).tag($0) }
                        }
                        Picker("Candle interval", selection: $interval) {
                            ForEach(BarInterval.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    }
                }
                .listRowBackground(Theme.surface)
                Section("Notify me when price") {
                    if useAverage {
                        Picker("Condition", selection: $condition) {
                            Text("Touches").tag(AverageRule.Condition.touch)
                            Text("Crosses ↑").tag(AverageRule.Condition.above)
                            Text("Crosses ↓").tag(AverageRule.Condition.below)
                        }.pickerStyle(.segmented)
                    } else {
                        Picker("Direction", selection: $direction) {
                            ForEach(PriceAlert.Direction.allCases) { Text($0.label).tag($0) }
                        }.pickerStyle(.segmented)
                        LabeledContent("Target price") {
                            TextField("$0.00", text: $targetText).keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                        }
                        if let rawPrice = data.liveMids[symbol], rawPrice > 0 {
                            let displayPrice = Market.displayPrice(rawPrice, for: symbol)
                            let delta = target.map { Format.signedPercent(($0 / displayPrice - 1) * 100) }
                            Text("Current price \(Format.price(displayPrice)) \(delta ?? "")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Picker("Repeat", selection: $repeats) {
                        Text("Once").tag(false)
                        Text("Every time").tag(true)
                    }
                }
                .listRowBackground(Theme.surface)
                Section {
                    if useAverage {
                        Text(explanation).font(.subheadline)
                    }
                    Button { Task { await add() } } label: {
                        Text("Create alert").bold().frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.mint).foregroundStyle(Theme.ocean)
                    .disabled(saving || symbol.isEmpty || (!useAverage && target == nil))
                } footer: { Text("Checks run on this device. Background alerts may arrive late or be missed.") }
                .listRowBackground(Theme.surface)
            }
            .tidalScreen()
            .navigationTitle(coins.isEmpty ? "New alert" : "\(Market.ticker(coin)) alert")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .alert("Notifications are off", isPresented: $denied) {
                Button("OK") { dismiss() }
            } message: { Text("Alert saved. Enable notifications for Hyperdash in Settings to receive it.") }
        }
    }

    private var explanation: String {
        let line = "\(average.id) (\(interval.rawValue))"
        switch condition {
        case .touch: return "Starting with the next full candle, notify me if its range includes the prior \(line) at close."
        case .above: return "Notify me when price closes above \(line) after closing at or below it."
        case .below: return "Notify me when price closes below \(line) after closing at or above it."
        }
    }

    @MainActor private func add() async {
        guard !saving else { return }
        saving = true
        let name = symbol
        let rawTarget = target.map { Market.rawPrice($0, for: name) } ?? 0
        var alert = PriceAlert(coin: name, target: rawTarget, direction: direction, network: settings.network)
        alert.repeats = repeats
        if useAverage {
            alert.averageRule = AverageRule(average: average, interval: interval, condition: condition)
        } else if let mid = data.liveMids[name] {
            alert.isArmed = direction == .above ? mid < alert.target : mid > alert.target
        }
        alerts.addPriceAlert(alert)
        if await AlertScheduler.requestAuthorization() { dismiss() }
        else { denied = true }
    }
}
