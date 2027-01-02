import Foundation

/// A perp the watchlist can follow. `coin` is the exchange's own canonical name,
/// which for a stock carries its DEX ("xyz:NVDA") and for thousand-token contracts
/// keeps its exchange prefix ("kPEPE").
struct Market: Identifiable, Equatable {
    /// The one builder DEX stocks come from. Others relist the same tickers.
    static let stockDex = "xyz"

    /// Verified Hyperliquid 1,000-token perpetual contracts, normalized to per-token
    /// ticker and price for display while preserving canonical exchange IDs and prices.
    private static let thousandTokenPerps: [String: (ticker: String, name: String)] = [
        "kBONK": ("BONK", "Bonk"),
        "kDOGS": ("DOGS", "Dogs"),
        "kFLOKI": ("FLOKI", "Floki"),
        "kLUNC": ("LUNC", "Terra Classic"),
        "kNEIRO": ("NEIRO", "Neiro"),
        "kPEPE": ("PEPE", "Pepe"),
        "kSHIB": ("SHIB", "Shiba Inu")
    ]

    private static let canonicalByUpperInput: [String: String] = {
        var map: [String: String] = [:]
        for (canonical, info) in thousandTokenPerps {
            map[canonical.uppercased()] = canonical
            map[info.ticker.uppercased()] = canonical
        }
        return map
    }()

    let coin: String
    var keywords: [String] = []

    var id: String { coin }

    func matches(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        var fields = [Self.ticker(coin), Self.name(coin) ?? ""] + keywords
        if Self.isThousandTokenPerp(coin) { fields.append(coin) }
        return fields.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    static func isStock(_ coin: String) -> Bool { coin.hasPrefix(stockDex + ":") }

    static func isPerp(_ coin: String) -> Bool {
        !coin.isEmpty && !coin.contains("/") && !coin.hasPrefix("@")
    }

    static func isThousandTokenPerp(_ coin: String) -> Bool {
        thousandTokenPerps[coin] != nil
    }

    static func unitScale(for coin: String) -> Double {
        isThousandTokenPerp(coin) ? 1_000 : 1
    }

    static func displayPriceExtraDecimals(for coin: String) -> Int {
        isThousandTokenPerp(coin) ? 3 : 0
    }

    static func displayPrice(_ rawPrice: Double, for coin: String) -> Double {
        rawPrice / unitScale(for: coin)
    }

    static func rawPrice(_ displayPrice: Double, for coin: String) -> Double {
        displayPrice * unitScale(for: coin)
    }

    static func displaySize(_ rawSize: Double, for coin: String) -> Double {
        rawSize * unitScale(for: coin)
    }

    static func kind(_ coin: String) -> String {
        if !isPerp(coin) { return "Spot" }
        return isStock(coin) ? "Stock" : "Crypto"
    }

    static func ticker(_ coin: String) -> String {
        if isStock(coin) { return String(coin.dropFirst(stockDex.count + 1)) }
        if let normalized = thousandTokenPerps[coin] { return normalized.ticker }
        return coin
    }

    static func name(_ coin: String) -> String? {
        thousandTokenPerps[coin]?.name ?? names[coin]
    }

    /// Resolves free-text coin input (e.g. "PEPE" or "kPEPE") back to Hyperliquid's
    /// canonical coin ID without altering unknown tickers.
    static func canonicalCoin(for input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let stockPrefix = stockDex + ":"
        if trimmed.lowercased().hasPrefix(stockPrefix) {
            return stockPrefix + trimmed.dropFirst(stockPrefix.count).uppercased()
        }
        let upper = trimmed.uppercased()
        return canonicalByUpperInput[upper] ?? upper
    }

    private static let names = [
        "BTC": "Bitcoin", "ETH": "Ethereum", "SOL": "Solana", "HYPE": "Hyperliquid",
        "LINK": "Chainlink", "AVAX": "Avalanche", "DOGE": "Dogecoin", "BNB": "BNB",
        "SUI": "Sui", "XRP": "XRP",
        "xyz:AAPL": "Apple", "xyz:AMD": "AMD", "xyz:AMZN": "Amazon", "xyz:ANT": "Anthropic",
        "xyz:ARM": "Arm", "xyz:ASML": "ASML", "xyz:AVGO": "Broadcom", "xyz:BABA": "Alibaba",
        "xyz:COIN": "Coinbase", "xyz:COST": "Costco", "xyz:CRCL": "Circle", "xyz:CRWV": "CoreWeave",
        "xyz:GME": "GameStop", "xyz:GOOGL": "Alphabet", "xyz:HOOD": "Robinhood", "xyz:INTC": "Intel",
        "xyz:LLY": "Eli Lilly", "xyz:META": "Meta", "xyz:MSFT": "Microsoft", "xyz:MSTR": "Strategy",
        "xyz:MU": "Micron", "xyz:NFLX": "Netflix", "xyz:NVDA": "Nvidia", "xyz:ORCL": "Oracle",
        "xyz:PLTR": "Palantir", "xyz:RIVN": "Rivian", "xyz:SKHX": "SK Hynix", "xyz:SMSN": "Samsung",
        "xyz:SNDK": "SanDisk", "xyz:SPCX": "SpaceX", "xyz:TSLA": "Tesla", "xyz:TSM": "TSMC"
    ]
}

extension Format {
    static func price(_ rawValue: Double, for coin: String) -> String {
        price(Market.displayPrice(rawValue, for: coin))
    }

    static func signedPrice(_ rawValue: Double, for coin: String) -> String {
        signedPrice(Market.displayPrice(rawValue, for: coin))
    }

    static func size(_ rawValue: Double, for coin: String, defaultFractionDigits: Int = 4) -> String {
        let display = Market.displaySize(rawValue, for: coin)
        let digits = Market.isThousandTokenPerp(coin) && display == display.rounded() ? 0 : defaultFractionDigits
        return number(display, fractionDigits: digits)
    }
}
