import Foundation

/// Resolves a coin symbol to the wire fields an order needs: the numeric asset
/// id, size decimals, and the `allMids` key for a reference price.
///
/// Perp asset id = index into `meta.universe`.
/// Spot asset id = 10000 + index into `spotMeta.universe`.
struct AssetInfo {
    let assetId: Int
    let szDecimals: Int
    let isSpot: Bool
    let midKey: String
    /// Highest leverage the exchange allows. Spot never borrows, so it stays 1.
    var maxLeverage = 1
}

actor MetaService {
    private struct IndexedPerpMeta {
        let meta: PerpMeta
        let indexByCoin: [String: Int]
    }

    private struct IndexedSpotMeta {
        let usdcPairs: [String: (pair: SpotMeta.Pair, token: SpotMeta.Token)]
        let pairIndexByName: [String: Int]
    }

    private let client: HyperliquidClient
    private var perp: IndexedPerpMeta?
    private var perpTask: Task<IndexedPerpMeta, Error>?
    private var spot: IndexedSpotMeta?
    private var spotTask: Task<IndexedSpotMeta, Error>?
    private var builderDexes: [String]?
    private var builderDexesTask: Task<[String], Never>?

    init(client: HyperliquidClient) {
        self.client = client
    }

    struct PerpMeta: Decodable {
        let universe: [Asset]
        struct Asset: Decodable {
            let name: String
            let szDecimals: Int
            let maxLeverage: Int?
            let isDelisted: Bool?
        }
    }
    struct SpotMeta: Decodable {
        let tokens: [Token]
        let universe: [Pair]
        struct Token: Decodable { let name: String; let szDecimals: Int; let index: Int }
        struct Pair: Decodable { let name: String; let tokens: [Int]; let index: Int }
    }

    /// Names of the builder-deployed (HIP-3) perp DEXs, excluding the core perp
    /// DEX — it is the leading `null` in the `perpDexs` response and is
    /// addressed by the empty dex string everywhere else.
    ///
    /// A node that doesn't serve `perpDexs` means "core DEX only" rather than a
    /// failed snapshot, so an unusable response caches as an empty list.
    /// Concurrent callers share one in-flight request.
    func builderDexNames() async -> [String] {
        if let builderDexes { return builderDexes }
        if let task = builderDexesTask { return await task.value }
        let client = self.client
        let task = Task<[String], Never> {
            struct Dex: Decodable { let name: String }
            let raw = (try? await client.info(["type": "perpDexs"], as: [Dex?].self)) ?? []
            return raw.compactMap { $0?.name }.filter { !$0.isEmpty }
        }
        builderDexesTask = task
        let names = await task.value
        builderDexes = names
        builderDexesTask = nil
        return names
    }

    private func perpMeta() async throws -> IndexedPerpMeta {
        if let perp { return perp }
        if let task = perpTask { return try await task.value }
        let client = self.client
        let task = Task<IndexedPerpMeta, Error> {
            let meta = try await client.info(["type": "meta"], as: PerpMeta.self)
            let indexByCoin = Dictionary(
                meta.universe.enumerated().map { ($0.element.name, $0.offset) },
                uniquingKeysWith: { first, _ in first }
            )
            return IndexedPerpMeta(meta: meta, indexByCoin: indexByCoin)
        }
        perpTask = task
        do {
            let indexed = try await task.value
            perp = indexed
            perpTask = nil
            return indexed
        } catch {
            perpTask = nil
            throw error
        }
    }

    private func spotMeta() async throws -> IndexedSpotMeta {
        if let spot { return spot }
        if let task = spotTask { return try await task.value }
        let client = self.client
        let task = Task<IndexedSpotMeta, Error> {
            let meta = try await client.info(["type": "spotMeta"], as: SpotMeta.self)
            let tokensByIndex = Dictionary(
                meta.tokens.map { ($0.index, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            let usdcIndex = meta.tokens.first(where: { $0.name == "USDC" })?.index ?? 0
            var pairs: [String: (pair: SpotMeta.Pair, token: SpotMeta.Token)] = [:]
            var pairNames: [String: Int] = [:]
            for pair in meta.universe {
                pairNames[pair.name] = pair.index
                if pair.tokens.count == 2, pair.tokens[1] == usdcIndex,
                   let token = tokensByIndex[pair.tokens[0]],
                   pairs[token.name] == nil {
                    pairs[token.name] = (pair, token)
                }
            }
            return IndexedSpotMeta(usdcPairs: pairs, pairIndexByName: pairNames)
        }
        spotTask = task
        do {
            let indexed = try await task.value
            spot = indexed
            spotTask = nil
            return indexed
        } catch {
            spotTask = nil
            throw error
        }
    }

    func perpAsset(coin: String) async throws -> AssetInfo {
        let indexed = try await perpMeta()
        guard let index = indexed.indexByCoin[coin] else {
            throw HyperliquidError.exchange("Unknown perp asset \(coin)")
        }
        let asset = indexed.meta.universe[index]
        return AssetInfo(assetId: index, szDecimals: asset.szDecimals, isSpot: false, midKey: coin,
                         maxLeverage: asset.maxLeverage ?? 1)
    }

    /// Core-DEX perps that can still be opened, in the exchange's own order.
    func tradablePerpCoins() async throws -> [String] {
        try await perpMeta().meta.universe.filter { $0.isDelisted != true }.map(\.name)
    }

    /// Resolves the asset id for an existing open order's `coin` field, which
    /// may be a perp name ("BTC"), a spot pair name ("PURR/USDC"), or "@<index>".
    func orderAssetId(coin: String) async throws -> Int {
        if coin.hasPrefix("@"), let index = Int(coin.dropFirst()) {
            return 10000 + index
        }
        if coin.contains("/") {
            let indexed = try await spotMeta()
            if let index = indexed.pairIndexByName[coin] {
                return 10000 + index
            }
        }
        let indexed = try await perpMeta()
        if let index = indexed.indexByCoin[coin] {
            return index
        }
        throw HyperliquidError.exchange("Unknown order asset \(coin)")
    }

    func spotAssetToUSDC(coin: String) async throws -> AssetInfo {
        guard let (pair, token) = try await usdcPair(for: coin) else {
            throw HyperliquidError.exchange("No \(coin)/USDC spot market")
        }
        return AssetInfo(assetId: 10000 + pair.index, szDecimals: token.szDecimals, isSpot: true, midKey: "@\(pair.index)")
    }

    /// The `allMids` key carrying `coin`'s USDC price, or nil when the coin has
    /// no USDC market.
    func spotMidKey(coin: String) async throws -> String? {
        guard let (pair, _) = try await usdcPair(for: coin) else { return nil }
        return "@\(pair.index)"
    }

    private func usdcPair(for coin: String) async throws -> (pair: SpotMeta.Pair, token: SpotMeta.Token)? {
        try await spotMeta().usdcPairs[coin]
    }
}
