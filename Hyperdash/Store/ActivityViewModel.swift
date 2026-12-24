import Foundation

/// Months are fetched once and cached per network, so a network switch can
/// never serve another network's numbers.
@MainActor
final class ActivityViewModel: ObservableObject {
    enum MonthState: Equatable {
        case loading
        case loaded(ActivityMonth)
        case failed
    }

    private struct Key: Hashable {
        let network: HyperliquidNetwork
        let month: Date
    }

    let wallet: Wallet
    let calendar: Calendar
    private let now: () -> Date

    /// Caps how many historical months stay resident in memory at once so
    /// browsing back through a busy account's history doesn't grow RAM unboundedly.
    private static let maxCachedMonths = 6
    private var cacheOrder: [Key] = []

    @Published private(set) var month: Date
    @Published var selectedDay: Date?
    @Published private var months: [Key: ActivityMonth] = [:]
    @Published private var failedMonths: Set<Key> = []

    init(wallet: Wallet, calendar: Calendar = .current, now: @escaping () -> Date = Date.init) {
        self.wallet = wallet
        self.calendar = calendar
        self.now = now
        let current = calendar.dateInterval(of: .month, for: now())?.start ?? now()
        month = current
        selectedDay = calendar.startOfDay(for: now())
    }

    var currentMonthStart: Date {
        calendar.dateInterval(of: .month, for: now())?.start ?? month
    }

    var isCurrentMonth: Bool { month == currentMonthStart }

    func state(for monthStart: Date, network: HyperliquidNetwork) -> MonthState {
        let key = Key(network: network, month: monthStart)
        if let loaded = months[key] { return .loaded(loaded) }
        return failedMonths.contains(key) ? .failed : .loading
    }

    func step(by delta: Int, network: HyperliquidNetwork) {
        guard let next = calendar.date(byAdding: .month, value: delta, to: month),
              next <= currentMonthStart else { return }
        month = next
        selectedDay = defaultSelection(in: next, network: network)
    }

    /// Today in the current month; otherwise the latest day with fills once they load.
    private func defaultSelection(in monthStart: Date, network: HyperliquidNetwork) -> Date? {
        if monthStart == currentMonthStart { return calendar.startOfDay(for: now()) }
        if case .loaded(let loaded) = state(for: monthStart, network: network) { return loaded.days.keys.max() }
        return nil
    }

    /// `force` refetches while keeping the old numbers on screen, so
    /// pull-to-refresh never blanks the calendar.
    func load(_ monthStart: Date, session: HyperliquidSession, force: Bool = false) async {
        let network = session.network
        let key = Key(network: network, month: monthStart)
        if months[key] != nil, !force {
            touchCache(key)
            return
        }
        failedMonths.remove(key)

        let window = ActivityMonth.fetchWindowMs(containing: monthStart, calendar: calendar)
        do {
            let fills = try await session.info.fills(
                address: wallet.address, startMs: window.start, endMs: window.end)
            guard !Task.isCancelled else { return }
            months[key] = ActivityMonth(fills: fills, containing: monthStart, calendar: calendar)
            touchCache(key)
            evictIfNeeded(keeping: Key(network: network, month: currentMonthStart))
            if monthStart == month, selectedDay == nil {
                selectedDay = defaultSelection(in: monthStart, network: network)
            }
        } catch {
            guard !Task.isCancelled else { return }
            if months[key] == nil { failedMonths.insert(key) }
        }
    }

    private func touchCache(_ key: Key) {
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
    }

    private func evictIfNeeded(keeping currentKey: Key) {
        while months.count > Self.maxCachedMonths,
              let oldestIndex = cacheOrder.firstIndex(where: { $0 != currentKey }) {
            let evicted = cacheOrder.remove(at: oldestIndex)
            months.removeValue(forKey: evicted)
        }
    }
}
