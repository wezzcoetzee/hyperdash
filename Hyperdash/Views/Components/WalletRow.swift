import SwiftUI

struct WalletRow: View {
    let wallet: Wallet
    let hasKey: Bool
    var expiry: AgentKeyExpiry?
    let data: WalletData?
    let isStale: Bool
    let liquidationThresholdPct: Double

    private var nearLiquidation: Double? {
        data?.nearestLiquidationPct.flatMap { $0 <= liquidationThresholdPct ? $0 : nil }
    }

    var body: some View {
        HStack(spacing: 10) {
            WalletAvatar(wallet: wallet)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(wallet.name).font(.headline).lineLimit(1)
                    keyIndicator
                }
                if let nearLiquidation {
                    Label("\(Format.percent(nearLiquidation)) to liq.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.cautionText)
                        .accessibilityLabel("Liquidation risk, \(Format.percent(nearLiquidation)) away")
                } else {
                    detail.font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if isStale { WalletSyncLabel(hasData: data != nil) }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 3) {
                Text(data.map { Format.usd($0.value) } ?? (isStale ? "—" : "$00,000.00"))
                    .font(.subheadline.weight(.semibold))
                DayChangeText(change: data?.dayChange, showsAmount: true)
                    .font(.caption)
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .privacySensitive()
            .redacted(reason: data == nil && !isStale ? .placeholder : [])
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var detail: some View {
        if let data, data.positionCount > 0 {
            let count = data.positionCount == 1 ? "1 position" : "\(data.positionCount) positions"
            Text(data.maxLeverage.map { "\(count) · \(Format.leverage(Double($0)))" } ?? count)
                .monospacedDigit()
        } else {
            Text(wallet.shortAddress).monospaced()
        }
    }

    @ViewBuilder
    private var keyIndicator: some View {
        if let expiry, expiry.status() != .healthy {
            AgentKeyBadge(expiry: expiry, compact: true)
        } else if hasKey {
            Image(systemName: "key.fill")
                .foregroundStyle(.secondary)
                .font(.caption)
                .accessibilityLabel("Trading enabled")
        }
    }
}

struct WalletAvatar: View {
    let wallet: Wallet

    var body: some View {
        Image(systemName: wallet.icon.rawValue)
            .font(.body.weight(.medium))
            .foregroundStyle(.tint)
            .frame(width: 34, height: 34)
            .background(Theme.mint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityHidden(true)
    }
}

struct WalletSyncLabel: View {
    let hasData: Bool

    var body: some View {
        Text(hasData ? "Last known" : "Sync failed")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.cautionText)
    }
}

struct DayChangeText: View {
    let change: DayChange?
    var showsAmount = false

    var body: some View {
        if let change {
            Text(text(change))
                .foregroundStyle(change.amount == 0 ? Color.secondary : Color.directionText(isPositive: change.isPositive))
        } else {
            Text("+0.00%").hidden().accessibilityHidden(true)
        }
    }

    private func text(_ change: DayChange) -> String {
        switch (showsAmount, change.percent) {
        case (true, let percent?): "\(Format.signedUSD(change.amount)) (\(Format.signedPercent(percent)))"
        case (false, let percent?): Format.signedPercent(percent)
        case (_, nil): Format.signedUSD(change.amount)
        }
    }
}

/// "Updated 12s ago" (or "12m old · Refreshing…" while showing saved data),
/// ticking at a coarse cadence so it never animates or repaints faster than
/// the figure can change.
struct UpdatedLabel: View {
    let date: Date?
    var isSavedRefreshing = false

    var body: some View {
        if let date {
            TimelineView(.periodic(from: .now, by: 10)) { context in
                Text(isSavedRefreshing
                     ? Self.savedRefreshingText(since: date, now: context.date)
                     : Self.text(since: date, now: context.date))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(isSavedRefreshing ? Color.cautionText : .secondary)
            }
        }
    }

    static func text(since date: Date, now: Date) -> String {
        guard let age = ageText(since: date, now: now) else { return "Updated just now" }
        return "Updated \(age) ago"
    }

    static func savedRefreshingText(since date: Date, now: Date) -> String {
        guard let age = ageText(since: date, now: now) else { return "Saved · Refreshing…" }
        return "\(age) old · Refreshing…"
    }

    private static func ageText(since date: Date, now: Date) -> String? {
        let seconds = max(Int(now.timeIntervalSince(date)), 0)
        switch seconds {
        case ..<10: return nil
        case ..<60: return "\(seconds)s"
        case ..<3600: return "\(seconds / 60)m"
        case ..<86_400: return "\(seconds / 3600)h"
        default: return "\(seconds / 86_400)d"
        }
    }
}

struct WalletPreview: View {
    let wallet: Wallet
    let data: WalletData?
    let isStale: Bool

    private var topPositions: [DexPosition] {
        Array((data?.snapshot.openPositions ?? [])
            .sorted { $0.position.notionalValue > $1.position.notionalValue }
            .prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    WalletAvatar(wallet: wallet)
                    Text(wallet.name).font(.headline)
                    if isStale { WalletSyncLabel(hasData: data != nil) }
                }
                Text(data.map { Format.usd($0.value) } ?? (isStale ? "—" : "$00,000.00"))
                    .font(.title2.monospaced().weight(.semibold))
                DayChangeText(change: data?.dayChange, showsAmount: true)
                    .font(.caption.monospaced())
            }
            .privacySensitive()
            if !topPositions.isEmpty {
                Divider()
                ForEach(topPositions) { entry in
                    HStack {
                        Text(entry.position.coin).font(.subheadline.weight(.semibold))
                        DirectionTag(isLong: entry.position.isLong)
                        Spacer()
                        Text(Format.signedUSD(entry.position.unrealizedPnlValue))
                            .font(.subheadline.monospaced())
                            .foregroundStyle(.directionText(isPositive: entry.position.unrealizedPnlValue >= 0))
                            .privacySensitive()
                    }
                }
            }
        }
        .redacted(reason: data == nil && !isStale ? .placeholder : [])
        .padding()
        .frame(width: 300, alignment: .leading)
        .background(Theme.ocean)
    }
}
