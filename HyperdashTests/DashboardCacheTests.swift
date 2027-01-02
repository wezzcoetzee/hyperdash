import XCTest
@testable import Hyperdash

@MainActor
final class DashboardCacheTests: XCTestCase {

    private struct SelectiveTransport: HTTPTransport {
        var infoFixtures: [String: String]
        var failingAddresses: Set<String> = []
        var failAllMids = false

        func post(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let body = request.httpBody
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            let type = body["type"] as? String
            let user = body["user"] as? String

            if failAllMids && type == "allMids" {
                let http = HTTPURLResponse(url: request.url!, statusCode: 503,
                                           httpVersion: nil, headerFields: nil)!
                return (Data("service unavailable".utf8), http)
            }
            if type == "clearinghouseState", let user, failingAddresses.contains(user) {
                let http = HTTPURLResponse(url: request.url!, statusCode: 503,
                                           httpVersion: nil, headerFields: nil)!
                return (Data("service unavailable".utf8), http)
            }

            let fixture = (body["dex"] as? String).flatMap { infoFixtures["\(type ?? ""):\($0)"] }
                ?? type.flatMap { infoFixtures[$0] }
                ?? "{}"
            let http = HTTPURLResponse(url: request.url!, statusCode: 200,
                                       httpVersion: nil, headerFields: nil)!
            return (Data(fixture.utf8), http)
        }
    }

    private let addressA = "0x00000000000000000000000000000000000000a1"
    private let addressB = "0x00000000000000000000000000000000000000b2"

    private func makeCache() -> DashboardCache {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DashboardCacheTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return DashboardCache(directory: dir)
    }

    private func session(
        network: HyperliquidNetwork = .testnet,
        failingAddresses: Set<String> = [],
        failAllMids: Bool = false,
        perps: String = Fixtures.flatPerps,
        includeBuilder: Bool = false,
        abstraction: String = #""standard""#
    ) -> HyperliquidSession {
        var fixtures: [String: String] = [
            "clearinghouseState": perps,
            "spotClearinghouseState": Fixtures.spotWithPURR,
            "frontendOpenOrders": #"[{"coin":"ETH","side":"B","limitPx":"1950","sz":"0.5","oid":42,"timestamp":1700000000000}]"#,
            "allMids": #"{"ETH": "2000.0", "@1": "0.5"}"#,
            "spotMeta": Fixtures.spotMeta,
            "portfolio": Fixtures.portfolio,
            "userAbstraction": abstraction
        ]
        if includeBuilder {
            fixtures["perpDexs"] = Fixtures.perpDexs
            fixtures["clearinghouseState:xyz"] = Fixtures.xyzPerps
            fixtures["allMids:xyz"] = #"{"AAPL": "200.0"}"#
        }
        return HyperliquidSession(
            network: network,
            transport: SelectiveTransport(
                infoFixtures: fixtures,
                failingAddresses: failingAddresses,
                failAllMids: failAllMids
            )
        )
    }

    private func makeWalletData(
        address: String,
        fetchedAt: Date,
        perps: String = Fixtures.flatPerps,
        includeBuilder: Bool = false,
        abstraction: String = #""standard""#
    ) async throws -> WalletData {
        let s = session(perps: perps, includeBuilder: includeBuilder, abstraction: abstraction)
        let snapshot = try await s.info.snapshot(address: address)
        let portfolio = try await s.info.portfolio(address: address)
        return WalletData(snapshot: snapshot, portfolio: portfolio, fetchedAt: fetchedAt)
    }

