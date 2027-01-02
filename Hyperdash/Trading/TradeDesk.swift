import Foundation

/// What the trade confirmation sheet renders and what execute submits.
/// The action is opaque to callers — only the desk reads it back.
struct TradePlan {
    let rows: [(String, String)]
    let warning: String?
    /// One or more signed submissions. Closing everything needs two: a batched
    /// reduce-only order action and a batched cancel action.
    let actions: [MsgPackValue]
    /// Set for a single-position close: the exact size it sends, so the review
    /// can be checked against the amount picked and the receipt can say what filled.
    let close: CloseSize?

    /// Review rows that say nothing about the wallet's money. Every other row is
    /// redacted in privacy mode, so a new row is hidden unless listed here.
    private static let publicRows: Set<String> = [
        "Market", "Side", "Action", "Leverage", "Mark price", "Limit (IOC)",
        "Positions to close", "Orders to cancel"
    ]

    static func isPrivate(row label: String) -> Bool { !publicRows.contains(label) }

    init(rows: [(String, String)], warning: String?, actions: [MsgPackValue], close: CloseSize? = nil) {
        self.rows = rows
        self.warning = warning
        self.actions = actions
        self.close = close
    }

    init(rows: [(String, String)], warning: String?, action: MsgPackValue, close: CloseSize? = nil) {
        self.init(rows: rows, warning: warning, actions: [action], close: close)
    }
}

struct TradeReceipt: Equatable {
    let message: String
    /// How much of a single-position close filled; nil for every other trade.
    var closeFill: CloseFill? = nil
}

struct TradeDesk {
    let session: HyperliquidSession
    let vault: Vault
    let wallet: Wallet

    func prepare(_ context: TradeContext) async throws -> TradePlan {
        switch context {
        case .closePosition(let position, let fraction):
            return try await closePositionPlan(position, fraction: fraction)
        case .cancelOrder(let order):
            return try await cancelOrderPlan(order)
        case .sellSpot(let balance):
            return try await sellSpotPlan(balance)
        case .closeAll(let positions, let orders):
            return try await closeAllPlan(positions: positions, orders: orders)
        case .openPosition(let ticket):
            return try await openPositionPlan(ticket)
        case .setProtection(let position, let takeProfit, let stopLoss, let replacing):
            return try await protectionPlan(position, takeProfit: takeProfit, stopLoss: stopLoss, replacing: replacing)
        }
    }

    func execute(_ plan: TradePlan, reason: String) async throws -> TradeReceipt {
        let key = try await vault.signingKey(for: wallet, reason: reason)
        let exchange = try session.exchange(agentKeyHex: key)
        var messages: [String] = []
        var statuses: [ActionStatus] = []
        for action in plan.actions {
            let response = try await exchange.submit(action: action)
            messages += Self.receiptMessages(response)
            statuses += response.statuses
        }
        let closeFill = plan.close.map { CloseFill(order: $0, statuses: statuses) }
        return TradeReceipt(message: messages.isEmpty ? "Submitted." : messages.joined(separator: "\n"),
                            closeFill: closeFill)
    }

    private func mark(for key: String) async throws -> Double {
        let mids = try await session.info.allMids()
        guard let mark = mids[key], mark > 0 else {
            throw HyperliquidError.exchange("No current price for \(key).")
        }
        return mark
    }

