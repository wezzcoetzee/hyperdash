import XCTest
@testable import Hyperdash

final class WatchlistTests: XCTestCase {
    private func bars(_ prices: [Double]) -> [Candle] {
        prices.enumerated().map { i, price in
            let start = Date(timeIntervalSince1970: Double(i) * 3600)
            return Candle(openTime: start, closeTime: start.addingTimeInterval(3599.999), open: price,
                          high: price + 1, low: price - 1, close: price, volume: 1)
        }
    }

    func testAveragesWaitForFullWindowAndSeedEMAWithSimpleMean() {
        let input = bars([1, 2, 3, 9, 5])
        XCTAssertEqual(MovingAverage(kind: .simple, period: 3).values(input), [nil, nil, 2, 14.0 / 3, 17.0 / 3])
        XCTAssertEqual(MovingAverage(kind: .exponential, period: 3).values(input), [nil, nil, 2, 5.5, 5.25])
    }

    func testCrossReplaysMissedClosesButNotOpenOrAlreadyCheckedBars() {
        let input = bars([12, 10, 14, 9, 15])
        var rule = AverageRule(average: .init(kind: .simple, period: 2), interval: .hour,
                               condition: .above, checkedThrough: input[1].closeTime)
        XCTAssertNil(rule.check(input, now: input[2].openTime))
        XCTAssertEqual(rule.check(input, now: input[3].closeTime), input[2])
        XCTAssertNil(rule.check(input, now: input[3].closeTime))
        XCTAssertEqual(rule.check(input, now: input[4].closeTime), input[4])
    }

    func testTouchIncludesWickAtPriorAverageButNotBeforeCreation() {
        let input = bars([10, 10, 11])
        var rule = AverageRule(average: .init(kind: .exponential, period: 2), interval: .hour,
                               condition: .touch, checkedThrough: input[2].openTime)
        var late = rule
        late.checkedThrough.addTimeInterval(5)
        XCTAssertEqual(rule.check(input, now: .distantFuture), input[2])
        XCTAssertNil(late.check(input, now: .distantFuture))
    }

    func testAverageRuleUsesOwnIntervalAndNetworkWithoutNeedingAMid() throws {
        let input = bars([10, 10, 8])
        var alert = PriceAlert(coin: "SOL", target: 0, direction: .above)
        alert.averageRule = AverageRule(average: .init(kind: .simple, period: 2), interval: .hour,
                                        condition: .below, checkedThrough: input[1].closeTime)
        var config = AlertConfig.default
        config.priceAlerts = [alert]
        config = try JSONDecoder().decode(AlertConfig.self, from: JSONEncoder().encode(config))
        var request = AlertEvaluator.Input(network: .testnet, marks: [:], positions: [], config: config,
                                           firedLiquidations: [], candles: [.init(coin: "SOL", interval: .hour): input])
        XCTAssertTrue(AlertEvaluator.evaluate(request).events.isEmpty)
        request.network = .mainnet
        let output = AlertEvaluator.evaluate(request)
        XCTAssertEqual(output.events.count, 1)
        XCTAssertEqual(output.priceAlerts.first?.triggeredAt, input.last?.closeTime)
        request.config.priceAlerts = output.priceAlerts
        XCTAssertTrue(AlertEvaluator.evaluate(request).events.isEmpty)
    }

    func testRepeatingTargetMustRearm() {
        var alert = PriceAlert(coin: "BTC", target: 10, direction: .above, isArmed: true)
        alert.repeats = true
        var config = AlertConfig.default
        config.priceAlerts = [alert]
        let counts = [10.0, 11, 9, 10].map { price in
            let result = AlertEvaluator.evaluate(.init(marks: ["BTC": price], positions: [], config: config,
                                                       firedLiquidations: []))
            config.priceAlerts = result.priceAlerts
            return result.events.count
        }
        XCTAssertEqual(counts, [1, 0, 0, 1])
    }

    func testUnwatchingPreservesIndicatorsAndNetworksStaySeparate() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let list = WatchlistStore(network: .mainnet, defaults: defaults)
        list.toggle("SOL")
        list.toggle("BTC")
        list.indicators["SOL"] = [Indicator(average: MovingAverage.presets[0], visible: false)]
        list.toggle("SOL")
        let restored = WatchlistStore(network: .mainnet, defaults: defaults)
        XCTAssertEqual(restored.coins, ["BTC"])
        XCTAssertEqual(restored.indicators["SOL"]?.first?.visible, false)
        let other = WatchlistStore(network: .testnet, defaults: defaults)
        XCTAssertTrue(other.coins.isEmpty)
        XCTAssertTrue(other.indicators.isEmpty)
    }
}