    func testRoundTripPreservesSnapshotPortfolioAndOriginalTimestamp() async throws {
        let cache = makeCache()
        let ethPerps = Fixtures.flatPerps.replacingOccurrences(
            of: #""assetPositions": []"#,
            with: #""assetPositions": [{"type": "oneWay", "position": \#(Fixtures.longETHPosition)}]"#
        )
        let wallet = Wallet(name: "Main", address: addressA)
        let savedAt = Date(timeIntervalSince1970: 1_700_000_123.456)
        let original = try await makeWalletData(
            address: wallet.address,
            fetchedAt: savedAt,
            perps: ethPerps,
            includeBuilder: true,
            abstraction: #""unifiedAccount""#
        )

        cache.save([wallet.id: original], wallets: [wallet], network: .mainnet)

        let restored = try XCTUnwrap(cache.load(for: [wallet], network: .mainnet)[wallet.id])
        XCTAssertEqual(restored.fetchedAt.timeIntervalSince1970, savedAt.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(restored.value, original.value, accuracy: 1e-9)
        XCTAssertEqual(restored.snapshot.abstraction, .unifiedAccount)
        XCTAssertEqual(restored.snapshot.openPositions.count, 2)
        XCTAssertEqual(restored.snapshot.openOrders.map(\.oid), [42])
        XCTAssertEqual(restored.snapshot.spotUSDValue, original.snapshot.spotUSDValue, accuracy: 1e-9)
        XCTAssertEqual(restored.portfolio, original.portfolio)
        XCTAssertEqual(restored.dayChange?.amount, original.dayChange?.amount)

        let eth = try XCTUnwrap(restored.snapshot.openPositions.first { $0.isCore })
        XCTAssertEqual(restored.snapshot.mark(for: eth), 2000.0)
        let aapl = try XCTUnwrap(restored.snapshot.openPositions.first { $0.dex == "xyz" })
        XCTAssertEqual(restored.snapshot.mark(for: aapl), 200.0)
    }

    func testCacheExcludesFilesFromBackupAndStoresNoKeyMaterial() async throws {
        let cache = makeCache()
        let wallet = Wallet(name: "Main", address: addressA, keyAddedAt: Date())
        let data = try await makeWalletData(address: wallet.address, fetchedAt: Date(timeIntervalSince1970: 1_700_000_000))

        cache.save([wallet.id: data], wallets: [wallet], network: .mainnet)

        let fileURL = cache.fileURL(for: .mainnet)
        let fileValues = try fileURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        let dirValues = try cache.directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(fileValues.isExcludedFromBackup, true)
        XCTAssertEqual(dirValues.isExcludedFromBackup, true)

        let rawJSON = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertFalse(rawJSON.contains("agentKey"))
        XCTAssertFalse(rawJSON.contains("privateKey"))
        XCTAssertFalse(rawJSON.contains("keyAddedAt"))
    }

    func testNetworkIsolationAndMismatchedNetworkFileRejection() async throws {
        let cache = makeCache()
        let wallet = Wallet(name: "Main", address: addressA)
        let mainnetTime = Date(timeIntervalSince1970: 1_700_000_100)
        let testnetTime = Date(timeIntervalSince1970: 1_700_000_200)
        let mainnetData = try await makeWalletData(address: wallet.address, fetchedAt: mainnetTime)
        let testnetData = try await makeWalletData(address: wallet.address, fetchedAt: testnetTime)

        cache.save([wallet.id: mainnetData], wallets: [wallet], network: .mainnet)
        cache.save([wallet.id: testnetData], wallets: [wallet], network: .testnet)

        XCTAssertEqual(cache.load(for: [wallet], network: .mainnet)[wallet.id]?.fetchedAt, mainnetTime)
        XCTAssertEqual(cache.load(for: [wallet], network: .testnet)[wallet.id]?.fetchedAt, testnetTime)

        // Copying testnet's payload over mainnet's filename must be rejected and cleaned up.
        let testnetBytes = try Data(contentsOf: cache.fileURL(for: .testnet))
        try testnetBytes.write(to: cache.fileURL(for: .mainnet))

        XCTAssertTrue(cache.load(for: [wallet], network: .mainnet).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.fileURL(for: .mainnet).path))
    }