    /// The size is settled here, on the asset's size step, so every row and the
    /// signed order describe the same amount.
    private func closePositionPlan(_ position: Position, fraction: Double) async throws -> TradePlan {
        let asset = try await session.meta.perpAsset(coin: position.coin)
        let markPrice = try await mark(for: asset.midKey)
        guard let close = CloseSize(positionSize: position.absoluteSize, fraction: fraction,
                                    szDecimals: asset.szDecimals) else {
            throw HyperliquidError.exchange(
                "\(Format.percent(fraction * 100, fractionDigits: 0)) of this position rounds to zero. Pick a larger amount.")
        }
        let isBuy = !position.isLong
        let price = TradeActions.aggressivePrice(mark: markPrice, isBuy: isBuy)
        let action = TradeActions.orderAction(
            asset: asset, isBuy: isBuy, price: price, size: close.size, reduceOnly: true
        )
        let side = position.isLong ? "long" : "short"
        let ticker = Market.ticker(position.coin)
        let closing = position.isLong ? close.size : -close.size
        let pnl = position.entryPrice.map { Protection.pnl(at: markPrice, entry: $0, signedSize: closing) }
            ?? position.unrealizedPnlValue * close.size / close.positionSize
        return TradePlan(
            rows: [
                ("Market", ticker),
                ("Current position", "\(Self.closeSizeText(close.positionSize, close: close, coin: position.coin)) \(ticker) \(side)"),
                ("Close (\(isBuy ? "buy" : "sell"))", "\(Self.closeSizeText(close.size, close: close, coin: position.coin)) \(ticker)"),
                ("Value", "≈ \(Format.usd(close.size * markPrice))"),
                ("Remaining if filled", close.closesWholePosition
                    ? "Position closed" : "\(Self.closeSizeText(close.remaining, close: close, coin: position.coin)) \(ticker) \(side)"),
                ("Mark price", Format.price(markPrice, for: position.coin)),
                ("Limit (IOC)", Format.price(price, for: position.coin)),
                ("Est. PnL before fees", Format.signedUSD(pnl))
            ],
            warning: "Reduce-only market (IOC) order with up to \(Self.slippagePct)% slippage. The fill price and amount may vary; any unfilled part is cancelled.",
            action: action,
            close: close
        )
    }

    private static func closeSizeText(_ raw: Double, close: CloseSize, coin: String) -> String {
        Market.isThousandTokenPerp(coin) ? Format.size(raw, for: coin) : close.format(raw)
    }

    /// Sets leverage, then sends the entry with any TP/SL attached as
    /// `normalTpsl` children: reduce-only market triggers on the opposite side,
    /// sized to the entry, that arm once it fills.
    private func openPositionPlan(_ ticket: OrderTicket) async throws -> TradePlan {
        let asset = try await session.meta.perpAsset(coin: ticket.coin)
        let markPrice = try await mark(for: asset.midKey)
        if let problem = ticket.problem(available: .infinity, maxLeverage: asset.maxLeverage) {
            throw HyperliquidError.exchange(problem)
        }
        let isBuy = ticket.isLong
        let size = ticket.size(mark: markPrice)

        let entry: MsgPackValue
        let priceRow: (String, String)
        switch ticket.kind {
        case .market:
            let price = TradeActions.aggressivePrice(mark: markPrice, isBuy: isBuy)
            entry = TradeActions.orderEntry(asset: asset, isBuy: isBuy, price: price, size: size, reduceOnly: false)
            priceRow = ("Limit (IOC)", Format.price(price, for: ticket.coin))
        case .limit(let price):
            entry = TradeActions.orderEntry(asset: asset, isBuy: isBuy, price: price, size: size,
                                            reduceOnly: false, kind: .gtc)
            priceRow = ("Limit (GTC)", Format.price(price, for: ticket.coin))
        }

        let triggers = [
            ticket.takeProfitPrice(mark: markPrice).map { (price: $0, isTakeProfit: true) },
            ticket.stopLossPrice(mark: markPrice).map { (price: $0, isTakeProfit: false) }
        ].compactMap { $0 }
        let children = triggers.map {
            triggerEntry(asset: asset, closingLong: isBuy, triggerPrice: $0.price, isTakeProfit: $0.isTakeProfit, size: size)
        }

        let ticker = Market.ticker(ticket.coin)
        var rows: [(String, String)] = [
            ("Market", ticker),
            ("Side", isBuy ? "Long (Buy)" : "Short (Sell)"),
            ("Size", "\(Format.size(size, for: ticket.coin, defaultFractionDigits: min(asset.szDecimals, 4))) \(ticker)"),
            ("Notional", Format.usd(ticket.notional)),
            ("Leverage", "\(ticket.leverage)x \(ticket.isCross ? "cross" : "isolated")"),
            ("Margin", Format.usd(ticket.margin)),
            ("Mark price", Format.price(markPrice, for: ticket.coin)),
            priceRow
        ]
        for trigger in triggers {
            rows.append((trigger.isTakeProfit ? "Take profit" : "Stop loss", Format.price(trigger.price, for: ticket.coin)))
        }

        return TradePlan(
            rows: rows,
            warning: ticket.kind == .market
                ? "Opens at market (IOC) with up to \(Self.slippagePct)% slippage."
                : nil,
            actions: [
                TradeActions.updateLeverageAction(assetId: asset.assetId, isCross: ticket.isCross, leverage: ticket.leverage),
                TradeActions.ordersAction([entry] + children, grouping: children.isEmpty ? .na : .normalTpsl)
            ]
        )
    }

