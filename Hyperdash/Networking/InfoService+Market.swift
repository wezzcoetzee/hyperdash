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

    /// `nil` when the coin isn't in the core universe.
    func coinStats(coin: String) async throws -> CoinStats? {
        try await client.info(["type": "metaAndAssetCtxs"], as: MetaAndAssetCtxs.self).stats(for: coin)
    }
}
