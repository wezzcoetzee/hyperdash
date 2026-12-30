import Foundation

struct CandleKey: Hashable {
    let coin: String
    let interval: BarInterval
}

struct AverageRule: Codable, Equatable {
    enum Condition: String, Codable, CaseIterable {
        case touch = "Touches", above = "Crosses above", below = "Crosses below"
    }
    let average: MovingAverage
    let interval: BarInterval
    let condition: Condition
    var checkedThrough = Date()

    var label: String { "\(condition.rawValue) \(average.id) · \(interval.rawValue)" }

    // Replay missed closes in order, coalescing multiple hits into one notification.
    mutating func check(_ candles: [Candle], now: Date) -> Candle? {
        let values = average.values(candles)
        var hit: Candle?
        for i in candles.indices.dropFirst() {
            let bar = candles[i], previous = candles[i - 1]
            guard bar.closeTime > checkedThrough, bar.closeTime <= now,
                  let prior = values[i - 1], let current = values[i] else { continue }
            let fullBar = bar.openTime >= checkedThrough
            checkedThrough = bar.closeTime
            guard bar.openTime.timeIntervalSince(previous.openTime) == interval.seconds else { continue }
            let matches: Bool
            switch condition {
            case .touch:
                // A wick before the user created the rule is not a new touch.
                matches = fullBar && bar.low <= prior && bar.high >= prior
            case .above: matches = previous.close <= prior && bar.close > current
            case .below: matches = previous.close >= prior && bar.close < current
            }
            if matches { hit = bar }
        }
        return hit
    }
}
