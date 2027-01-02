import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var alerts: AlertStore
    @State private var notificationsDenied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Network", selection: $settings.network) {
                        ForEach(HyperliquidNetwork.allCases) { network in
                            Text(network.displayName).tag(network)
                        }
                    }
                } header: {
                    Label("Network", systemImage: "network").foregroundStyle(Theme.mint).textCase(nil)
                } footer: {
                    Text("Testnet uses api.hyperliquid-testnet.xyz. Always verify trading on testnet first.")
                }
                .listRowBackground(Theme.surface)

                Section {
                    Picker("Appearance", selection: $settings.appearance) {
                        ForEach(AppAppearance.allCases) { appearance in
                            Text(appearance.displayName).tag(appearance)
                        }
                    }
                    NavigationLink("Dashboard layout") { DashboardLayoutView() }
                } header: {
                    Label("Appearance", systemImage: "paintbrush").foregroundStyle(Theme.mint).textCase(nil)
                }
                .listRowBackground(Theme.surface)

                Section {
                    Toggle("Show funding rates", isOn: $settings.showFundingRates)
                } header: {
                    Label("Watchlist", systemImage: "star").foregroundStyle(Theme.mint).textCase(nil)
                } footer: {
                    Text("Replaces each perpetual’s subtitle with its signed hourly funding rate and adds the next payment countdown.")
                }
                .listRowBackground(Theme.surface)

                Section {
                    Toggle("Require Face ID / passcode", isOn: $settings.biometricLockEnabled)
                    Toggle("Hide balances", isOn: $settings.privacyMode)
                } header: {
                    Label("Security", systemImage: "lock.shield").foregroundStyle(Theme.mint).textCase(nil)
                } footer: {
                    Text("Trades always require authentication. Hold the eye in Wallets to peek at hidden balances. Widgets follow this setting.")
                }
                .listRowBackground(Theme.surface)

                Section {
                    Toggle("Liquidation alerts", isOn: liquidationBinding)
                    if alerts.config.liquidationEnabled {
                        Stepper(
                            "Warn within \(Int(alerts.config.liquidationThresholdPct))%",
                            value: $alerts.config.liquidationThresholdPct,
                            in: 1...50, step: 1
                        )
                    }
                    NavigationLink {
                        PriceAlertsView()
                    } label: {
                        LabeledContent("Price alerts", value: pendingPriceAlertsLabel)
                    }
                } header: {
                    Label("Alerts", systemImage: "bell").foregroundStyle(Theme.mint).textCase(nil)
                } footer: {
                    if notificationsDenied {
                        Text("Notifications are turned off. Enable them for Hyperdash in the iOS Settings app.")
                    } else {
                        Text("Checked while active and during iOS background refresh. Alerts can be late or missed. Not a substitute for a stop order.")
                    }
                }
                .listRowBackground(Theme.surface)

                Section {
                    Toggle("Sync wallets via iCloud", isOn: $settings.iCloudSyncEnabled)
                } header: {
                    Label("iCloud", systemImage: "icloud").foregroundStyle(Theme.mint).textCase(nil)
                } footer: {
                    Text("Syncs wallet names, addresses, and agent keys across your devices using iCloud Keychain. Applies to keys saved after enabling.")
                }
                .listRowBackground(Theme.surface)

                Section("About") {
                    LabeledContent("Version", value: appVersion)
                    Link("Hyperliquid API docs",
                         destination: URL(string: "https://hyperliquid.gitbook.io/hyperliquid-docs")!)
                    Link("Create an API wallet",
                         destination: URL(string: "https://app.hyperliquid.xyz/API")!)
                }
                .listRowBackground(Theme.surface)
            }
            .tidalScreen()
            .navigationTitle("Settings")
        }
    }

    private var liquidationBinding: Binding<Bool> {
        Binding(
            get: { alerts.config.liquidationEnabled },
            set: { enabled in
                alerts.config.liquidationEnabled = enabled
                if enabled { requestAuthorization() }
            }
        )
    }

    private var pendingPriceAlertsLabel: String {
        let count = alerts.config.priceAlerts(on: settings.network).filter(\.isPending).count
        return count == 0 ? "None" : "\(count)"
    }

    private func requestAuthorization() {
        Task {
            let granted = await AlertScheduler.requestAuthorization()
            notificationsDenied = !granted
        }
    }

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }
}