    func testWalletIdentityMismatchAndRemovalPruningAcrossNetworks() async throws {
        let cache = makeCache()
        let walletA = Wallet(name: "A", address: addressA)
        let walletB = Wallet(name: "B", address: addressB)
        let dataA = try await makeWalletData(address: walletA.address, fetchedAt: Date(timeIntervalSince1970: 1_700_000_100))
        let dataB = try await makeWalletData(address: walletB.address, fetchedAt: Date(timeIntervalSince1970: 1_700_000_200))

        cache.save([walletA.id: dataA, walletB.id: dataB], wallets: [walletA, walletB], network: .mainnet)
        cache.save([walletA.id: dataA, walletB.id: dataB], wallets: [walletA, walletB], network: .testnet)

        // Same UUID with a different address must not restore the old wallet's snapshot.
        let reassignedA = Wallet(id: walletA.id, name: "A", address: addressB)
        XCTAssertNil(cache.load(for: [reassignedA], network: .mainnet)[walletA.id])

        let store = WalletDataStore(cache: cache)
        store.restore(wallets: [walletA, walletB], network: .testnet)
        store.syncWallets([walletA])
        XCTAssertNil(store.data[walletB.id])
        XCTAssertFalse(store.isSaved(walletB))
        XCTAssertEqual(Set(cache.load(for: [walletA, walletB], network: .mainnet).keys), [walletA.id])
        XCTAssertEqual(Set(cache.load(for: [walletA, walletB], network: .testnet).keys), [walletA.id])

        store.syncWallets([])
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.fileURL(for: .mainnet).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.fileURL(for: .testnet).path))
    }

    func testCorruptOrUnsupportedVersionCacheIsDiscardedCleanly() throws {
        let cache = makeCache()
        let wallet = Wallet(name: "Main", address: addressA)
        try FileManager.default.createDirectory(at: cache.directory, withIntermediateDirectories: true)

        let url = cache.fileURL(for: .mainnet)
        try Data("not valid json {{{".utf8).write(to: url)
        XCTAssertTrue(cache.load(for: [wallet], network: .mainnet).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        try Data(#"{"version":999,"network":"mainnet","entries":[]}"#.utf8).write(to: url)
        XCTAssertTrue(cache.load(for: [wallet], network: .mainnet).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testWarmLaunchShowsSavedAsNonLiveBlocksTradingAndClearsOnSuccess() async throws {
        let cache = makeCache()
        let wallet = Wallet(name: "Main", address: addressA)
        let savedAt = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) - 720)
        let savedData = try await makeWalletData(address: wallet.address, fetchedAt: savedAt)
        cache.save([wallet.id: savedData], wallets: [wallet], network: .testnet)

        // Reopen into a fresh store: saved figures appear immediately but are never live or tradeable.
        let store = WalletDataStore(cache: cache)
        store.restore(wallets: [wallet], network: .testnet)

        XCTAssertTrue(store.hasData)
        XCTAssertEqual(try XCTUnwrap(store.updatedAt).timeIntervalSince1970,
                       savedAt.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertTrue(store.isSaved(wallet))
        XCTAssertTrue(store.isStale(wallet))
        XCTAssertEqual(store.staleIDs, [wallet.id])
        XCTAssertTrue(store.liveMids.isEmpty)
        XCTAssertEqual(store.dashboardSyncState(for: [wallet]), .savedRefreshing)

        // Live WebSocket mids must not reprice unverified saved snapshots.
        store.apply(coreMids: ["ETH": 9999, "@1": 50.0], network: .testnet)
        XCTAssertEqual(store.data[wallet.id]?.value, savedData.value)

        // A live refresh succeeds: clears saved state, unlocks trading, and updates timestamp.
        await store.load(wallets: [wallet], session: session(network: .testnet))
        XCTAssertEqual(store.state, .loaded)
        XCTAssertFalse(store.isSaved(wallet))
        XCTAssertFalse(store.isStale(wallet))
        XCTAssertEqual(store.dashboardSyncState(for: [wallet]), .live)
        XCTAssertGreaterThan(try XCTUnwrap(store.updatedAt), savedAt)
    }

    func testSavedLaunchRefreshFailureEntersSavedRefreshFailedThenClearsOnSuccess() async throws {
        let cache = makeCache()
        let wallet = Wallet(name: "Main", address: addressA)
        let savedAt = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) - 720)
        let savedData = try await makeWalletData(address: wallet.address, fetchedAt: savedAt)
        cache.save([wallet.id: savedData], wallets: [wallet], network: .testnet)

        let store = WalletDataStore(cache: cache)
        store.restore(wallets: [wallet], network: .testnet)

        await store.load(
            wallets: [wallet],
            session: session(network: .testnet, failingAddresses: [wallet.address], failAllMids: true)
        )

        guard case .failed = store.state else {
            return XCTFail("Expected .failed when saved refresh fails, got \(store.state)")
        }
        XCTAssertTrue(store.hasData)
        XCTAssertEqual(try XCTUnwrap(store.updatedAt).timeIntervalSince1970,
                       savedAt.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertTrue(store.isSaved(wallet))
        XCTAssertTrue(store.isStale(wallet))
        XCTAssertEqual(store.dashboardSyncState(for: [wallet]), .savedRefreshFailed)

        // Retry succeeds: clears notice and saved marker.
        await store.load(wallets: [wallet], session: session(network: .testnet))
        XCTAssertEqual(store.state, .loaded)
        XCTAssertFalse(store.isSaved(wallet))
        XCTAssertFalse(store.isStale(wallet))
        XCTAssertEqual(store.dashboardSyncState(for: [wallet]), .live)
    }

    func testPartialFailureDuringSavedLaunchUsesPartialFailureState() async throws {
        let cache = makeCache()
        let walletA = Wallet(name: "Main", address: addressA)
        let walletB = Wallet(name: "Vault", address: addressB)
        let savedAt = Date().addingTimeInterval(-720)
        let savedA = try await makeWalletData(address: walletA.address, fetchedAt: savedAt)
        let savedB = try await makeWalletData(address: walletB.address, fetchedAt: savedAt)
        cache.save([walletA.id: savedA, walletB.id: savedB], wallets: [walletA, walletB], network: .testnet)

        let store = WalletDataStore(cache: cache)
        store.restore(wallets: [walletA, walletB], network: .testnet)

        await store.load(
            wallets: [walletA, walletB],
            session: session(network: .testnet, failingAddresses: [walletB.address])
        )

        XCTAssertEqual(store.state, .loaded)
        XCTAssertFalse(store.isStale(walletA))
        XCTAssertTrue(store.isStale(walletB))
        XCTAssertTrue(store.isSaved(walletB))
        if case .partialFailure(let issues) = store.dashboardSyncState(for: [walletA, walletB]) {
            XCTAssertEqual(issues.stale, [walletB])
            XCTAssertEqual(issues.missing, [])
        } else {
            XCTFail("Expected .partialFailure when one wallet refreshed and one failed")
        }

        // Wallet B's original timestamp must still be preserved on disk alongside live Wallet A.
        let reloaded = cache.load(for: [walletA, walletB], network: .testnet)
        XCTAssertEqual(reloaded[walletB.id]?.fetchedAt.timeIntervalSince1970 ?? 0,
                       savedAt.timeIntervalSince1970, accuracy: 0.001)
    }

    func testSavedPlusMissingWalletBothFailingReportsMissingWallet() async throws {
        let cache = makeCache()
        let savedWallet = Wallet(name: "Main", address: addressA)
        let newWallet = Wallet(name: "New", address: addressB)
        let savedA = try await makeWalletData(address: savedWallet.address, fetchedAt: Date().addingTimeInterval(-720))
        cache.save([savedWallet.id: savedA], wallets: [savedWallet], network: .testnet)

        let store = WalletDataStore(cache: cache)
        store.restore(wallets: [savedWallet, newWallet], network: .testnet)
        XCTAssertEqual(store.dashboardSyncState(for: [savedWallet, newWallet]), .savedRefreshing)

        await store.load(
            wallets: [savedWallet, newWallet],
            session: session(network: .testnet, failingAddresses: [savedWallet.address, newWallet.address])
        )

        if case .partialFailure(let issues) = store.dashboardSyncState(for: [savedWallet, newWallet]) {
            XCTAssertEqual(issues.stale, [savedWallet])
            XCTAssertEqual(issues.missing, [newWallet])
        } else {
            XCTFail("Expected .partialFailure so missing wallet exclusion is reported")
        }
    }

    func testLiveFetchSupersedesSavedDataEvenWithFutureSavedTimestamp() async throws {
        let cache = makeCache()
        let wallet = Wallet(name: "Main", address: addressA)
        let futureTime = Date().addingTimeInterval(3600)
        let savedData = try await makeWalletData(address: wallet.address, fetchedAt: futureTime)
        cache.save([wallet.id: savedData], wallets: [wallet], network: .testnet)

        let store = WalletDataStore(cache: cache)
        store.restore(wallets: [wallet], network: .testnet)
        XCTAssertTrue(store.isSaved(wallet))

        await store.load(wallets: [wallet], session: session(network: .testnet))
        XCTAssertFalse(store.isSaved(wallet))
        XCTAssertFalse(store.isStale(wallet))
        XCTAssertLessThan(try XCTUnwrap(store.updatedAt), futureTime)
    }

    func testSingleWalletRefreshUpdatesCacheWithoutDroppingOtherWallets() async throws {
        let cache = makeCache()
        let walletA = Wallet(name: "Main", address: addressA)
        let walletB = Wallet(name: "Vault", address: addressB)
        let savedAt = Date().addingTimeInterval(-720)
        let savedA = try await makeWalletData(address: walletA.address, fetchedAt: savedAt)
        let savedB = try await makeWalletData(address: walletB.address, fetchedAt: savedAt)
        cache.save([walletA.id: savedA, walletB.id: savedB], wallets: [walletA, walletB], network: .testnet)

        let store = WalletDataStore(cache: cache)
        store.restore(wallets: [walletA, walletB], network: .testnet)

        try await store.refresh(walletA, session: session(network: .testnet))

        XCTAssertFalse(store.isSaved(walletA))
        XCTAssertTrue(store.isSaved(walletB))
        // Still showing saved data for Vault, so dashboard remains in savedRefreshing until Vault refreshes.
        XCTAssertEqual(store.dashboardSyncState(for: [walletA, walletB]), .savedRefreshing)

        let onDisk = cache.load(for: [walletA, walletB], network: .testnet)
        XCTAssertEqual(Set(onDisk.keys), [walletA.id, walletB.id])
        XCTAssertGreaterThan(try XCTUnwrap(onDisk[walletA.id]?.fetchedAt), savedAt)
        XCTAssertEqual(onDisk[walletB.id]?.fetchedAt.timeIntervalSince1970 ?? 0,
                       savedAt.timeIntervalSince1970, accuracy: 0.001)
    }

    func testColdStartWithEmptyCacheReportsFailureWithoutData() async {
        let cache = makeCache()
        let wallet = Wallet(name: "Main", address: addressA)
        let store = WalletDataStore(cache: cache)
        store.restore(wallets: [wallet], network: .testnet)

        XCTAssertFalse(store.hasData)
        XCTAssertEqual(store.dashboardSyncState(for: [wallet]), .live)

        await store.load(
            wallets: [wallet],
            session: session(network: .testnet, failingAddresses: [wallet.address], failAllMids: true)
        )
        guard case .failed = store.state else {
            return XCTFail("Expected .failed on cold start failure")
        }
        XCTAssertFalse(store.hasData)
    }

    func testPreloadKeepsDataEmptyUntilRestoreThenHydratesFromPreloadedBuffer() async throws {
        let cache = makeCache()
        let wallet = Wallet(name: "Main", address: addressA)
        let savedAt = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) - 600)
        let savedData = try await makeWalletData(address: wallet.address, fetchedAt: savedAt)
        cache.save([wallet.id: savedData], wallets: [wallet], network: .testnet)

        let store = WalletDataStore(cache: cache)
        store.preload(wallets: [wallet], network: .testnet)

        // While locked, preloading must not expose wallet data.
        XCTAssertFalse(store.hasData)

        // Wait briefly for the background preload task to finish, then delete the disk file
        // to prove `restore` serves from the preloaded buffer without touching disk.
        try await Task.sleep(for: .milliseconds(100))
        try FileManager.default.removeItem(at: cache.fileURL(for: .testnet))

        store.restore(wallets: [wallet], network: .testnet)
        XCTAssertTrue(store.hasData)
        XCTAssertEqual(store.data[wallet.id]?.value, savedData.value)
        XCTAssertTrue(store.isSaved(wallet))
    }

    func testLoadStreamsFastWalletAndDeduplicatesSharedMidsRequests() async throws {
        actor RequestCounter {
            var counts: [String: Int] = [:]
            func record(_ key: String) { counts[key, default: 0] += 1 }
            func count(for key: String) -> Int { counts[key, default: 0] }
        }

        struct CountingDelayedTransport: HTTPTransport {
            let infoFixtures: [String: String]
            let slowAddress: String
            let counter: RequestCounter

            func post(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                let body = request.httpBody
                    .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                let type = body["type"] as? String ?? ""
                let dex = body["dex"] as? String
                let key = dex.map { "\(type):\($0)" } ?? type
                await counter.record(key)

                if body["user"] as? String == slowAddress && type == "portfolio" {
                    try await Task.sleep(for: .milliseconds(180))
                }
                let fixture = infoFixtures[key] ?? infoFixtures[type] ?? "{}"
                let http = HTTPURLResponse(url: request.url!, statusCode: 200,
                                           httpVersion: nil, headerFields: nil)!
                return (Data(fixture.utf8), http)
            }
        }

        let cache = makeCache()
        let fastWallet = Wallet(name: "Fast", address: addressA)
        let slowWallet = Wallet(name: "Slow", address: addressB)
        let savedAt = Date().addingTimeInterval(-300)
        let savedFast = try await makeWalletData(address: fastWallet.address, fetchedAt: savedAt, includeBuilder: true)
        let savedSlow = try await makeWalletData(address: slowWallet.address, fetchedAt: savedAt, includeBuilder: true)
        cache.save([fastWallet.id: savedFast, slowWallet.id: savedSlow], wallets: [fastWallet, slowWallet], network: .testnet)

        let counter = RequestCounter()
        let fixtures: [String: String] = [
            "clearinghouseState": Fixtures.flatPerps,
            "spotClearinghouseState": Fixtures.spotWithPURR,
            "frontendOpenOrders": "[]",
            "allMids": #"{"ETH": "2000.0", "@1": "0.5"}"#,
            "spotMeta": Fixtures.spotMeta,
            "portfolio": Fixtures.portfolio,
            "userAbstraction": #""standard""#,
            "perpDexs": Fixtures.perpDexs,
            "clearinghouseState:xyz": Fixtures.xyzPerps,
            "allMids:xyz": #"{"AAPL": "200.0"}"#
        ]
        let session = HyperliquidSession(
            network: .testnet,
            transport: CountingDelayedTransport(infoFixtures: fixtures, slowAddress: slowWallet.address, counter: counter)
        )

        let store = WalletDataStore(cache: cache)
        store.restore(wallets: [fastWallet, slowWallet], network: .testnet)

        var sawFastLiveWhileSlowStillSaved = false
        let cancellable = store.$savedIDs.sink { saved in
            if !saved.contains(fastWallet.id) && saved.contains(slowWallet.id) {
                sawFastLiveWhileSlowStillSaved = true
            }
        }
        await store.load(wallets: [fastWallet, slowWallet], session: session)
        _ = cancellable

        XCTAssertTrue(sawFastLiveWhileSlowStillSaved)
        XCTAssertEqual(store.state, .loaded)
        XCTAssertTrue(store.savedIDs.isEmpty)
        let coreMidsCalls = await counter.count(for: "allMids")
        let xyzMidsCalls = await counter.count(for: "allMids:xyz")
        XCTAssertEqual(coreMidsCalls, 1)
        XCTAssertEqual(xyzMidsCalls, 1)
    }
}
