import SwiftUI
import Charts

struct TidalTrend: View {
    let points: [PortfolioPoint]
    let color: Color
    var filled = false

    var body: some View {
        let low = points.map(\.value).min() ?? 0
        let high = points.map(\.value).max() ?? 0
        let padding = high == low ? 1 : (high - low) * 0.08
        let domain = (low - padding)...(high + padding)
        Chart {
            if let first = points.first {
                RuleMark(y: .value("Start", first.value))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4])).foregroundStyle(color.opacity(0.35))
            }
            ForEach(points, id: \.date) { point in
                if filled {
                    AreaMark(x: .value("Time", point.date), yStart: .value("Base", domain.lowerBound),
                             yEnd: .value("Value", point.value))
                        .foregroundStyle(LinearGradient(colors: [color.opacity(0.48), color.opacity(0.01)],
                                                        startPoint: .top, endPoint: .bottom))
                }
                LineMark(x: .value("Time", point.date), y: .value("Value", point.value))
                    .lineStyle(StrokeStyle(lineWidth: filled ? 2.5 : 1.8, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(color)
            }
            if let last = points.last {
                PointMark(x: .value("Time", last.date), y: .value("Value", last.value))
                    .symbolSize(filled ? 38 : 14).foregroundStyle(color)
            }
        }
        .chartYScale(domain: domain)
        .chartXAxis(.hidden).chartYAxis(.hidden).accessibilityHidden(true)
    }
}
