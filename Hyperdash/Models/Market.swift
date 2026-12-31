import Foundation

/// A perp the watchlist can follow. `coin` is the exchange's own name, which
/// for a stock carries its DEX: "xyz:NVDA".
struct Market: Identifiable, Equatable {
    /// The one builder DEX stocks come from. Others relist the same tickers.
    static let stockDex = "xyz"

    let coin: String
    let dayVolumeUSD: Double
    var keywords: [String] = []

    var id: String { coin }

    func matches(_ query: String) -> Bool {
        query.isEmpty || ([Self.ticker(coin), Self.name(coin) ?? ""] + keywords)
            .contains { $0.localizedCaseInsensitiveContains(query) }
    }

    static func isStock(_ coin: String) -> Bool { coin.hasPrefix(stockDex + ":") }

    static func kind(_ coin: String) -> String { isStock(coin) ? "Stock" : "Crypto" }

    static func ticker(_ coin: String) -> String {
        isStock(coin) ? String(coin.dropFirst(stockDex.count + 1)) : coin
    }

    static func name(_ coin: String) -> String? { names[coin] }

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
