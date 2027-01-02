import SwiftUI
import WidgetKit
import UserNotifications

private final class AlertPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AlertPresenter()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

@main
struct HyperdashApp: App {
    @StateObject private var walletStore: WalletStore
    @StateObject private var settings: AppSettings
    @StateObject private var alerts: AlertStore
    @StateObject private var expiryStore = AgentKeyExpiryStore()
    @StateObject private var walletData: WalletDataStore
    @StateObject private var dashboardModel: DashboardViewModel
    @StateObject private var lock: AppLock
    @Environment(\.scenePhase) private var scenePhase

    init() {
        UNUserNotificationCenter.current().delegate = AlertPresenter.shared
        let settings = AppSettings()
        let walletStore = WalletStore(iCloudSyncEnabled: settings.iCloudSyncEnabled)
        let walletData = WalletDataStore(cache: DashboardCache())
        let dashboardModel = DashboardViewModel()
        if !settings.biometricLockEnabled {
            walletData.restore(wallets: walletStore.wallets, network: settings.network)
            dashboardModel.update(wallets: walletStore.wallets, data: walletData.data)
        } else {
            walletData.preload(wallets: walletStore.wallets, network: settings.network)
        }
        let lock = AppLock(onUnlock: {
            walletData.restore(wallets: walletStore.wallets, network: settings.network)
            dashboardModel.update(wallets: walletStore.wallets, data: walletData.data)
        })
        _settings = StateObject(wrappedValue: settings)
        _walletStore = StateObject(wrappedValue: walletStore)
        _alerts = StateObject(wrappedValue: AlertStore())
        _walletData = StateObject(wrappedValue: walletData)
        _dashboardModel = StateObject(wrappedValue: dashboardModel)
        _lock = StateObject(wrappedValue: lock)

        // Registration must happen before launch completes. Read wallets/session
        // on the main actor at each wake so the runner always uses current state.
        AlertScheduler.register {
            let wallets = await MainActor.run { walletStore.wallets }
            let session = await MainActor.run { settings.session }
            return AlertRunner(session: session, wallets: wallets)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(walletStore)
                .environmentObject(settings)
                .environmentObject(alerts)
                .environmentObject(expiryStore)
                .environmentObject(walletData)
                .environmentObject(dashboardModel)
                .environmentObject(lock)
                .preferredColorScheme(settings.appearance.colorScheme)
                .onChange(of: scenePhase) { _, phase in
                    lock.handleScenePhase(phase)
                    handleScenePhase(phase)
                }
                .onChange(of: settings.iCloudSyncEnabled) { _, enabled in
                    walletStore.setiCloudSyncEnabled(enabled)
                }
                .onChange(of: isUnlocked) { _, unlocked in
                    if unlocked {
                        walletData.restore(wallets: walletStore.wallets, network: settings.network)
                        dashboardModel.update(wallets: walletStore.wallets, data: walletData.data)
                    }
                }
                .onChange(of: settings.network) { _, network in
                    if isUnlocked {
                        walletData.restore(wallets: walletStore.wallets, network: network)
                        dashboardModel.update(wallets: walletStore.wallets, data: walletData.data)
                    }
                }
                .onReceive(walletData.$data) { data in
                    dashboardModel.update(wallets: walletStore.wallets, data: data)
                }
                .onChange(of: walletStore.wallets) { _, wallets in
                    walletData.syncWallets(wallets)
                    dashboardModel.update(wallets: wallets, data: walletData.data)
                }
                .task(id: autoRefreshKey) { await autoRefresh() }
                .task(id: autoRefreshKey) {
                    guard canSyncLive else { return }
                    // Defer the first alert poll so initial wallet fetches get full bandwidth.
                    try? await Task.sleep(for: .seconds(2))
                    while !Task.isCancelled {
                        await AlertRunner(session: settings.session, wallets: walletStore.wallets).run(store: alerts)
                        try? await Task.sleep(for: .seconds(30))
                    }
                }
                .task(id: liveMidsKey) { await followLiveMids() }
                .onChange(of: widgetFeed, initial: true) { _, feed in
                    if feed.publish() { WidgetCenter.shared.reloadAllTimelines() }
                }
                // Widgets only re-read the flag on reload, so push it now.
                .onChange(of: settings.privacyMode) { WidgetCenter.shared.reloadAllTimelines() }
        }
    }

    private var isUnlocked: Bool {
        !settings.biometricLockEnabled || lock.isUnlocked
    }

    /// Start syncing as soon as unlocked (including during the Face ID dismissal
    /// `.inactive` transition), while never polling in the background or locked.
    private var canSyncLive: Bool {
        scenePhase != .background && isUnlocked
    }

    /// Restarts the refresh loop when the app activates/unlocks, the network
    /// switches, or wallets are added or removed. Sorted so reordering doesn't
    /// restart it.
    private var autoRefreshKey: String {
        "\(canSyncLive)-\(settings.network.rawValue)-\(walletStore.wallets.map(\.id.uuidString).sorted().joined())"
    }

    /// What the widget fetches on its own, mirrored into the App Group.
    private var widgetFeed: WidgetFeed {
        WidgetFeed(addresses: walletStore.wallets.map(\.address), network: settings.network)
    }

    /// Refreshes every wallet now and every 30s after, only while the scene is
    /// active and unlocked. Leaving the foreground or locking cancels the loop.
    private func autoRefresh() async {
        guard canSyncLive else { return }
        while !Task.isCancelled {
            await walletData.load(wallets: walletStore.wallets, session: settings.session)
            try? await Task.sleep(for: .seconds(30))
        }
    }

    /// Restarts the live feed when the app activates/unlocks or the network switches.
    private var liveMidsKey: String { "\(canSyncLive)-\(settings.network.rawValue)" }

    /// Reprices cached wallets from the live mids feed while the scene is
    /// active and unlocked. The feed keeps only its newest update, so sleeping
    /// after each apply caps repaints at one per second without dropping the
    /// latest prices.
    private func followLiveMids() async {
        guard canSyncLive else { return }
        let network = settings.network
        let runner = AlertRunner(session: settings.session, wallets: [])
        for await mids in MidsFeed.stream(network: network) {
            guard !Task.isCancelled, settings.network == network else { return }
            walletData.apply(coreMids: mids, network: network)
            await runner.checkLiveMids(mids, store: alerts)
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            alerts.reload()
        case .background:
            AlertScheduler.schedule()
        default:
            break
        }
    }
}
