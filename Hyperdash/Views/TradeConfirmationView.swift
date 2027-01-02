import SwiftUI

struct TradeConfirmationView: View {
    let wallet: Wallet
    /// The network the desk signs for, shown on the review so the destination
    /// is never implied.
    let network: HyperliquidNetwork
    let onCompleted: () -> Void

    @EnvironmentObject private var walletData: WalletDataStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: TradeViewModel

    init(wallet: Wallet, context: TradeContext, session: HyperliquidSession, onCompleted: @escaping () -> Void) {
        self.wallet = wallet
        self.network = session.network
        self.onCompleted = onCompleted
        let desk = TradeDesk(session: session, vault: DeviceVault(), wallet: wallet)
        _model = StateObject(wrappedValue: TradeViewModel(context: context, desk: desk))
    }

    private var isSubmitting: Bool { model.stage == .submitting }

    /// A review opened before the wallet's refresh failed still holds its old
    /// sizes and orders, so it can't be sent until the wallet syncs.
    private var walletIsStale: Bool { walletData.isStale(wallet) }

    var body: some View {
        NavigationStack {
            Group {
                switch model.stage {
                case .preparing:
                    loading("Preparing…")
                case .submitting:
                    loading("Submitting…")
                case .success(let receipt):
                    if let fill = receipt.closeFill, case .closePosition(let position, _) = model.context {
                        CloseReceiptView(fill: fill, position: position, wallet: wallet, network: network,
                                         done: finish)
                    } else {
                        result(icon: "checkmark.seal.fill", tint: .gain, title: "Success", message: receipt.message,
                               isPrivate: true)
                    }
                case .failed(let message):
                    result(icon: "xmark.octagon.fill", tint: .loss, title: "Failed",
                           message: Self.humanizedFailure(message))
                case .ready:
                    confirmation
                }
            }
            .tidalScreen()
            .navigationTitle(model.context.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Once signed, the order is on its way; the sheet stays
                    // until the exchange answers.
                    Button("Close") { finish() }
                        .disabled(isSubmitting)
                }
            }
        }
        .task { await model.prepare() }
        .interactiveDismissDisabled(isSubmitting)
    }

    private var confirmation: some View {
        Form {
            Section {
                LabeledContent("Wallet") {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(wallet.name)
                        Text(wallet.shortAddress)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Network") { NetworkBadge(network: network) }
            }
            .listRowBackground(Theme.surface)
            if case .closePosition(_, let fraction) = model.context {
                closeAmount(fraction)
            }
            if let plan = model.plan {
                Section {
                    ForEach(plan.rows, id: \.0) { row in
                        LabeledContent(row.0) {
                            Text(row.1).monospacedDigit()
                                .privacySensitive(TradePlan.isPrivate(row: row.0))
                        }
                    }
                }
                .listRowBackground(Theme.surface)
                // The rows describe the previous amount until the revision lands.
                .opacity(model.isRevising ? 0.4 : 1)
                if let warning = plan.warning {
                    Section {
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.cautionText)
                    }
                    .listRowBackground(Theme.surface)
                }
                if walletIsStale {
                    Section {
                        Label("\(wallet.name) didn't refresh, so this review may be out of date. Close it, refresh the wallet, then review again.",
                              systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                            .font(.footnote)
                            .foregroundStyle(.cautionText)
                    }
                    .listRowBackground(Theme.surface)
                }
                Section {
                    Button(role: model.context.isDestructive ? .destructive : nil) {
                        Task { await submit() }
                    } label: {
                        Text(model.context.actionVerb).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canSubmit || walletIsStale)
                } footer: {
                    Label("Requires Face ID / passcode. Sends from \(wallet.name) on \(network.displayName).",
                          systemImage: "faceid")
                        .font(.caption)
                }
                .listRowBackground(Theme.surface)
            }
        }
    }

    /// Starts at 100% so a full close takes no more steps than it did before
    /// partial closes existed.
    private func closeAmount(_ fraction: Double) -> some View {
        Section("Amount to close") {
            Picker("Amount to close", selection: Binding(
                get: { fraction },
                set: { _ = model.selectCloseFraction($0) }
            )) {
                ForEach(CloseSize.fractions, id: \.self) { share in
                    Text(Format.percent(share * 100, fractionDigits: 0)).tag(share)
                }
            }
            .pickerStyle(.segmented)
            .sensoryFeedback(.selection, trigger: fraction)
        }
        .listRowBackground(Theme.surface)
    }

    private func loading(_ text: String) -> some View {
        VStack(spacing: 16) {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func result(icon: String, tint: Color, title: String, message: String,
                        isPrivate: Bool = false) -> some View {
        VStack(spacing: 16) {
            Image(systemName: icon).font(.system(size: 52)).foregroundStyle(tint)
            Text(title).font(.title2.weight(.bold))
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                .privacySensitive(isPrivate)
            Button("Done") { finish() }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    /// Turns the terser Hyperliquid failure strings into plain guidance for the
    /// high-stakes moment. Unknown errors pass through unchanged.
    static func humanizedFailure(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("insufficient") && lower.contains("margin") {
            return "Not enough margin for this order. Reduce the size or add funds, then try again."
        }
        if lower.contains("insufficient") {
            return "Not enough balance for this order. Reduce the size, then try again."
        }
        if lower.contains("reduce only") || lower.contains("reduce-only") {
            return "This would increase the position, but it was sent as reduce-only. Close or flip the position instead."
        }
        if lower.contains("post only") || lower.contains("post-only") {
            return "A post-only order would have filled immediately. Adjust the price so it rests on the book."
        }
        if lower.contains("zero size") || lower.contains("must be greater") {
            return "The order size rounds to zero. Increase the amount and try again."
        }
        if lower.contains("could not immediately match") {
            return "Nothing filled: no orders were within the slippage limit, so the order was cancelled. Your position is unchanged."
        }
        if lower.contains("http 429") || lower.contains("rate limit") {
            return "Hyperliquid is rate-limiting requests. Wait a moment and try again."
        }
        return raw
    }

    private func submit() async {
        guard !walletIsStale else { return }
        await model.execute()
        if case .success = model.stage { onCompleted() }
    }

    private func finish() {
        if case .success = model.stage { onCompleted() }
        dismiss()
    }
}

/// What a close did, from the exchange's own fill report rather than the
/// amount asked for. An IOC close cancels whatever doesn't match at once, so a
/// short fill says plainly that the rest of the position is still open.
private struct CloseReceiptView: View {
    let fill: CloseFill
    let position: Position
    let wallet: Wallet
    let network: HyperliquidNetwork
    let done: () -> Void

    private var unit: String { Market.ticker(position.coin) }
    private var side: String { position.isLong ? "long" : "short" }

    private func formattedSize(_ raw: Double) -> String {
        Market.isThousandTokenPerp(position.coin)
            ? Format.size(raw, for: position.coin)
            : fill.order.format(raw)
    }

    private var heading: (icon: String, tint: Color, title: String) {
        switch fill.outcome {
        case .filled: return ("checkmark.seal.fill", Color.gain, "Order filled")
        case .partiallyFilled: return ("circle.lefthalf.filled", Color.cautionText, "Partially filled")
        case .unknown: return ("questionmark.circle.fill", Color.cautionText, "Outcome unknown")
        }
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: heading.icon)
                        .font(.system(size: 52))
                        .foregroundStyle(heading.tint)
                    Text(heading.title).font(.title2.weight(.bold))
                    Text("\(wallet.name) · \(network.displayName)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            .listRowBackground(Theme.surface)
            Section {
                row("Requested", "\(formattedSize(fill.order.size)) \(unit)")
                row("Filled", fill.filled.map { "\(formattedSize($0)) \(unit)" } ?? "Not reported")
                if let price = fill.averagePrice {
                    row("Avg. fill price", Format.price(price, for: position.coin))
                }
                row("Remaining position", remaining)
            }
            .listRowBackground(Theme.surface)
            if let note {
                Section {
                    Label(note, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.cautionText)
                }
                .listRowBackground(Theme.surface)
            }
            Section {
                Button(action: done) {
                    Text("Done").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .listRowBackground(Color.clear)
            }
            .listRowBackground(Theme.surface)
        }
    }

    private var remaining: String {
        guard let left = fill.remainingPosition else { return "Check the wallet" }
        return fill.closedPosition ? "Closed" : "\(formattedSize(left)) \(unit) \(side)"
    }

    private var note: String? {
        switch fill.outcome {
        case .filled: return nil
        case .partiallyFilled: return "The unfilled part was cancelled. The rest of your position is still open."
        case .unknown: return "Hyperliquid accepted the order but didn't report a fill this app could read. Refresh the wallet and check the position before trying again."
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent(title) {
            Text(value).monospacedDigit().privacySensitive()
        }
    }
}
