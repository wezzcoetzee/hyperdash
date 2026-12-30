import Foundation

/// Public market data behind the coin charts. Core-DEX coins only: builder
/// DEX markets name their coins differently and need a `dex` on every request.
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

    /// `nil` when the coin isn't in the core universe.
    func coinStats(coin: String) async throws -> CoinStats? {
        try await client.info(["type": "metaAndAssetCtxs"], as: MetaAndAssetCtxs.self).stats(for: coin)
    }
}
