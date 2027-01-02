import Foundation

/// Hyperliquid perpetual funding settles every hour on the UTC hour.
enum FundingSchedule {
    static let intervalSeconds: TimeInterval = 3600

    static func nextPayment(after now: Date = Date()) -> Date {
        let nextHour = floor(now.timeIntervalSince1970 / intervalSeconds) + 1
        return Date(timeIntervalSince1970: nextHour * intervalSeconds)
    }

    static func countdown(from now: Date = Date()) -> String {
        let remaining = max(0, nextPayment(after: now).timeIntervalSince(now))
        let roundedSeconds = Int(remaining.rounded())
        if roundedSeconds >= Int(intervalSeconds) { return "1h" }
        if roundedSeconds >= 60 { return "\(roundedSeconds / 60)m" }
        return "<1m"
    }

    static func nextPaymentLabel(from now: Date = Date()) -> String {
        "Next payment in \(countdown(from: now))"
    }
}

/// Which side pays hourly funding on Hyperliquid: positive means longs pay shorts.
enum FundingDirection: Equatable {
    case longsPay
    case shortsPay
    case neutral

    init(hourlyRate: Double) {
        if hourlyRate > 0 { self = .longsPay }
        else if hourlyRate < 0 { self = .shortsPay }
        else { self = .neutral }
    }

    var label: String {
        switch self {
        case .longsPay: return "Longs pay shorts"
        case .shortsPay: return "Shorts pay longs"
        case .neutral: return "Balanced (0%)"
        }
    }
}

/// One hourly settled rate from `/info` `fundingHistory`.
struct FundingRatePoint: Decodable, Equatable, Identifiable {
    let time: Date
    let coin: String
    /// Hourly funding rate as a fraction (e.g. 0.0000125 is +0.00125%).
    let rate: Double
    let premium: Double?

    var id: Date { time }
}

extension FundingRatePoint {
    private enum CodingKeys: String, CodingKey { case time, coin, fundingRate, premium }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        time = Date(timeIntervalSince1970: try c.decode(Double.self, forKey: .time) / 1000)
        coin = try c.decode(String.self, forKey: .coin)
        let rawRate = try c.decode(String.self, forKey: .fundingRate)
        guard let parsed = Double(rawRate), parsed.isFinite else {
            throw DecodingError.dataCorruptedError(
                forKey: .fundingRate, in: c, debugDescription: "Not a funding rate: \(rawRate)"
            )
        }
        rate = parsed
        premium = try c.decodeIfPresent(String.self, forKey: .premium).flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil }
    }
}

enum FundingHistoryRange: String, CaseIterable, Identifiable {
    case day
    case week
    case month

    var id: String { rawValue }

    var label: String {
        switch self {
        case .day: return "24H"
        case .week: return "7D"
        case .month: return "30D"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .day: return "24 hours"
        case .week: return "7 days"
        case .month: return "30 days"
        }
    }

    var duration: TimeInterval {
        switch self {
        case .day: return 24 * 3600
        case .week: return 7 * 24 * 3600
        case .month: return 30 * 24 * 3600
        }
    }
}

struct FundingHistorySummary: Equatable {
    let points: [FundingRatePoint]
    let averageRate: Double
    let high: FundingRatePoint
    let low: FundingRatePoint

    init?(points: [FundingRatePoint]) {
        guard !points.isEmpty else { return nil }
        let sorted = points.sorted { $0.time < $1.time }
        self.points = sorted
        self.averageRate = sorted.reduce(0) { $0 + $1.rate } / Double(sorted.count)
        self.high = sorted.max { $0.rate < $1.rate }!
        self.low = sorted.min { $0.rate < $1.rate }!
    }
}
