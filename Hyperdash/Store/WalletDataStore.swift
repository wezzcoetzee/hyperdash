import Foundation
import Combine
import Observation

// Only quote readers should redraw on a tick when no held position changed.
@Observable private final class MarketQuotes {
    var mids: [String: Double] = [:]
}

struct WalletData: Codable {
    let snapshot: WalletSnapshot
    let portfolio: PortfolioResponse
    let fetchedAt: Date
    let dayChange: DayChange?

    private enum CodingKeys: String, CodingKey {
        case snapshot, portfolio, fetchedAt
    }

    init(snapshot: WalletSnapshot, portfolio: PortfolioResponse, fetchedAt: Date = Date()) {
        self.snapshot = snapshot
        self.portfolio = portfolio
        self.fetchedAt = fetchedAt
        self.dayChange = DayChange(dayPnl: portfolio.pnlSeries(.day), value: snapshot.accountBalanceUSDC)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            snapshot: try c.decode(WalletSnapshot.self, forKey: .snapshot),
            portfolio: try c.decode(PortfolioResponse.self, forKey: .portfolio),
            fetchedAt: try c.decode(Date.self, forKey: .fetchedAt)
        )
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

enum DashboardSyncState: Equatable {
    case live
    case savedRefreshing
    case savedRefreshFailed
    case partialFailure(SyncIssues)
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
    /// Wallets whose current `data` came from disk and has not yet refreshed
    /// live in this session: displayed with saved status, never traded on.
    @Published private(set) var savedIDs: Set<UUID> = []
    /// Latest mids from the live WebSocket feed (every DEX) or batch poll (core),
    /// kept once here rather than duplicated across every cached wallet.
    private let quotes = MarketQuotes()
    var liveMids: [String: Double] { quotes.mids }

    private struct PreloadedCache {
        let network: HyperliquidNetwork
        let addresses: [UUID: String]
        let data: [UUID: WalletData]
    }

    /// Which network `data` belongs to; switching clears the cache so testnet
    /// figures never show under mainnet, and drops responses still in flight.
    private var network: HyperliquidNetwork?
    private let cache: DashboardCache?
    private var addresses: [UUID: String]?
    private var preloaded: PreloadedCache?
    private var preloadTask: Task<Void, Never>?

    init(cache: DashboardCache? = nil) {
        self.cache = cache
    }

    /// Decodes the disk cache off the main actor while locked, keeping
    /// `@Published data` empty until `restore` runs on unlock.
    func preload(wallets: [Wallet], network: HyperliquidNetwork) {
        guard self.network != network, !wallets.isEmpty, let cache else { return }
        let expected = normalizedAddresses(for: wallets)
        if preloaded?.network == network, preloaded?.addresses == expected { return }
        preloadTask?.cancel()
        preloadTask = Task.detached(priority: .userInitiated) { [weak self] in
            let restored = cache.load(for: wallets, network: network)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.network != network else { return }
                self.preloaded = PreloadedCache(network: network, addresses: expected, data: restored)
            }
        }
    }

    var hasData: Bool { !data.isEmpty }

    func isSaved(_ wallet: Wallet) -> Bool { savedIDs.contains(wallet.id) }

    func isStale(_ wallet: Wallet) -> Bool {
        failures[wallet.id] != nil || savedIDs.contains(wallet.id)
    }

    var staleIDs: Set<UUID> { Set(failures.keys).union(savedIDs) }

    /// The oldest fetch among the cached wallets: how stale the screen could be.
    var updatedAt: Date? { data.values.map(\.fetchedAt).min() }

    func dashboardSyncState(for wallets: [Wallet]) -> DashboardSyncState {
        let loadedIDs = wallets.map(\.id).filter { data[$0] != nil }
        guard !loadedIDs.isEmpty else { return .live }

        let issues = SyncIssues(wallets: wallets, data: data, failures: failures)
        let hasSaved = loadedIDs.contains { savedIDs.contains($0) }
        let allLoadedAreSaved = loadedIDs.allSatisfy { savedIDs.contains($0) }

        if hasSaved && issues.wallets.isEmpty {
            return .savedRefreshing
        }
        if allLoadedAreSaved && issues.missing.isEmpty && !issues.stale.isEmpty {
            return .savedRefreshFailed
        }
        if !issues.wallets.isEmpty {
            return .partialFailure(issues)
        }
        return .live
    }

    /// Hydrates saved disk snapshots for `network` when no in-memory state has
    /// been loaded for that network yet.
    func restore(wallets: [Wallet], network: HyperliquidNetwork) {
        syncWallets(wallets)
        adopt(network, wallets: wallets)
    }

    /// Drops removed or address-changed wallets from memory and prunes them
    /// from every network's persisted cache.
    func syncWallets(_ wallets: [Wallet]) {
        let expected = normalizedAddresses(for: wallets)
        guard expected != addresses else { return }
        if preloaded?.addresses != expected {
            preloaded = nil
            preloadTask?.cancel()
            preloadTask = nil
        }
        if let previous = addresses {
            let changed = Set(previous.keys.filter { previous[$0] != expected[$0] })
            if !changed.isEmpty {
                data = data.filter { !changed.contains($0.key) }
                failures = failures.filter { !changed.contains($0.key) }
                savedIDs.subtract(changed)
                cache?.prune(keeping: wallets)
            }
        }
        addresses = expected
    }