private actor WatchNotifications: NotificationDelivering {
    private(set) var ids: [String] = []
    private(set) var titles: [String] = []
    func deliver(id: String, title: String, body: String) async {
        ids.append(id)
        titles.append(title)
    }
}

extension WatchlistTests {
    @MainActor
    func testLivePriceCrossPersistsWithoutDisturbingOtherRules() async {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AlertStore(defaults: defaults)
        store.config.liquidationEnabled = true
        store.addPriceAlert(PriceAlert(coin: "SOL", target: 10, direction: .above))
        let other = PriceAlert(coin: "SOL", target: 10, direction: .above, network: .testnet)
        store.addPriceAlert(other)
        let notifications = WatchNotifications()
        let session = HyperliquidSession(network: .mainnet, transport: FixtureTransport(infoFixtures: [:]))
        let runner = AlertRunner(session: session, wallets: [], defaults: defaults, notifier: notifications)
        for mid in [9.0, 10, 12] { await runner.checkLiveMids(["SOL": mid], store: store) }
        let ids = await notifications.ids
        XCTAssertEqual(ids.count, 1)
        let saved = AlertPersistence.load(from: defaults)
        XCTAssertTrue(saved.liquidationEnabled)
        XCTAssertFalse(saved.priceAlerts[0].isPending)
        XCTAssertEqual(saved.priceAlerts[1], other)
    }

