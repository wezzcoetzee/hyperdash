import SwiftUI

struct RootView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var lock: AppLock

    private var isLocked: Bool {
        settings.biometricLockEnabled && !lock.isUnlocked
    }

    var body: some View {
        Group {
            if isLocked {
                LockScreen()
            } else {
                MainTabView()
            }
        }
    }
}

struct MainTabView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        TabView {
            DashboardView()
                .tabItem { Label("Dashboard", systemImage: "chart.bar") }
            WatchlistView(network: settings.network)
                .id(settings.network)
                .tabItem { Label("Watchlist", systemImage: "star") }
            WalletsListView()
                .tabItem { Label("Wallets", systemImage: "wallet.bifold") }
            OrdersView()
                .tabItem { Label("Orders", systemImage: "list.bullet.rectangle") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .tint(Theme.mint)
        .redacted(reason: settings.privacyMode ? .privacy : [])
    }
}

struct LockScreen: View {
    @EnvironmentObject private var lock: AppLock

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "lock.shield")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("Hyperdash is locked")
                .font(.title2.weight(.semibold))
            Button {
                Task { await lock.unlock() }
            } label: {
                Label("Unlock", systemImage: "faceid")
                    .frame(maxWidth: 220)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tidalScreen()
        .task { await lock.unlock() }
    }
}
