import Foundation

struct CoinStats: Equatable {
    let markPrice: Double
    /// Funding rate per hour as a fraction, so 0.0000125 is 0.00125%. Nil when unavailable.
    let hourlyFunding: Double?
    /// Open interest in the coin's own units.
    let openInterestCoins: Double
    let dayVolumeUSD: Double

    var openInterestUSD: Double { openInterestCoins * markPrice }
}

/// The `[meta, [ctx]]` response. A context belongs to the universe entry at
/// the same index, so lookup is by position, never by name.
struct MetaAndAssetCtxs: Decodable {
    private struct Meta: Decodable {
        let universe: [Asset]
        struct Asset: Decodable {
            let name: String
            let isDelisted: Bool?
        }
    }

    struct Context: Decodable {
        let funding: String?
        let openInterest: String?
        let dayNtlVlm: String?
        let markPx: String?
    }

    private let universe: [Meta.Asset]
    let contexts: [Context]

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        universe = try container.decode(Meta.self).universe
        contexts = try container.decode([Context].self)
    }

    func tradable(keywords: [String: [String]] = [:]) -> [Market] {
        zip(universe, contexts).filter { $0.0.isDelisted != true }.map { asset, _ in
            Market(coin: asset.name, keywords: keywords[asset.name] ?? [])
        }
    }

    func hourlyFundingRates() -> [String: Double] {
        var rates: [String: Double] = [:]
        for (asset, context) in zip(universe, contexts) where asset.isDelisted != true {
            if let raw = context.funding, let rate = Double(raw), rate.isFinite {
                rates[asset.name] = rate
            }
        }
        return rates
    }

    func stats(for coin: String) -> CoinStats? {
        guard let index = universe.firstIndex(where: { $0.name == coin }), contexts.indices.contains(index) else { return nil }
        let context = contexts[index]
        let funding = context.funding.flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil }
        return CoinStats(
            markPrice: (context.markPx ?? "").hlDouble,
            hourlyFunding: funding,
            openInterestCoins: (context.openInterest ?? "").hlDouble,
            dayVolumeUSD: (context.dayNtlVlm ?? "").hlDouble
        )
    }
}

/// One `[coin, {category, keywords}]` pair from `perpConciseAnnotations`.
struct MarketAnnotation: Decodable {
    struct Detail: Decodable {
        let category: String?
        let keywords: [String]?
    }

    let coin: String
    let detail: Detail

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        coin = try container.decode(String.self)
        detail = try container.decode(Detail.self)
    }
}
