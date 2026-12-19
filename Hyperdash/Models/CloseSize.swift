import Foundation

/// How much of a position one close sends, already rounded the way the wire
/// rounds it, so the review shows exactly the size that will be signed. A
/// partial close rounds down to the asset's size step and can never send more
/// than the share picked; a full close sends the whole position.
struct CloseSize: Equatable {
    /// The shares the close review offers.
    static let fractions: [Double] = [0.25, 0.5, 0.75, 1]

    let fraction: Double
    /// Unsigned size of the position being closed.
    let positionSize: Double
    /// Unsigned size the order sends.
    let size: Double
    let szDecimals: Int

    /// Nil when the share rounds down to nothing on the asset's size step.
    init?(positionSize: Double, fraction: Double, szDecimals: Int) {
        let whole = abs(positionSize)
        guard fraction > 0, whole > 0 else { return nil }
        let size: Double
        if fraction >= 1 {
            size = whole
        } else {
            let step = pow(10.0, Double(szDecimals))
            // The epsilon keeps 0.3 × 10ⁿ-style products from flooring a step short.
            size = min(whole, (whole * fraction * step + 1e-9).rounded(.down) / step)
        }
        guard size > 0 else { return nil }
        self.fraction = min(fraction, 1)
        self.positionSize = whole
        self.size = size
        self.szDecimals = szDecimals
    }

    var closesWholePosition: Bool { fraction >= 1 }

    /// Position left if the order fills completely.
    var remaining: Double { closesWholePosition ? 0 : max(0, positionSize - size) }

    /// Half a size step: anything smaller is rounding noise, not a real amount.
    var tolerance: Double { 0.5 / pow(10.0, Double(szDecimals)) }

    func format(_ value: Double) -> String {
        Format.number(value, fractionDigits: szDecimals)
    }
}

/// What a close actually did, read back from the exchange's fill statuses. A
/// market close is IOC, so whatever doesn't match at once is cancelled and the
/// fill can fall short of the request. An order that matches nothing comes
/// back as an error and never reaches here, so a report without a readable
/// fill is unknown, never "not filled".
struct CloseFill: Equatable {
    enum Outcome: Equatable {
        case filled
        case partiallyFilled
        /// The exchange accepted the order but its report didn't say what filled.
        case unknown
    }

    let order: CloseSize
    /// Nil when the report didn't say.
    let filled: Double?
    /// Size-weighted across every fill; nil when unknown.
    let averagePrice: Double?

    var outcome: Outcome {
        guard let filled, filled >= order.tolerance else { return .unknown }
        return filled < order.size - order.tolerance ? .partiallyFilled : .filled
    }

    /// Nil when the outcome is unknown: the position has to be checked.
    var remainingPosition: Double? {
        outcome == .unknown ? nil : filled.map { max(0, order.positionSize - $0) }
    }

    var closedPosition: Bool { remainingPosition.map { $0 < order.tolerance } ?? false }
}

extension CloseFill {
    /// Trusts the report only when every status is a fill with a positive size
    /// and price. Empty, unrecognised, resting or malformed statuses make the
    /// outcome unknown rather than a guess.
    init(order: CloseSize, statuses: [ActionStatus]) {
        let fills = statuses.compactMap { status -> (size: Double, price: Double)? in
            guard case let .filled(_, size, price) = status, size.hlDouble > 0, price.hlDouble > 0 else { return nil }
            return (size.hlDouble, price.hlDouble)
        }
        guard !fills.isEmpty, fills.count == statuses.count else {
            self.init(order: order, filled: nil, averagePrice: nil)
            return
        }
        let filled = fills.reduce(0) { $0 + $1.size }
        self.init(order: order, filled: filled,
                  averagePrice: fills.reduce(0) { $0 + $1.size * $1.price } / filled)
    }
}
