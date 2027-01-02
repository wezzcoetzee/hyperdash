import Foundation

/// Persists each network's latest successful wallet snapshots and portfolios
/// locally for immediate display on relaunch. Stores public account data only
/// (never agent keys) with complete file protection and backup exclusion.
struct DashboardCache: @unchecked Sendable {
    private struct Envelope: Codable {
        static let currentVersion = 1
        let version: Int
        let network: HyperliquidNetwork
        let entries: [Entry]
    }

    private struct Entry: Codable {
        let walletID: UUID
        let address: String
        let data: WalletData
    }

    let directory: URL
    private let fileManager: FileManager

    init(directory: URL = DashboardCache.defaultDirectory(), fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
    }

    static func defaultDirectory(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base.appendingPathComponent("DashboardCache", isDirectory: true)
    }

    func fileURL(for network: HyperliquidNetwork) -> URL {
        directory.appendingPathComponent("\(network.rawValue).json", isDirectory: false)
    }

    func load(for wallets: [Wallet], network: HyperliquidNetwork) -> [UUID: WalletData] {
        guard !wallets.isEmpty, let envelope = readEnvelope(for: network) else { return [:] }
        let expected = expectedAddresses(for: wallets)
        var restored: [UUID: WalletData] = [:]
        for entry in envelope.entries {
            guard expected[entry.walletID] == Wallet.normalize(entry.address),
                  entry.data.fetchedAt.timeIntervalSince1970.isFinite else { continue }
            if let existing = restored[entry.walletID], existing.fetchedAt >= entry.data.fetchedAt {
                continue
            }
            restored[entry.walletID] = entry.data
        }
        return restored
    }

    func save(_ data: [UUID: WalletData], wallets: [Wallet], network: HyperliquidNetwork) {
        let entries = wallets.compactMap { wallet -> Entry? in
            guard let walletData = data[wallet.id] else { return nil }
            return Entry(walletID: wallet.id, address: Wallet.normalize(wallet.address), data: walletData)
        }
        write(entries: entries, for: network)
    }

    func upsert(_ walletData: WalletData, wallet: Wallet, network: HyperliquidNetwork) {
        var entries = readEnvelope(for: network)?.entries ?? []
        entries.removeAll { $0.walletID == wallet.id }
        entries.append(Entry(walletID: wallet.id, address: Wallet.normalize(wallet.address), data: walletData))
        write(entries: entries, for: network)
    }

    func prune(keeping wallets: [Wallet]) {
        let expected = expectedAddresses(for: wallets)
        for network in HyperliquidNetwork.allCases {
            let url = fileURL(for: network)
            guard fileManager.fileExists(atPath: url.path) else { continue }
            if expected.isEmpty {
                try? fileManager.removeItem(at: url)
                continue
            }
            guard let envelope = readEnvelope(for: network) else { continue }
            let kept = envelope.entries.filter {
                expected[$0.walletID] == Wallet.normalize($0.address)
            }
            if kept.count != envelope.entries.count {
                write(entries: kept, for: network)
            }
        }
    }

    private func readEnvelope(for network: HyperliquidNetwork) -> Envelope? {
        let url = fileURL(for: network)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        guard let raw = try? Data(contentsOf: url) else { return nil }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: raw),
              envelope.version == Envelope.currentVersion,
              envelope.network == network else {
            try? fileManager.removeItem(at: url)
            return nil
        }
        return envelope
    }

    private func write(entries: [Entry], for network: HyperliquidNetwork) {
        let url = fileURL(for: network)
        guard !entries.isEmpty else {
            try? fileManager.removeItem(at: url)
            return
        }
        do {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.complete]
            )
            excludeFromBackup(directory)
            let envelope = Envelope(version: Envelope.currentVersion, network: network, entries: entries)
            let encoded = try JSONEncoder().encode(envelope)
            try encoded.write(to: url, options: [.atomic, .completeFileProtection])
            excludeFromBackup(url)
        } catch {
            // Persistence is best-effort; live in-memory state stays authoritative.
        }
    }

    private func expectedAddresses(for wallets: [Wallet]) -> [UUID: String] {
        var map: [UUID: String] = [:]
        for wallet in wallets {
            map[wallet.id] = Wallet.normalize(wallet.address)
        }
        return map
    }

    private func excludeFromBackup(_ url: URL) {
        var mutable = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutable.setResourceValues(values)
    }
}