    @MainActor
    func testRunnerProcessesCandlesWithoutWalletAndDoesNotReplayOnNextWake() async {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AlertStore(defaults: defaults)
        var alert = PriceAlert(coin: "SOL", target: 0, direction: .above)
        alert.repeats = true
        alert.averageRule = AverageRule(average: .init(kind: .simple, period: 2), interval: .hour,
                                        condition: .above, checkedThrough: Date(timeIntervalSince1970: 7200))
        store.addPriceAlert(alert)
        let snapshot = #"""
        [{"t":7200000,"T":10799999,"o":"10","h":"12","l":"10","c":"12","v":"1"},
         {"t":0,"T":3599999,"o":"10","h":"10","l":"10","c":"10","v":"1"},
         {"t":3600000,"T":7199999,"o":"10","h":"10","l":"10","c":"10","v":"1"}]
        """#
        let transport = FixtureTransport(infoFixtures: ["candleSnapshot": snapshot])
        let notifications = WatchNotifications()
        let runner = AlertRunner(session: HyperliquidSession(network: .mainnet, transport: transport),
                                 wallets: [], defaults: defaults, notifier: notifications)
        await runner.run(store: store)
        await runner.run(store: store)
        let ids = await notifications.ids
        XCTAssertEqual(ids.count, 1)
        XCTAssertEqual(store.config.priceAlerts[0].averageRule?.checkedThrough, Date(timeIntervalSince1970: 10799.999))
        XCTAssertTrue(store.config.priceAlerts[0].isPending)
    }

    func testMarketsMixTradableStocksWithCryptoAlphabeticallyByTicker() async throws {
        let session = HyperliquidSession(network: .mainnet, transport: FixtureTransport(infoFixtures: [
            "metaAndAssetCtxs": #"""
            [{"universe": [{"name": "SOL"}, {"name": "OLD", "isDelisted": true}, {"name": "BTC"}, {"name": "kPEPE"}]},
             [{}, {}, {}, {}]]
            """#,
            "metaAndAssetCtxs:xyz": #"""
            [{"universe": [{"name": "xyz:GOLD"}, {"name": "xyz:NVDA"}, {"name": "xyz:SNAP", "isDelisted": true}]},
             [{}, {}, {}]]
            """#,
            "perpConciseAnnotations": #"""
            [["xyz:GOLD", {"category": "commodities"}], ["xyz:SNAP", {"category": "stocks"}],
             ["xyz:NVDA", {"category": "stocks", "displayName": "NVDA", "keywords": ["semis"]}]]
            """#
        ]))
        let markets = try await session.info.markets()
        XCTAssertEqual(markets.map(\.coin), ["BTC", "xyz:NVDA", "kPEPE", "SOL"])
        XCTAssertEqual(markets.filter { $0.matches("semi") }.map(\.coin), ["xyz:NVDA"])
        XCTAssertEqual(markets.filter { $0.matches("pepe") }.map(\.coin), ["kPEPE"])
        XCTAssertEqual(markets.filter { $0.matches("kPEPE") }.map(\.coin), ["kPEPE"])
        XCTAssertTrue(markets.filter { $0.matches("xyz") }.isEmpty)
    }

    func testThousandTokenPerpsNormalizeOnlyVerifiedContractsAndRoundTripUnits() {
        XCTAssertEqual(Market.ticker("kPEPE"), "PEPE")
        XCTAssertEqual(Market.name("kPEPE"), "Pepe")
        XCTAssertEqual(Market.ticker("kBONK"), "BONK")
        XCTAssertEqual(Market.ticker("kSHIB"), "SHIB")
        XCTAssertEqual(Format.price(0.00346, for: "kPEPE"), "$0.0₅346")
        XCTAssertEqual(Market.displaySize(100, for: "kPEPE"), 100_000, accuracy: 1e-9)

        let display = Market.displayPrice(0.00346, for: "kPEPE")
        XCTAssertEqual(display, 0.00000346, accuracy: 1e-12)
        XCTAssertEqual(Market.rawPrice(display, for: "kPEPE"), 0.00346, accuracy: 1e-12)
        let editable = Format.editablePrice(display)
        XCTAssertEqual(editable, "0.00000346")
        XCTAssertEqual(Market.rawPrice(Double(editable)!, for: "kPEPE"), 0.00346, accuracy: 1e-12)

        // Unverified k-prefixed symbols and non-perps must not be scaled or stripped.
        XCTAssertEqual(Market.ticker("KAS"), "KAS")
        XCTAssertEqual(Market.ticker("kUNKNOWN"), "kUNKNOWN")
        XCTAssertEqual(Market.unitScale(for: "kUNKNOWN"), 1)
        XCTAssertEqual(Market.unitScale(for: "PURR/USDC"), 1)
        XCTAssertEqual(Format.price(0.00346, for: "kUNKNOWN"), "$0.00346")

        XCTAssertEqual(Market.canonicalCoin(for: "pepe"), "kPEPE")
        XCTAssertEqual(Market.canonicalCoin(for: "KPEPE"), "kPEPE")
        XCTAssertEqual(Market.canonicalCoin(for: "kas"), "KAS")
        XCTAssertEqual(Market.canonicalCoin(for: "xyz:nvda"), "xyz:NVDA")

        XCTAssertTrue(Market.isPerp("BTC"))
        XCTAssertTrue(Market.isPerp("kPEPE"))
        XCTAssertTrue(Market.isPerp("xyz:NVDA"))
        XCTAssertFalse(Market.isPerp("PURR/USDC"))
        XCTAssertFalse(Market.isPerp("@1"))
    }

    func testShowFundingRatesDefaultsOffAndPersists() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let initial = AppSettings(defaults: defaults, shared: defaults)
        XCTAssertFalse(initial.showFundingRates)

        initial.showFundingRates = true
        let reloaded = AppSettings(defaults: defaults, shared: defaults)
        XCTAssertTrue(reloaded.showFundingRates)
    }

    func testHourlyFundingRatesCombineCoreAndStocksAndSkipMissingOrNonPerps() async throws {
        let session = HyperliquidSession(network: .mainnet, transport: FixtureTransport(infoFixtures: [
            "metaAndAssetCtxs": #"""
            [
              {"universe": [{"name": "BTC"}, {"name": "kPEPE"}, {"name": "NOFUND"}, {"name": "OLD", "isDelisted": true}]},
              [{"funding": "0.0000125"}, {"funding": "-0.000021"}, {}, {"funding": "0.0001"}]
            ]
            """#,
            "metaAndAssetCtxs:xyz": #"""
            [
              {"universe": [{"name": "xyz:NVDA"}]},
              [{"funding": "0.000005"}]
            ]
            """#
        ]))

        let rates = try await session.info.hourlyFundingRates(for: ["BTC", "kPEPE", "xyz:NVDA", "PURR/USDC"])
        XCTAssertEqual(rates["BTC"] ?? 0, 0.0000125, accuracy: 1e-12)
        XCTAssertEqual(rates["kPEPE"] ?? 0, -0.000021, accuracy: 1e-12)
        XCTAssertEqual(rates["xyz:NVDA"] ?? 0, 0.000005, accuracy: 1e-12)
        XCTAssertNil(rates["NOFUND"])
        XCTAssertNil(rates["OLD"])

        let spotOnly = try await session.info.hourlyFundingRates(for: ["PURR/USDC", "@1"])
        XCTAssertTrue(spotOnly.isEmpty)
    }

    @MainActor
    func testRunnerPricesStockAlertsFromTheirOwnDex() async {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AlertStore(defaults: defaults)
        store.addPriceAlert(PriceAlert(coin: "xyz:NVDA", target: 140, direction: .above, isArmed: true))
        let transport = FixtureTransport(infoFixtures: [
            "allMids": #"{"BTC": "50000"}"#, "allMids:xyz": #"{"xyz:NVDA": "141"}"#
        ])
        let notifications = WatchNotifications()
        await AlertRunner(session: HyperliquidSession(network: .mainnet, transport: transport),
                          wallets: [], defaults: defaults, notifier: notifications).run(store: store)
        let titles = await notifications.titles
        XCTAssertEqual(titles, ["NVDA price alert"])
    }
}
