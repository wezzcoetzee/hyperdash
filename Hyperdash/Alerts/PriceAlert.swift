import Foundation

struct PriceAlert: Identifiable, Codable, Equatable {
    enum Direction: String, Codable, CaseIterable, Identifiable {
        case above
        case below

        var id: String { rawValue }
        var label: String { self == .above ? "Rises to" : "Falls to" }
        var crossedLabel: String { self == .above ? "rose to" : "fell to" }
    }

    let id: UUID
    var coin: String
    var target: Double
    var direction: Direction
    /// Nil in alerts saved before the network was recorded; those are mainnet.
    var network: HyperliquidNetwork?
    var isEnabled: Bool
    /// True once price has been observed on the opposite side of the target,
    /// so an alert set at an already-satisfied price waits for a real crossing.
    var isArmed: Bool
    /// Set when the alert fires; nil means still pending.
    var triggeredAt: Date?
    var averageRule: AverageRule?
    var repeats: Bool?

    var summary: String { averageRule?.label ?? "\(direction.label) \(Format.price(target, for: coin))" }

    init(
        id: UUID = UUID(),
        coin: String,
        target: Double,
        direction: Direction,
        network: HyperliquidNetwork = .mainnet,
        isEnabled: Bool = true,
        isArmed: Bool = false,
        triggeredAt: Date? = nil
    ) {
        self.id = id
        self.coin = coin
        self.target = target
        self.direction = direction
        self.network = network
        self.isEnabled = isEnabled
        self.isArmed = isArmed
        self.triggeredAt = triggeredAt
    }

    var isPending: Bool { isEnabled && triggeredAt == nil }

    func belongs(to network: HyperliquidNetwork) -> Bool { (self.network ?? .mainnet) == network }
}

struct AlertConfig: Codable, Equatable {
    var liquidationEnabled: Bool
    var liquidationThresholdPct: Double
    var priceAlerts: [PriceAlert]

    static let `default` = AlertConfig(
        liquidationEnabled: false,
        liquidationThresholdPct: 10,
        priceAlerts: []
    )

    func priceAlerts(on network: HyperliquidNetwork) -> [PriceAlert] {
        priceAlerts.filter { $0.belongs(to: network) }
    }
}
