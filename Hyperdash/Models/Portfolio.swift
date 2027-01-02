import Foundation

enum PortfolioPeriod: String, CaseIterable, Identifiable {
    case day, week, month, allTime
    var id: String { rawValue }
    var apiKey: String { rawValue }
    var label: String {
        switch self {
        case .day: return "1D"
        case .week: return "1W"
        case .month: return "1M"
        case .allTime: return "All"
        }
    }
}

struct PortfolioPoint: Codable, Equatable {
    let date: Date
    let value: Double

    init(date: Date, value: Double) {
        self.date = date
        self.value = value
    }

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        let ms = try c.decode(Double.self)
        let raw = try c.decode(String.self)
        date = Date(timeIntervalSince1970: ms / 1000)
        value = raw.hlDouble
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(date.timeIntervalSince1970 * 1000)
        try c.encode(String(value))
    }
}

struct PortfolioWindow: Codable, Equatable {
    let accountValueHistory: [PortfolioPoint]
    let pnlHistory: [PortfolioPoint]
}

/// Decodes Hyperliquid's `[[periodKey, window], …]` tuple array into a keyed lookup.
struct PortfolioResponse: Codable, Equatable {
    let windows: [String: PortfolioWindow]

    init(windows: [String: PortfolioWindow]) { self.windows = windows }

    init(from decoder: Decoder) throws {
        var outer = try decoder.unkeyedContainer()
        var result: [String: PortfolioWindow] = [:]
        while !outer.isAtEnd {
            var pair = try outer.nestedUnkeyedContainer()
            let key = try pair.decode(String.self)
            let window = try pair.decode(PortfolioWindow.self)
            result[key] = window
        }
        windows = result
    }

    func encode(to encoder: Encoder) throws {
        var outer = encoder.unkeyedContainer()
        for key in windows.keys.sorted() {
            guard let window = windows[key] else { continue }
            var pair = outer.nestedUnkeyedContainer()
            try pair.encode(key)
            try pair.encode(window)
        }
    }

    func accountValueSeries(_ period: PortfolioPeriod) -> [PortfolioPoint] {
        windows[period.apiKey]?.accountValueHistory ?? []
    }

    func pnlSeries(_ period: PortfolioPeriod) -> [PortfolioPoint] {
        windows[period.apiKey]?.pnlHistory ?? []
    }
}

/// Lightweight decoder for the widget extension: only materializes the `day`
/// window and skips `week`, `month`, and `allTime` point arrays.
struct DayPortfolioResponse: Decodable {
    let portfolio: PortfolioResponse

    private struct Ignored: Decodable {}

    init(from decoder: Decoder) throws {
        var outer = try decoder.unkeyedContainer()
        var result: [String: PortfolioWindow] = [:]
        while !outer.isAtEnd {
            var pair = try outer.nestedUnkeyedContainer()
            let key = try pair.decode(String.self)
            if key == PortfolioPeriod.day.apiKey {
                result[key] = try pair.decode(PortfolioWindow.self)
            } else {
                _ = try pair.decode(Ignored.self)
            }
        }
        portfolio = PortfolioResponse(windows: result)
    }
}
