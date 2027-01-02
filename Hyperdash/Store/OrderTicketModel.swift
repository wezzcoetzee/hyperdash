import Foundation
import Combine

@MainActor
final class OrderTicketModel: ObservableObject {
    enum Field { case amount, price }

    @Published private(set) var coin: String
    @Published var isLimit = false {
        didSet {
            if isLimit, limitPrice.value == 0, let mark {
                limitPrice.set(Market.displayPrice(mark, for: coin))
            }
        }
    }
    @Published private(set) var amount = KeypadEntry(maxFractionDigits: 2)
    /// Held in display units (per-token for thousand-token perps) and converted back
    /// to raw exchange units when building the `OrderTicket`.
    @Published private(set) var limitPrice: KeypadEntry
    @Published var focus: Field = .amount
    @Published var leverage = 10
    @Published var takeProfitMove: Double?
    @Published var stopLossMove: Double?
    @Published private(set) var mark: Double?
    @Published private(set) var maxLeverage = 1
    @Published private(set) var coins: [String] = []

    let available: Double
    private let positions: [Position]

    static let refreshInterval: Duration = .seconds(5)

    init(coin: String, available: Double, positions: [Position]) {
        self.coin = coin
        self.available = available
        self.positions = positions
        _limitPrice = Published(initialValue: KeypadEntry(maxFractionDigits: 6 + Market.displayPriceExtraDecimals(for: coin)))
    }

    var notional: Double { amount.value }

    func ticket(isLong: Bool) -> OrderTicket {
        let existing = positions.first { $0.coin == coin }
        return OrderTicket(
            coin: coin, isLong: isLong,
            kind: isLimit ? .limit(price: Market.rawPrice(limitPrice.value, for: coin)) : .market,
            notional: notional, leverage: leverage,
            isCross: existing.map { $0.leverage.type != "isolated" } ?? true,
            takeProfitMove: takeProfitMove, stopLossMove: stopLossMove
        )
    }

    /// The side doesn't change whether a ticket is sendable, only where its
    /// triggers land, so either side answers this.
    var problem: String? {
        guard mark != nil else { return "Loading \(Market.ticker(coin)) price…" }
        return ticket(isLong: true).problem(available: available, maxLeverage: maxLeverage)
    }

    var size: Double? {
        mark.map { ticket(isLong: true).size(mark: $0) }
    }

    func press(_ key: KeypadEntry.Key) {
        switch focus {
        case .amount: amount.press(key)
        case .price: limitPrice.press(key)
        }
    }

    /// Fills the amount with a share of buying power (available × leverage),
    /// rounded down to whole dollars so fees never tip it over.
    func fill(_ share: Double) {
        focus = .amount
        amount.set((available * Double(leverage) * share).rounded(.down))
    }

    func select(_ coin: String) {
        guard coin != self.coin else { return }
        self.coin = coin
        mark = nil
        limitPrice = KeypadEntry(maxFractionDigits: 6 + Market.displayPriceExtraDecimals(for: coin))
        takeProfitMove = nil
        stopLossMove = nil
    }

    /// Keeps the coin's limits and mark current while the ticket is open.
    /// Restart it (`.task(id: coin)`) whenever the coin changes. Prefers live
    /// WebSocket mids from `walletData` when available, falling back to HTTP
    /// polling only when no live mid has arrived yet.
    func track(session: HyperliquidSession, walletData: WalletDataStore? = nil) async {
        if coins.isEmpty { coins = (try? await session.meta.tradablePerpCoins()) ?? [] }
        guard let asset = try? await session.meta.perpAsset(coin: coin), !Task.isCancelled else { return }
        maxLeverage = asset.maxLeverage
        limitPrice = KeypadEntry(
            limitPrice.text,
            maxFractionDigits: max(0, 6 - asset.szDecimals) + Market.displayPriceExtraDecimals(for: coin)
        )
        let current = positions.first { $0.coin == coin }?.leverage.value
        leverage = min(current ?? 10, asset.maxLeverage)

        while !Task.isCancelled {
            if let live = walletData?.liveMids[asset.midKey], live > 0 {
                applyMark(live)
                try? await Task.sleep(for: .seconds(1))
                continue
            }
            if let price = try? await session.info.allMids()[asset.midKey], price > 0, !Task.isCancelled {
                applyMark(price)
            }
            try? await Task.sleep(for: Self.refreshInterval)
        }
    }

    private func applyMark(_ price: Double) {
        mark = price
        if isLimit, limitPrice.value == 0 {
            limitPrice.set(Market.displayPrice(price, for: coin))
        }
    }
}