    /// Fetches every wallet. One wallet failing keeps its previous data (if any)
    /// rather than failing the batch; only an all-wallet failure is reported.
    func load(wallets: [Wallet], session: HyperliquidSession) async {
        restore(wallets: wallets, network: session.network)
        guard !wallets.isEmpty else {
            state = .loaded
            return
        }
        if data.isEmpty { state = .loading }

        let requestedAddresses = addresses
        let previous = data
        // Fetch core-DEX mids once concurrently with all wallet requests.
        let coreMidsTask = Task<Result<[String: Double], Error>, Never> {
            do { return .success(try await session.info.allMids()) }
            catch { return .failure(error) }
        }
        let quotesTask = Task { [weak self] in
            if case .success(let mids) = await coreMidsTask.value,
               let self, session.network == self.network {
                self.quotes.mids.merge(mids) { _, new in new }
            }
        }
        defer {
            coreMidsTask.cancel()
            quotesTask.cancel()
        }
        let builderMids = BuilderMidsBatch(info: session.info)

        var firstError: Error?
        var anySucceeded = false
        await withTaskGroup(of: (UUID, Result<WalletData, Error>).self) { group in
            for wallet in wallets {
                let prev = previous[wallet.id]
                group.addTask {
                    (wallet.id, await Self.fetch(
                        wallet, session: session, previous: prev,
                        coreMidsTask: coreMidsTask, builderMidsBatch: builderMids
                    ))
                }
            }
            for await (id, outcome) in group {
                // A cancelled load or network switch is not a failure.
                guard session.network == network, addresses == requestedAddresses, !Task.isCancelled else {
                    group.cancelAll()
                    return
                }
                switch outcome {
                case .success(let fresh):
                    anySucceeded = true
                    // A live fetch always supersedes a disk-restored snapshot even
                    // if the device clock stepped backwards since it was saved.
                    if savedIDs.contains(id) {
                        data[id] = fresh
                        savedIDs.remove(id)
                    } else {
                        data.storeIfNewer(fresh, for: id)
                    }
                    failures[id] = nil
                    state = .loaded
                case .failure(let error):
                    firstError = firstError ?? error
                    failures[id] = error.userMessage
                }
            }
        }
        guard session.network == network, addresses == requestedAddresses, !Task.isCancelled else { return }

        if anySucceeded {
            state = .loaded
            if let cache {
                let snapshotToSave = data
                let net = session.network
                await Task.detached(priority: .utility) {
                    cache.save(snapshotToSave, wallets: wallets, network: net)
                }.value
            }
        } else {
            state = .failed((firstError ?? HyperliquidError.invalidResponse).userMessage)
        }
    }

    func refresh(_ wallet: Wallet, session: HyperliquidSession) async throws {
        adopt(session.network, wallets: [wallet])
        let outcome = await Self.fetch(wallet, session: session, previous: data[wallet.id])
        guard session.network == network, !Task.isCancelled,
              addresses == nil || addresses?[wallet.id] == Wallet.normalize(wallet.address) else { return }
        switch outcome {
        case .success(let fresh):
            if savedIDs.contains(wallet.id) {
                data[wallet.id] = fresh
                savedIDs.remove(wallet.id)
            } else {
                data.storeIfNewer(fresh, for: wallet.id)
            }
            failures[wallet.id] = nil
            if failures.isEmpty { state = .loaded }
            if let cache {
                let net = session.network
                await Task.detached(priority: .utility) {
                    cache.upsert(fresh, wallet: wallet, network: net)
                }.value
            }
        case .failure(let error):
            // A screen closing mid-fetch cancels it; that says nothing about the wallet.
            if !Task.isCancelled { failures[wallet.id] = error.userMessage }
            throw error
        }
    }

    /// Reprices every live cached snapshot from a core-DEX mids update. Keeps
    /// each `fetchedAt`: the data is no fresher, only its prices are. Saved
    /// disk snapshots are left untouched until a live fetch confirms them.
    func apply(coreMids: [String: Double], network: HyperliquidNetwork) {
        guard network == self.network else { return }
        quotes.mids.merge(coreMids) { _, new in new }
        guard !data.isEmpty else { return }

        var next = data
        var anyChanged = false
        for (id, current) in data where !savedIDs.contains(id) {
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

    private func adopt(_ network: HyperliquidNetwork, wallets: [Wallet]) {
        guard network != self.network else { return }
        self.network = network
        failures = [:]
        quotes.mids = [:]
        state = .idle
        let expected = normalizedAddresses(for: wallets)
        let restored: [UUID: WalletData]
        if let ready = preloaded, ready.network == network, ready.addresses == expected {
            restored = ready.data
        } else {
            restored = cache?.load(for: wallets, network: network) ?? [:]
        }
        preloaded = nil
        preloadTask?.cancel()
        preloadTask = nil
        savedIDs = Set(restored.keys)
        data = restored
    }

    private func normalizedAddresses(for wallets: [Wallet]) -> [UUID: String] {
        var expected: [UUID: String] = [:]
        for wallet in wallets {
            expected[wallet.id] = Wallet.normalize(wallet.address)
        }
        return expected
    }

    /// A missing portfolio only blanks the charts, so it falls back to the last
    /// one fetched (or an empty one) instead of failing the wallet.
    private nonisolated static func fetch(
        _ wallet: Wallet,
        session: HyperliquidSession,
        previous: WalletData?,
        coreMidsTask: Task<Result<[String: Double], Error>, Never>? = nil,
        builderMidsBatch: BuilderMidsBatch? = nil
    ) async -> Result<WalletData, Error> {
        async let snapshot = session.info.snapshot(
            address: wallet.address,
            coreMidsTask: coreMidsTask,
            builderMidsBatch: builderMidsBatch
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