    /// Places the new position triggers before cancelling the old ones, so the
    /// position is never left unguarded if the second step fails.
    private func protectionPlan(_ position: Position, takeProfit: Double?, stopLoss: Double?,
                                replacing: [OpenOrder]) async throws -> TradePlan {
        guard takeProfit != nil || stopLoss != nil || !replacing.isEmpty else {
            throw HyperliquidError.exchange("No TP/SL to set or remove.")
        }
        let asset = try await session.meta.perpAsset(coin: position.coin)
        let levels = [takeProfit.map { (price: $0, isTakeProfit: true) },
                      stopLoss.map { (price: $0, isTakeProfit: false) }].compactMap { $0 }

        var actions: [MsgPackValue] = []
        if !levels.isEmpty {
            actions.append(TradeActions.ordersAction(levels.map {
                triggerEntry(asset: asset, closingLong: position.isLong, triggerPrice: $0.price,
                             isTakeProfit: $0.isTakeProfit, size: position.absoluteSize)
            }, grouping: .positionTpsl))
        }
        if !replacing.isEmpty {
            actions.append(TradeActions.cancelsAction(replacing.map { (assetId: asset.assetId, oid: $0.oid) }))
        }

        func describe(_ price: Double?) -> String {
            guard let price, let entry = position.entryPrice else { return "None" }
            let pnl = Protection.pnl(at: price, entry: entry, signedSize: position.size)
            return "\(Format.price(price, for: position.coin))  \(Format.signedUSD(pnl))"
        }
        var rows: [(String, String)] = [
            ("Market", Market.ticker(position.coin)),
            ("Position", "\(position.directionLabel) \(Format.size(position.absoluteSize, for: position.coin))"),
            ("Take profit", describe(takeProfit)),
            ("Stop loss", describe(stopLoss))
        ]
        if !replacing.isEmpty { rows.append(("Replaces", "\(replacing.count) trigger order\(replacing.count == 1 ? "" : "s")")) }

        return TradePlan(
            rows: rows,
            warning: levels.isEmpty ? nil
                : "Triggers close at market with up to \(Self.slippagePct)% slippage, and resize with the position.",
            actions: actions
        )
    }

    /// A reduce-only market trigger that closes a position of the given side.
    /// Its limit sits through the book from the trigger, like every market order.
    private func triggerEntry(asset: AssetInfo, closingLong: Bool, triggerPrice: Double,
                              isTakeProfit: Bool, size: Double) -> MsgPackValue {
        let isBuy = !closingLong
        return TradeActions.orderEntry(
            asset: asset, isBuy: isBuy,
            price: TradeActions.aggressivePrice(mark: triggerPrice, isBuy: isBuy),
            size: size, reduceOnly: true,
            kind: .trigger(triggerPrice: triggerPrice, isTakeProfit: isTakeProfit)
        )
    }

    private static var slippagePct: Int { Int(TradeActions.defaultSlippage * 100) }

