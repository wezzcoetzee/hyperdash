import Foundation

/// Public market data behind the watchlist and coin charts. Candles take a stock's
/// full name ("xyz:NVDA"); universe requests need its `dex`.
extension InfoService {
    func candles(coin: String, range: CandleRange, now: Date = Date()) async throws -> [Candle] {
        try await candles(coin: coin, interval: range.interval, from: now.addingTimeInterval(-range.duration), to: now)
    }

    func candles(coin: String, interval: BarInterval, from: Date, to: Date) async throws -> [Candle] {
        let request: [String: Any] = ["coin": coin, "interval": interval.rawValue,
                                      "startTime": Int(from.timeIntervalSince1970 * 1000),
                                      "endTime": Int(to.timeIntervalSince1970 * 1000)]
        let bars = try await client.info(["type": "candleSnapshot", "req": request], as: [Candle].self)
        return bars.sorted { $0.openTime < $1.openTime }
    }

    /// Core perps and stocks that can still be traded, alphabetical by ticker.
    func markets() async throws -> [Market] {
        async let core = client.info(["type": "metaAndAssetCtxs"], as: MetaAndAssetCtxs.self)
        async let builder = client.info(["type": "metaAndAssetCtxs", "dex": Market.stockDex], as: MetaAndAssetCtxs.self)
        async let annotations = client.info(["type": "perpConciseAnnotations"], as: [MarketAnnotation].self)

        // The DEX also lists commodities, FX and indices.
        let stocks = Dictionary(
            try await annotations.filter { $0.detail.category == "stocks" }.map { ($0.coin, $0.detail.keywords ?? []) },
            uniquingKeysWith: { first, _ in first }
        )
        let listed = try await builder.tradable(keywords: stocks).filter { stocks[$0.coin] != nil }
        return try await (core.tradable() + listed).sorted {
            Market.ticker($0.coin).localizedStandardCompare(Market.ticker($1.coin)) == .orderedAscending
        }
    }

    /// `nil` when the coin isn't in its DEX's universe.
    func coinStats(coin: String) async throws -> CoinStats? {
        guard Market.isPerp(coin) else { return nil }
        var body: [String: Any] = ["type": "metaAndAssetCtxs"]
        if Market.isStock(coin) { body["dex"] = Market.stockDex }
        return try await client.info(body, as: MetaAndAssetCtxs.self).stats(for: coin)
    }

    /// Hourly funding rates for the DEXes represented by `coins`. Non-perps are skipped;
    /// if both core and stock DEXes are requested and one fails, returns the other's rates.
    func hourlyFundingRates(for coins: [String]) async throws -> [String: Double] {
        let needsCore = coins.contains { Market.isPerp($0) && !Market.isStock($0) }
        let needsStocks = coins.contains { Market.isStock($0) }
        guard needsCore || needsStocks else { return [:] }

        if needsCore && needsStocks {
            async let coreResult = fetchFundingRates(dex: nil)
            async let stockResult = fetchFundingRates(dex: Market.stockDex)
            let (core, stocks) = await (coreResult, stockResult)
            var merged: [String: Double] = [:]
            var succeeded = false
            var firstError: Error?
            switch core {
            case .success(let rates):
                merged.merge(rates) { _, new in new }
                succeeded = true
            case .failure(let error):
                firstError = error
            }
            switch stocks {
            case .success(let rates):
                merged.merge(rates) { existing, _ in existing }
                succeeded = true
            case .failure(let error):
                firstError = firstError ?? error
            }
            if succeeded { return merged }
            throw firstError ?? HyperliquidError.invalidResponse
        }

        let dex = needsStocks ? Market.stockDex : nil
        return try await fetchFundingRates(dex: dex).get()
    }

    private func fetchFundingRates(dex: String?) async -> Result<[String: Double], Error> {
        var body: [String: Any] = ["type": "metaAndAssetCtxs"]
        if let dex { body["dex"] = dex }
        do {
            return .success(try await client.info(body, as: MetaAndAssetCtxs.self).hourlyFundingRates())
        } catch {
            return .failure(error)
        }
    }

    static let fundingHistoryPageSize = 500

    func fundingHistory(coin: String, range: FundingHistoryRange, now: Date = Date()) async throws -> [FundingRatePoint] {
        try await fundingHistory(coin: coin, from: now.addingTimeInterval(-range.duration), to: now)
    }

    /// Hourly settled rates from `from` through `to`, paging past the 500-entry API cap
    /// so 30-day windows (720 hourly points) stay complete.
    func fundingHistory(coin: String, from: Date, to: Date) async throws -> [FundingRatePoint] {
        guard Market.isPerp(coin) else { return [] }
        var points: [FundingRatePoint] = []
        var seen: Set<Date> = []
        var startMs = Int(from.timeIntervalSince1970 * 1000)
        let endMs = Int(to.timeIntervalSince1970 * 1000)

        while startMs <= endMs {
            let page = try await client.info(
                ["type": "fundingHistory", "coin": coin, "startTime": startMs, "endTime": endMs],
                as: [FundingRatePoint].self
            )
            for point in page where seen.insert(point.time).inserted {
                points.append(point)
            }
            guard page.count >= Self.fundingHistoryPageSize, let last = page.last else { break }
            let nextStart = Int((last.time.timeIntervalSince1970 * 1000).rounded()) + 1
            guard nextStart > startMs else { break }
            startMs = nextStart
        }
        return points.sorted { $0.time < $1.time }
    }
}
