import SwiftUI

/// Its figures are deliberately not `.privacySensitive()`: the overlay is the
/// way to reveal values while privacy mode is on.
struct WalletPeekOverlay: View {
    let wallets: [Wallet]
    let data: [UUID: WalletData]
    let staleIDs: Set<UUID>

    private var ranked: [Wallet] { WalletSort.value.sorted(wallets, data: data) }
    var body: some View {
        let loaded = wallets.compactMap { data[$0.id] }
        let largest = loaded.map(\.value).max() ?? 0
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(loaded)
                    .padding(.bottom, 16)
                ForEach(ranked) { wallet in
                    row(wallet, data[wallet.id], largest: largest)
                    Divider()
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)
        }
        .tidalScreen()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.ocean)
    }

    private func header(_ loaded: [WalletData]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(loaded.count == wallets.count ? "All wallets" : "\(loaded.count) of \(wallets.count) wallets")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !staleIDs.isEmpty { WalletSyncLabel(hasData: !loaded.isEmpty) }
            }
            Text(loaded.isEmpty ? "—" : Format.usd(loaded.reduce(0) { $0 + $1.value }))
                .font(.system(.largeTitle, design: .rounded).weight(.bold))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            DayChangeText(change: DayChange.combined(loaded.compactMap(\.dayChange)), showsAmount: true)
                .font(.subheadline.monospaced().weight(.semibold))
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.surfaceRadius))
    }

    private func row(_ wallet: Wallet, _ data: WalletData?, largest: Double) -> some View {
        HStack(spacing: 10) {
            WalletAvatar(wallet: wallet)
            VStack(spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(wallet.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(data.map { Format.usd($0.value) } ?? "—")
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                }
                HStack {
                    if staleIDs.contains(wallet.id) { WalletSyncLabel(hasData: data != nil) }
                    Spacer(minLength: 0)
                    DayChangeText(change: data?.dayChange, showsAmount: true)
                        .font(.caption).monospacedDigit()
                }
                ShareBar(fraction: data.map { largest > 0 ? max($0.value, 0) / largest : 0 } ?? 0)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

private struct ShareBar: View {
    let fraction: Double

    var body: some View {
        Capsule()
            .fill(Color(.tertiarySystemFill))
            .frame(height: 4)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(Theme.mint)
                        .frame(width: proxy.size.width * min(max(fraction, 0), 1))
                }
            }
            .accessibilityHidden(true)
    }
}
