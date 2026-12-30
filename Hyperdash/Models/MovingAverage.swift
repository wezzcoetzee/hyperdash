import Foundation

enum BarInterval: String, Codable, CaseIterable {
    case quarterHour = "15m", hour = "1h", fourHours = "4h", day = "1d"

    var seconds: TimeInterval {
        switch self {
        case .quarterHour: return 900
        case .hour: return 3600
        case .fourHours: return 14400
        case .day: return 86400
        }
    }
}

struct MovingAverage: Hashable, Codable, Identifiable {
    enum Kind: String, Codable, CaseIterable { case simple = "SMA", exponential = "EMA" }
    let kind: Kind
    let period: Int
    var id: String { "\(kind.rawValue) \(period)" }
    static let presets = [MovingAverage(kind: .exponential, period: 20), MovingAverage(kind: .simple, period: 50)]
    var warmup: Int { kind == .simple ? period : 5 * period }

    // Keep indices aligned with candles. Seed the EMA with the first full SMA.
    func values(_ candles: [Candle]) -> [Double?] {
        var result = [Double?](repeating: nil, count: candles.count)
        guard period > 0, candles.count >= period else { return result }
        var sum = 0.0
        var value = 0.0
        for (i, bar) in candles.enumerated() {
            sum += bar.close
            if i >= period { sum -= candles[i - period].close }
            guard i >= period - 1 else { continue }
            if kind == .simple || i == period - 1 {
                value = sum / Double(period)
            } else {
                value += (bar.close - value) * 2 / Double(period + 1)
            }
            result[i] = value
        }
        return result
    }
}
