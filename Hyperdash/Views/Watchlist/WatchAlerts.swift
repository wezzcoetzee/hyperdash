import SwiftUI

struct WatchAlerts: View {
    let coins: [String]
    @ObservedObject var store: WatchlistStore
    var interval: BarInterval = .hour
    var detail = false
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var alerts: AlertStore
    @State private var adding = false

    var body: some View {
        let shown = alerts.config.priceAlerts(on: settings.network).filter {
            detail ? $0.coin == coins.first : $0.isPending
        }
        if !coins.isEmpty || !shown.isEmpty {
            Section {
                if shown.isEmpty { Text("No active alerts").foregroundStyle(.secondary) }
                ForEach(shown) { alert in
                    PriceAlertRow(alert: alert)
                        .swipeActions {
                            Button("Delete", role: .destructive) { alerts.removePriceAlert(alert) }
                            if alert.triggeredAt != nil {
                                Button("Reset") { alerts.resetPriceAlert(alert) }.tint(.blue)
                            }
                        }
                }
            } header: {
                HStack {
                    Text(detail ? "Alerts" : "Active alerts").font(.headline).foregroundStyle(.primary)
                    Spacer()
                    if !coins.isEmpty {
                        Button("New alert", systemImage: "plus") { adding = true }
                    }
                }.textCase(nil)
            }
            .sheet(isPresented: $adding) {
                AddPriceAlertView(coins: coins, indicators: store.indicators, interval: interval)
            }
        }
    }
}
