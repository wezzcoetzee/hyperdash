import Foundation
import Combine
import Observation

// Only quote readers should redraw on a tick when no held position changed.
@Observable private final class MarketQuotes {
    var mids: [String: Double] = [:]
}

struct WalletData {
    let snapshot: WalletSnapshot
    let portfolio: PortfolioResponse
    let fetchedAt: Date
    let dayChange: DayChange?

    init(snapshot: WalletSnapshot, portfolio: PortfolioResponse, fetchedAt: Date = Date()) {
        self.snapshot = snapshot
        self.portfolio = portfolio
        self.fetchedAt = fetchedAt
        self.dayChange = DayChange(dayPnl: portfolio.pnlSeries(.day), value: snapshot.accountBalanceUSDC)
    }

    var value: Double { snapshot.accountBalanceUSDC }
    var positionCount: Int { snapshot.openPositions.count }

    var maxLeverage: Int? {
        snapshot.openPositions.map(\.position.leverage.value).max()
    }

    /// Distance to liquidation, in percent of mark, of the position closest to it.
    var nearestLiquidationPct: Double? {
        snapshot.openPositions.compactMap { entry in
            snapshot.mark(for: entry).flatMap { entry.position.liquidationDistancePct(markPrice: $0) }
        }.min()
    }
}

private extension Dictionary where Key == UUID, Value == WalletData {
    /// A full load and a single-wallet refresh can overlap; the slower, older
    /// response must not overwrite the newer one.
    mutating func storeIfNewer(_ fresh: WalletData, for id: UUID) {
        if let current = self[id], current.fetchedAt > fresh.fetchedAt { return }
        self[id] = fresh
    }
}

/// The one cache of per-wallet snapshots and portfolios. Dashboard, the wallets
/// tab and wallet detail all read from it, so their numbers always agree and a
/// screen opened after another has fetched renders immediately.
@MainActor
final class WalletDataStore: ObservableObject {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    @Published private(set) var data: [UUID: WalletData] = [:]
    @Published private(set) var state: LoadState = .idle
    /// Wallets whose latest fetch failed, with the reason. Their `data` (if
    /// any) is the last good fetch: shown as last known, never traded on.
    @Published private(set) var failures: [UUID: String] = [:]
    /// Latest core-DEX mids received from the live WebSocket feed or batch poll,
    /// kept once here rather than duplicated across every cached wallet.
    private let quotes = MarketQuotes()
    var liveCoreMids: [String: Double] { quotes.mids }

    /// Which network `data` belongs to; switching clears the cache so testnet
    /// figures never show under mainnet, and drops responses still in flight.
    private var network: HyperliquidNetwork?

    var hasData: Bool { !data.isEmpty }

    func isStale(_ wallet: Wallet) -> Bool { failures[wallet.id] != nil }

    /// The oldest fetch among the cached wallets: how stale the screen could be.
    var updatedAt: Date? { data.values.map(\.fetchedAt).min() }

    /// Fetches every wallet. One wallet failing keeps its previous data (if any)
    /// rather than failing the batch; only an all-wallet failure is reported.
    func load(wallets: [Wallet], session: HyperliquidSession) async {
        adopt(session.network)
        let ids = Set(wallets.map(\.id))
        data = data.filter { ids.contains($0.key) }
        failures = failures.filter { ids.contains($0.key) }
        guard !wallets.isEmpty else {
            state = .loaded
            return
        }
        if data.isEmpty { state = .loading }

        let previous = data
        // Fetch core-DEX mids once for the entire batch rather than once per wallet.
        let sharedCoreMids = try? await session.info.allMids()
        if let sharedCoreMids, session.network == network {
            quotes.mids.merge(sharedCoreMids) { _, new in new }
        }
        let outcomes = await withTaskGroup(of: (UUID, Result<WalletData, Error>).self) { group in
            for wallet in wallets {
                group.addTask {
                    (wallet.id, await Self.fetch(
                        wallet, session: session, previous: previous[wallet.id],
                        prefetchedCoreMids: sharedCoreMids
                    ))
                }
            }
            var acc: [(UUID, Result<WalletData, Error>)] = []
            for await outcome in group { acc.append(outcome) }
            return acc
        }
        // A cancelled load (scene went inactive, e.g. the Face ID prompt) is not
        // a failure; the next load picks up where this one left off.
        guard session.network == network, !Task.isCancelled else { return }

        var next = data
        var nextFailures = failures
        var firstError: Error?
        for (id, outcome) in outcomes {
            switch outcome {
            case .success(let fresh):
                next.storeIfNewer(fresh, for: id)
                nextFailures[id] = nil
            case .failure(let error):
                firstError = firstError ?? error
                nextFailures[id] = error.userMessage
            }
        }
        data = next
        failures = nextFailures

        if outcomes.contains(where: { (try? $0.1.get()) != nil }) {
            state = .loaded
        } else {
            state = .failed((firstError ?? HyperliquidError.invalidResponse).userMessage)
        }
    }

