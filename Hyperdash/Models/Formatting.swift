import Foundation

extension String {
    /// Hyperliquid returns numeric fields as strings. This parses them locale-independently.
    var hlDouble: Double {
        Double(self) ?? 0
    }
}

enum Format {
    static func usd(_ value: Double, fractionDigits: Int = 2) -> String {
        let sign = value < 0 ? "-" : ""
        let n = abs(value)
        return "\(sign)$\(number(n, fractionDigits: fractionDigits))"
    }

    static func signedUSD(_ value: Double, fractionDigits: Int = 2) -> String {
        signed(value) { "$\(number($0, fractionDigits: fractionDigits))" }
    }

    static func signedPrice(_ value: Double) -> String {
        signed(value, price)
    }

    private static func signed(_ value: Double, _ format: (Double) -> String) -> String {
        (value >= 0 ? "+" : "-") + format(abs(value))
    }

    static func number(_ value: Double, fractionDigits: Int = 2) -> String {
        let formatter = decimalFormatter(fractionDigits: fractionDigits)
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.\(fractionDigits)f", value)
    }

    private static let formatterCache = NSCache<NSNumber, NumberFormatter>()

    private static func decimalFormatter(fractionDigits: Int) -> NumberFormatter {
        let key = NSNumber(value: fractionDigits)
        if let cached = formatterCache.object(forKey: key) { return cached }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = fractionDigits
        f.maximumFractionDigits = fractionDigits
        f.usesGroupingSeparator = true
        formatterCache.setObject(f, forKey: key)
        return f
    }

    static func percent(_ value: Double, fractionDigits: Int = 1) -> String {
        "\(number(value, fractionDigits: fractionDigits))%"
    }

    static func signedPercent(_ value: Double, fractionDigits: Int = 2) -> String {
        let sign = value >= 0 ? "+" : "-"
        return "\(sign)\(number(abs(value), fractionDigits: fractionDigits))%"
    }

    /// Hourly funding rate from Hyperliquid's fractional representation (0.0000125 -> "+0.00125%").
    static func fundingRate(_ hourlyFraction: Double, fractionDigits: Int = 5) -> String {
        guard hourlyFraction.isFinite else { return "—" }
        let pct = hourlyFraction * 100
        let zeroThreshold = pow(10.0, -Double(fractionDigits)) / 2
        if abs(pct) < zeroThreshold {
            return "\(number(0, fractionDigits: fractionDigits))%"
        }
        return signedPercent(pct, fractionDigits: fractionDigits)
    }

    static func leverage(_ value: Double) -> String {
        "\(number(value, fractionDigits: value >= 10 ? 0 : 1))x"
    }

    /// Abbreviated currency for axis labels, where "$75K" costs a third of the
    /// width of "$75,000" and reads just as fast.
    static func abbreviatedUSD(_ value: Double) -> String {
        let sign = value < 0 ? "-" : ""
        let n = abs(value)
        switch n {
        case 0..<1_000:
            return "\(sign)$\(number(n, fractionDigits: n < 10 && n != n.rounded() ? 2 : 0))"
        case 1_000..<1_000_000:
            return "\(sign)$\(number(n / 1_000, fractionDigits: n < 10_000 ? 1 : 0))K"
        case 1_000_000..<1_000_000_000:
            return "\(sign)$\(number(n / 1_000_000, fractionDigits: n < 10_000_000 ? 1 : 0))M"
        default:
            return "\(sign)$\(number(n / 1_000_000_000, fractionDigits: 1))B"
        }
    }

    /// Compact price formatting that keeps precision for low-priced assets and
    /// compresses 4+ leading zeros into subscript notation ("$0.0₅346").
    static func price(_ value: Double) -> String {
        guard value.isFinite else { return "$0.00" }
        let sign = value < 0 ? "-" : ""
        let n = abs(value)
        if n > 0 && n < 0.0001, let compact = compactTinyPrice(n) {
            return "\(sign)$\(compact)"
        }
        let digits: Int
        switch n {
        case 0..<0.001: digits = n == 0 ? 5 : 6
        case 0.001..<1: digits = 5
        case 1..<100: digits = 3
        default: digits = 2
        }
        return "\(sign)$\(number(n, fractionDigits: digits))"
    }

    /// Plain decimal representation for numeric text fields (no grouping, no subscripts,
    /// no scientific notation) so tiny per-token prices round-trip cleanly on a decimal pad.
    static func editablePrice(_ value: Double) -> String {
        guard value.isFinite && value > 0 else { return "" }
        let digits: Int
        switch value {
        case 100...: digits = 2
        case 1..<100: digits = 4
        default:
            let leadingZeros = max(0, -Int(floor(log10(value))) - 1)
            digits = min(leadingZeros + 5, 12)
        }
        var formatted = String(format: "%.\(digits)f", locale: posixLocale, value)
        if formatted.contains(".") {
            while formatted.last == "0" { formatted.removeLast() }
            if formatted.last == "." { formatted.removeLast() }
        }
        return formatted
    }

    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    private static let subscriptDigits: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
        "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉"
    ]

    private static func compactTinyPrice(_ value: Double) -> String? {
        let scientific = String(format: "%.3e", locale: posixLocale, value)
        let parts = scientific.split(separator: "e")
        guard parts.count == 2, let exponent = Int(parts[1]) else { return nil }
        let leadingZeros = -exponent - 1
        guard leadingZeros >= 4 else { return nil }
        var sig = String(parts[0]).replacingOccurrences(of: ".", with: "")
        while sig.count > 3 && sig.last == "0" { sig.removeLast() }
        let sub = String(String(leadingZeros).compactMap { subscriptDigits[$0] })
        return "0.0\(sub)\(sig)"
    }
}
