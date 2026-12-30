import SwiftUI

struct SpotBalanceRow: View {
    let balance: SpotBalance
    let usdValue: Double?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(balance.coin).font(.headline)
                Text("\(Format.number(balance.totalValue, fractionDigits: 4))\(balance.holdValue > 0 ? " · \(Format.number(balance.holdValue, fractionDigits: 4)) on hold" : "")")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .privacySensitive()
            }
            Spacer()
            if let usdValue {
                Text(Format.usd(usdValue))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .privacySensitive()
            }
        }
        .padding(.vertical, 2)
    }
}

struct OpenOrderRow: View {
    let order: OpenOrder
    var walletName: String?
    var watchOnly = false
    var stale = false

    private var subtitle: String {
        var parts = [walletName].compactMap { $0 }
        if watchOnly { parts.append("Watch only") }
        if order.reduceOnly == true { parts.append("Reduce only") }
        if stale { parts.append("Stale") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let level = order.protectionLevel
        let price = level?.price ?? order.limitPrice
        let number: FloatingPointFormatStyle<Double> = .number.precision(.fractionLength(0...8))

        HStack {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(order.coin).font(.headline)
                    Text(order.sideLabel)
                        .font(.caption.bold())
                        .foregroundStyle(Color.directionText(isPositive: order.isBuy))
                    Text(order.typeLabel).font(.caption).foregroundStyle(.secondary)
                }
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(stale ? Color.cautionText : Color.secondary)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                Text("$\(price.formatted(number))").font(.subheadline.weight(.semibold))
                Text("\(order.size.formatted(number)) \(order.coin)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
            .privacySensitive()
        }
        .padding(.vertical, 2)
    }
}
