import Foundation
import Combine

struct Indicator: Identifiable, Codable, Equatable {
    let average: MovingAverage
    var visible = true
    var id: String { average.id }
}

final class WatchlistStore: ObservableObject {
    private let key: String
    private let defaults: UserDefaults
    @Published var coins: [String] {
        didSet { defaults.set(coins, forKey: key) }
    }
    @Published var indicators: [String: [Indicator]] {
        didSet { defaults.set(try? JSONEncoder().encode(indicators), forKey: key + ".indicators") }
    }

    init(network: HyperliquidNetwork, defaults: UserDefaults = .standard) {
        let key = "watchlist.\(network.rawValue)"
        self.key = key
        self.defaults = defaults
        coins = defaults.stringArray(forKey: key) ?? []
        let data = defaults.data(forKey: key + ".indicators") ?? Data()
        indicators = (try? JSONDecoder().decode([String: [Indicator]].self, from: data)) ?? [:]
    }

    func toggle(_ coin: String) {
        if coins.contains(coin) { coins.removeAll { $0 == coin } }
        else { coins.append(coin) }
    }
}