    func refresh(_ wallet: Wallet, session: HyperliquidSession) async throws {
        adopt(session.network)
        let outcome = await Self.fetch(wallet, session: session, previous: data[wallet.id])
        guard session.network == network else { return }
        switch outcome {
        case .success(let fresh):
            data.storeIfNewer(fresh, for: wallet.id)
            failures[wallet.id] = nil
        case .failure(let error):
            // A screen closing mid-fetch cancels it; that says nothing about the wallet.
            if !Task.isCancelled { failures[wallet.id] = error.userMessage }
            throw error
        }
    }

    /// Reprices every cached snapshot from a live core-DEX mids update. Keeps
    /// each `fetchedAt`: the data is no fresher, only its prices are. Mids from
    /// another network (a socket outliving a network switch) are dropped, and
    /// wallets with no changed held coins are left untouched.
    func apply(coreMids: [String: Double], network: HyperliquidNetwork) {
        guard network == self.network else { return }
        quotes.mids.merge(coreMids) { _, new in new }
        guard !data.isEmpty else { return }

        var next = data
        var anyChanged = false
        for (id, current) in data {
            if let repriced = current.snapshot.repricedIfChanged(coreMids: coreMids) {
                next[id] = WalletData(
                    snapshot: repriced,
                    portfolio: current.portfolio, fetchedAt: current.fetchedAt
                )
                anyChanged = true
            }
        }
        if anyChanged {
            data = next
        }
    }

    private func adopt(_ network: HyperliquidNetwork) {
        guard network != self.network else { return }
        self.network = network
        data = [:]
        failures = [:]
        quotes.mids = [:]
        state = .idle
    }

    /// A missing portfolio only blanks the charts, so it falls back to the last
    /// one fetched (or an empty one) instead of failing the wallet.
    private nonisolated static func fetch(
        _ wallet: Wallet,
        session: HyperliquidSession,
        previous: WalletData?,
        prefetchedCoreMids: [String: Double]? = nil
    ) async -> Result<WalletData, Error> {
        async let snapshot = session.info.snapshot(
            address: wallet.address, prefetchedCoreMids: prefetchedCoreMids
        )
        let portfolio = (try? await session.info.portfolio(address: wallet.address))
            ?? previous?.portfolio ?? PortfolioResponse(windows: [:])
        do {
            return .success(WalletData(snapshot: try await snapshot, portfolio: portfolio))
        } catch {
            return .failure(error)
        }
    }
}

/// Wallets whose latest refresh failed. Stale ones still show their last good
/// data; missing ones have none and drop out of totals.
struct SyncIssues: Equatable {
    let stale: [Wallet]
    let missing: [Wallet]
    /// Oldest last good fetch among the stale wallets.
    let lastUpdated: Date?

    init(wallets: [Wallet], data: [UUID: WalletData], failures: [UUID: String]) {
        let failed = wallets.filter { failures[$0.id] != nil }
        stale = failed.filter { data[$0.id] != nil }
        missing = failed.filter { data[$0.id] == nil }
        lastUpdated = stale.compactMap { data[$0.id]?.fetchedAt }.min()
    }

    var wallets: [Wallet] { stale + missing }

    /// One line explaining what the screen is missing. Nil when every wallet synced.
    func message(now: Date = Date()) -> String? {
        var parts: [String] = []
        if !stale.isEmpty {
            let age = lastUpdated.map { " (\(UpdatedLabel.text(since: $0, now: now).lowercased()))" } ?? ""
            parts.append("\(Self.names(stale)) didn't refresh. Showing last known figures\(age).")
        }
        if !missing.isEmpty {
            parts.append("\(Self.names(missing)) couldn't load and \(missing.count == 1 ? "is" : "are") left out.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private static func names(_ wallets: [Wallet]) -> String {
        ListFormatter.localizedString(byJoining: wallets.map(\.name))
    }
}
