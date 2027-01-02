import SwiftUI

struct PositionRow: View {
    let position: Position
    /// Builder-deployed DEX this position lives on, or nil for the core perp DEX.
    var dex: String? = nil
    let markPrice: Double?

    private var liqDistance: Double? {
        guard let mark = markPrice else { return nil }
        return position.liquidationDistancePct(markPrice: mark)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(Market.ticker(position.coin)).font(.headline)
                if let dex { DexTag(dex: dex) }
                DirectionTag(isLong: position.isLong)
                Text(Format.leverage(Double(position.leverage.value)))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Format.signedUSD(position.unrealizedPnlValue))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.directionText(isPositive: position.unrealizedPnlValue >= 0))
                    Text(Format.percent(position.returnOnEquityValue * 100))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.directionText(isPositive: position.returnOnEquityValue >= 0))
                }
                .privacySensitive()
            }

            fieldGroup([
                ("Size", Format.size(position.absoluteSize, for: position.coin)),
                ("Entry", position.entryPrice.map { Format.price($0, for: position.coin) } ?? "—"),
                ("Mark", markPrice.map { Format.price($0, for: position.coin) } ?? "—")
            ])

            fieldGroup([
                ("Notional", Format.usd(position.notionalValue)),
                ("Funding", Format.signedUSD(position.fundingSinceOpen))
            ])

            LiquidationBar(
                coin: position.coin,
                liquidationPrice: position.liquidationPrice,
                distancePct: liqDistance
            )
        }
        .padding(.vertical, 4)
    }

    private func fieldGroup(_ fields: [(String, String)]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                ForEach(fields, id: \.0) { field($0.0, $0.1) }
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(fields, id: \.0) { pair in
                    HStack(spacing: 6) {
                        Text(pair.0).foregroundStyle(.secondary)
                        Text(pair.1).fontWeight(.medium).monospacedDigit().privacySensitive()
                    }
                }
            }
        }
        .font(.caption)
    }

    private func field(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).foregroundStyle(.secondary)
            Text(value).fontWeight(.medium).monospacedDigit().privacySensitive()
        }
    }
}

/// A position's TP/SL at a glance. A missing stop is the gap worth flagging,
/// so only that one takes the caution colour.
struct ProtectionStatusLabel: View {
    let levels: ProtectionLevels
    var coin: String = ""

    var body: some View {
        HStack(spacing: 12) {
            Text(levels.takeProfit.map { "TP \(Format.price($0, for: coin))" } ?? "No take profit")
                .foregroundStyle(.secondary)
            Text(levels.stopLoss.map { "SL \(Format.price($0, for: coin))" } ?? "No stop loss")
                .foregroundStyle(levels.stopLoss == nil ? Color.cautionText : .secondary)
        }
        .font(.caption.weight(.medium))
        .monospacedDigit()
        .privacySensitive()
    }
}

/// Marks a position as living on a builder-deployed DEX rather than Hyperliquid's
/// own perp DEX, where the same coin name may mean a different market.
struct DexTag: View {
    let dex: String
    var body: some View {
        Text(dex.uppercased())
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.secondary.opacity(Theme.badgeFillOpacity))
            .foregroundStyle(.secondary)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityLabel("On \(dex) DEX")
    }
}

struct DirectionTag: View {
    let label: String
    let isPositive: Bool

    init(label: String, isPositive: Bool) {
        self.label = label
        self.isPositive = isPositive
    }

    init(isLong: Bool) {
        self.init(label: isLong ? "LONG" : "SHORT", isPositive: isLong)
    }

    var body: some View {
        Text(label)
            .textCase(.uppercase)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.direction(isPositive: isPositive).opacity(Theme.badgeFillOpacity))
            .foregroundStyle(Color.directionText(isPositive: isPositive))
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

struct LiquidationBar: View {
    var coin: String = ""
    let liquidationPrice: Double?
    let distancePct: Double?

    private var tint: Color {
        guard let d = distancePct else { return .secondary }
        switch d {
        case ..<5: return .lossText
        case 5..<15: return .cautionText
        default: return .gainText
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "shield.lefthalf.filled")
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            if let liq = liquidationPrice {
                Text("Liq. \(Format.price(liq, for: coin))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .privacySensitive()
            } else {
                Text("No liquidation price").foregroundStyle(.secondary)
            }
            Spacer()
            if let d = distancePct {
                Text("\(Format.number(d, fractionDigits: 1))% away")
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(tint)
            }
        }
        .font(.caption)
    }
}
