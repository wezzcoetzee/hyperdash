import SwiftUI
import Charts

struct NextFundingCountdownView: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            Text(FundingSchedule.nextPaymentLabel(from: context.date))
                .fontWeight(.medium)
                .monospacedDigit()
                .foregroundStyle(Theme.mint)
        }
    }
}

/// Perpetual funding detail: current hourly rate, payer direction, shared hourly
/// settlement countdown, and a 24H / 7D / 30D history chart with window average.
struct AssetFundingSection: View {
    let coin: String
    var prefetchedStats: Loadable<CoinStats>? = nil
    var retryPrefetchedStats: (() -> Void)? = nil

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.scenePhase) private var phase
    @State private var fetchedStats: Loadable<CoinStats?> = .loading
    @State private var history: Loadable<[FundingRatePoint]> = .loading
    @State private var range: FundingHistoryRange = .day
    @State private var scrubbed: FundingRatePoint?
    @State private var statsAttempt = 0
    @State private var historyAttempt = 0

    private static let plotHeight: CGFloat = 150

    private struct StatsRequest: Equatable {
        let coin: String
        let network: HyperliquidNetwork
        let phase: ScenePhase
        let attempt: Int
    }

    private struct HistoryRequest: Hashable {
        let coin: String
        let range: FundingHistoryRange
        let network: HyperliquidNetwork
        let attempt: Int
    }

    private var summary: FundingHistorySummary? {
        history.value.flatMap(FundingHistorySummary.init(points:))
    }

    var body: some View {
        if Market.isPerp(coin) {
            Section("Funding") {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    plot
                    ChartRangePicker(selection: $range, options: FundingHistoryRange.allCases)
                }
                .buttonStyle(.borderless)
                .padding(.vertical, 4)
            }
            .listRowBackground(Theme.surface)
            .task(id: StatsRequest(coin: coin, network: settings.network, phase: phase, attempt: statsAttempt)) {
                guard prefetchedStats == nil, phase == .active else { return }
                await loadStatsLoop()
            }
            .task(id: HistoryRequest(coin: coin, range: range, network: settings.network, attempt: historyAttempt)) {
                await loadHistory()
            }
            .onChange(of: range) { _, _ in scrubbed = nil }
        }
    }

    private enum CurrentRateState {
        case loading
        case failed
        case unavailable
        case loaded(Double)
    }

    private var currentRateState: CurrentRateState {
        if let prefetchedStats {
            switch prefetchedStats {
            case .loading: return .loading
            case .failed: return .failed
            case .loaded(let stats):
                return stats.hourlyFunding.map { .loaded($0) } ?? .unavailable
            }
        }
        switch fetchedStats {
        case .loading: return .loading
        case .failed: return .failed
        case .loaded(let stats):
            return stats?.hourlyFunding.map { .loaded($0) } ?? .unavailable
        }
    }

    @ViewBuilder
    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                if let scrubbed {
                    Text(Format.fundingRate(scrubbed.rate))
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                    Text("\(FundingDirection(hourlyRate: scrubbed.rate).label) · \(scrubbed.time.formatted(Self.scrubDateFormat(for: range)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    switch currentRateState {
                    case .loading:
                        Text("+0.00125% / 1h")
                            .font(.title3.weight(.bold))
                            .monospacedDigit()
                            .redacted(reason: .placeholder)
                        Text("Longs pay shorts")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .redacted(reason: .placeholder)
                    case .failed:
                        ChartRetryRow(message: "Couldn’t load current funding.") {
                            if let retryPrefetchedStats { retryPrefetchedStats() }
                            else { statsAttempt += 1 }
                        }
                    case .unavailable:
                        Text("Rate unavailable")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    case .loaded(let rate):
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(Format.fundingRate(rate))
                                .font(.title3.weight(.bold))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                            Text("/ 1h")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(FundingDirection(hourlyRate: rate).label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                NextFundingCountdownView()
                    .font(.caption)
                if let summary {
                    Text("\(range.label) avg \(Format.fundingRate(summary.averageRate))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var plot: some View {
        switch history {
        case .loading:
            ChartPlaceholder().frame(height: Self.plotHeight)
        case .failed:
            ChartRetryRow(message: "Couldn’t load funding history.") { historyAttempt += 1 }
                .frame(maxWidth: .infinity, minHeight: Self.plotHeight)
        case .loaded:
            if let summary {
                FundingHistoryChart(summary: summary, range: range, scrubbed: $scrubbed)
                    .frame(height: Self.plotHeight)
            } else {
                Text("No funding history yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: Self.plotHeight)
            }
        }
    }

    private func loadStatsLoop() async {
        if case .loaded = fetchedStats {} else { fetchedStats = .loading }
        while !Task.isCancelled {
            do {
                let loaded = try await settings.session.info.coinStats(coin: coin)
                if !Task.isCancelled { fetchedStats = .loaded(loaded) }
            } catch {
                if !Task.isCancelled { fetchedStats = .failed }
            }
            try? await Task.sleep(for: .seconds(60))
        }
    }

    private func loadHistory() async {
        history = .loading
        scrubbed = nil
        do {
            let loaded = try await settings.session.info.fundingHistory(coin: coin, range: range)
            if !Task.isCancelled { history = .loaded(loaded) }
        } catch {
            if !Task.isCancelled { history = .failed }
        }
    }

    static func scrubDateFormat(for range: FundingHistoryRange) -> Date.FormatStyle {
        switch range {
        case .day: return .dateTime.hour().minute()
        case .week: return .dateTime.weekday(.abbreviated).hour().minute()
        case .month: return .dateTime.month(.abbreviated).day().hour()
        }
    }
}

private struct FundingHistoryChart: View {
    let summary: FundingHistorySummary
    let range: FundingHistoryRange
    @Binding var scrubbed: FundingRatePoint?

    var body: some View {
        let frame = Frame(summary: summary)
        Chart {
            if frame.yDomain.contains(0) {
                RuleMark(y: .value("Zero", 0))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 4]))
                    .foregroundStyle(Color.secondary.opacity(0.35))
            }

            RuleMark(y: .value("Average", frame.yDomain.clamping(summary.averageRate)))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .foregroundStyle(Theme.mint.opacity(0.55))

            if summary.points.count == 1, let only = summary.points.first {
                PointMark(x: .value("Time", only.time), y: .value("Rate", frame.yDomain.clamping(only.rate)))
                    .symbolSize(49)
                    .foregroundStyle(Theme.mint)
            } else {
                ForEach(summary.points) { point in
                    LineMark(x: .value("Time", point.time), y: .value("Rate", frame.yDomain.clamping(point.rate)))
                        .interpolationMethod(.linear)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(Theme.mint)
                }
            }

            if summary.high.rate != summary.low.rate {
                ChartMarks.extremeLabel(
                    at: summary.high.time,
                    y: frame.yDomain.clamping(summary.high.rate),
                    position: .top,
                    text: Format.fundingRate(summary.high.rate)
                )
                ChartMarks.extremeLabel(
                    at: summary.low.time,
                    y: frame.yDomain.clamping(summary.low.rate),
                    position: .bottom,
                    text: Format.fundingRate(summary.low.rate)
                )
            }

            if let scrubbed {
                let y = frame.yDomain.clamping(scrubbed.rate)
                RuleMark(x: .value("Time", scrubbed.time))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Color.secondary.opacity(0.35))
                PointMark(x: .value("Time", scrubbed.time), y: .value("Rate", y))
                    .symbolSize(169)
                    .foregroundStyle(Theme.surface)
                PointMark(x: .value("Time", scrubbed.time), y: .value("Rate", y))
                    .symbolSize(81)
                    .foregroundStyle(Theme.mint)
            }
        }
        .chartXScale(domain: frame.xDomain)
        .chartYScale(domain: frame.yDomain)
        .chartPlotStyle { $0.clipped() }
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(date, format: frame.axisFormat)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { drag in
                                guard let plotFrame = proxy.plotFrame else { return }
                                let x = drag.location.x - geo[plotFrame].origin.x
                                guard let date: Date = proxy.value(atX: x) else { return }
                                scrubbed = summary.points.min {
                                    abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date))
                                }
                            }
                            .onEnded { _ in scrubbed = nil }
                    )
            }
        }
        .sensoryFeedback(.selection, trigger: scrubbed?.time)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Funding history chart"))
        .accessibilityValue(Text(verbatim: accessibilitySummary))
    }

    private var accessibilitySummary: String {
        "\(range.accessibilityLabel) average \(Format.fundingRate(summary.averageRate)), "
            + "high \(Format.fundingRate(summary.high.rate)), "
            + "low \(Format.fundingRate(summary.low.rate))"
    }

    private struct Frame {
        let xDomain: ClosedRange<Date>
        let yDomain: ClosedRange<Double>

        init(summary: FundingHistorySummary) {
            if let first = summary.points.first?.time, let last = summary.points.last?.time, first < last {
                xDomain = first...last
            } else {
                let anchor = summary.points.first?.time ?? Date()
                xDomain = anchor.addingTimeInterval(-1800)...anchor.addingTimeInterval(1800)
            }

            let lo = min(summary.low.rate, summary.averageRate)
            let hi = max(summary.high.rate, summary.averageRate)
            let pad = hi > lo ? (hi - lo) * 0.15 : max(abs(hi) * 0.25, 0.00001)
            yDomain = (lo - pad)...(hi + pad)
        }

        var axisFormat: Date.FormatStyle {
            let span = xDomain.upperBound.timeIntervalSince(xDomain.lowerBound)
            switch span {
            case ..<(2 * 86_400): return .dateTime.hour()
            case ..<(8 * 86_400): return .dateTime.weekday(.abbreviated)
            default: return .dateTime.month(.abbreviated).day()
            }
        }
    }
}