    private func cancelOrderPlan(_ order: OpenOrder) async throws -> TradePlan {
        let assetId = try await session.meta.orderAssetId(coin: order.coin)
        let action = TradeActions.cancelAction(assetId: assetId, oid: order.oid)
        return TradePlan(
            rows: [
                ("Market", Market.ticker(order.coin)),
                ("Side", order.sideLabel),
                ("Size", Format.size(order.size, for: order.coin)),
                ("Limit price", Format.price(order.limitPrice, for: order.coin)),
                ("Order ID", String(order.oid))
            ],
            warning: nil,
            action: action
        )
    }

    private func closeAllPlan(positions: [Position], orders: [OpenOrder]) async throws -> TradePlan {
        guard !positions.isEmpty || !orders.isEmpty else {
            throw HyperliquidError.exchange("Nothing open to close.")
        }

        var actions: [MsgPackValue] = []

        if !positions.isEmpty {
            let mids = try await session.info.allMids()
            var entries: [MsgPackValue] = []
            for position in positions {
                let asset = try await session.meta.perpAsset(coin: position.coin)
                guard let markPrice = mids[asset.midKey], markPrice > 0 else {
                    throw HyperliquidError.exchange("No current price for \(position.coin).")
                }
                let isBuy = !position.isLong
                let price = TradeActions.aggressivePrice(mark: markPrice, isBuy: isBuy)
                entries.append(TradeActions.orderEntry(
                    asset: asset, isBuy: isBuy, price: price,
                    size: position.absoluteSize, reduceOnly: true
                ))
            }
            actions.append(TradeActions.ordersAction(entries))
        }

        if !orders.isEmpty {
            var cancels: [(assetId: Int, oid: Int)] = []
            for order in orders {
                let assetId = try await session.meta.orderAssetId(coin: order.coin)
                cancels.append((assetId: assetId, oid: order.oid))
            }
            actions.append(TradeActions.cancelsAction(cancels))
        }

        let totalPnl = positions.reduce(0.0) { $0 + $1.unrealizedPnlValue }
        return TradePlan(
            rows: [
                ("Positions to close", String(positions.count)),
                ("Orders to cancel", String(orders.count)),
                ("Unrealized PnL", Format.signedUSD(totalPnl))
            ],
            warning: "Markets out every open position (IOC, up to \(Self.slippagePct)% slippage) and cancels every resting order.",
            actions: actions
        )
    }

    private func sellSpotPlan(_ balance: SpotBalance) async throws -> TradePlan {
        let asset = try await session.meta.spotAssetToUSDC(coin: balance.coin)
        let markPrice = try await mark(for: asset.midKey)
        let size = balance.availableValue
        guard size > 0 else { throw HyperliquidError.exchange("No available \(balance.coin) to sell.") }
        let price = TradeActions.aggressivePrice(mark: markPrice, isBuy: false)
        let action = TradeActions.orderAction(
            asset: asset, isBuy: false, price: price, size: size, reduceOnly: false
        )
        return TradePlan(
            rows: [
                ("Market", "\(balance.coin)/USDC"),
                ("Action", "Sell"),
                ("Size", Format.number(size, fractionDigits: 4)),
                ("Mark price", Format.price(markPrice)),
                ("Limit (IOC)", Format.price(price)),
                ("Est. proceeds", Format.usd(size * markPrice))
            ],
            warning: "Sells your available \(balance.coin) at market (IOC) with up to \(Self.slippagePct)% slippage.",
            action: action
        )
    }

    /// One line per distinct order status. Leverage actions carry none.
    private static func receiptMessages(_ response: ExchangeResponse) -> [String] {
        var lines: [String] = []
        for status in response.statuses {
            let line = switch status {
            case .filled(_, let sz, let px): "Filled \(sz) @ \(Format.price(px.hlDouble))."
            case .resting(let oid): "Order resting (id \(oid))."
            case .success: "Done."
            case .other("waitingForTrigger"), .other("waitingForFill"): "Trigger set."
            case .other(let s): s
            case .error(let e): e
            }
            if !lines.contains(line) { lines.append(line) }
        }
        return lines
    }
}
