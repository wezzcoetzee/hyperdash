import Foundation
import UserNotifications

struct AlertRunner {
    let session: HyperliquidSession
    let wallets: [Wallet]
    var defaults: UserDefaults = .standard
    var notifier: NotificationDelivering = UNUserNotificationCenter.current()

    @MainActor
    func checkLiveMids(_ mids: [String: Double], store: AlertStore) async {
        guard store.config.priceAlerts.contains(where: {
            $0.isPending && $0.averageRule == nil && $0.belongs(to: session.network)
        }) else { return }
        var config = store.config
        config.liquidationEnabled = false
        let output = AlertEvaluator.evaluate(.init(network: session.network, marks: mids,
                                                   positions: [], config: config, firedLiquidations: []))
        guard output.priceAlerts != config.priceAlerts else { return }
        store.config.priceAlerts = output.priceAlerts
        await deliver(output.events)
    }

    @MainActor
    func run(store: AlertStore? = nil) async {
        let config = AlertPersistence.load(from: defaults)
        let pending = config.priceAlerts(on: session.network).filter(\.isPending)
        guard config.liquidationEnabled || !pending.isEmpty else { return }

        do {
            let now = Date()
            let needsMids = config.liquidationEnabled || pending.contains { $0.averageRule == nil }
            var marks = needsMids ? try await session.info.allMids() : [:]
            if pending.contains(where: { $0.averageRule == nil && Market.isStock($0.coin) }),
               let stocks = try? await session.info.allMids(dex: Market.stockDex) {
                marks.merge(stocks) { core, _ in core }
            }
            let candles = await loadCandles(for: pending, now: now)
            var positions: [AlertEvaluator.Position] = []
            if config.liquidationEnabled {
                for wallet in wallets {
                    guard let state = try? await session.info.perpsState(address: wallet.address) else { continue }
                    positions += state.openPositions.map {
                        AlertEvaluator.Position(
                            walletName: wallet.name,
                            coin: $0.coin,
                            liquidationPrice: $0.liquidationPrice,
                            isLong: $0.isLong
                        )
                    }
                }
            }

            // A sheet or another wake may have changed the rules during the fetch.
            guard !Task.isCancelled, AlertPersistence.load(from: defaults) == config else { return }
            let output = AlertEvaluator.evaluate(.init(
                network: session.network,
                marks: marks,
                positions: positions,
                config: config,
                firedLiquidations: AlertPersistence.loadFired(for: session.network, from: defaults),
                now: now, candles: candles
            ))

            var updated = config
            updated.priceAlerts = output.priceAlerts
            if updated != config {
                AlertPersistence.save(updated, to: defaults)
                store?.reload()
            }
            AlertPersistence.saveFired(output.firedLiquidations, for: session.network, to: defaults)

            await deliver(output.events)
        } catch {
            // Best-effort: a failed refresh just means we try again next wake.
        }
    }

    private func loadCandles(for pending: [PriceAlert], now: Date) async -> [CandleKey: [Candle]] {
        var starts: [CandleKey: Date] = [:]
        for alert in pending {
            guard let rule = alert.averageRule else { continue }
            let seconds = rule.interval.seconds
            let boundary = floor(now.timeIntervalSince1970 / seconds) * seconds
            guard rule.checkedThrough.timeIntervalSince1970 < boundary - 0.001 else { continue }
            let key = CandleKey(coin: alert.coin, interval: rule.interval)
            let start = rule.checkedThrough.addingTimeInterval(-seconds * Double(rule.average.warmup + 2))
            starts[key] = min(starts[key] ?? start, start)
        }
        var candles: [CandleKey: [Candle]] = [:]
        for (key, start) in starts {
            guard !Task.isCancelled else { break }
            candles[key] = try? await session.info.candles(coin: key.coin, interval: key.interval,
                                                          from: start, to: now)
        }
        return candles
    }

    private func deliver(_ events: [AlertEvaluator.Event]) async {
        for event in events {
            await notifier.deliver(id: event.id, title: event.title, body: event.body)
        }
    }
}

protocol NotificationDelivering {
    func deliver(id: String, title: String, body: String) async
}

extension UNUserNotificationCenter: NotificationDelivering {
    func deliver(id: String, title: String, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        try? await add(request)
    }
}
