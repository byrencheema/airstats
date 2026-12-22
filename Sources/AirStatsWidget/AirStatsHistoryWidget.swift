import WidgetKit
import SwiftUI
import Charts
import AirStatKit

struct AirStatsHistoryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.airstat.AirStats.history",
                            provider: AirStatsTimelineProvider()) { entry in
            AirStatsHistoryView(entry: entry)
                .airStatsWidgetBackground()
        }
        .configurationDisplayName("AirStats History")
        .description("CPU, GPU, and memory over the last 60 minutes.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct AirStatsHistoryView: View {
    var entry: AirStatsEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        if let snapshot = entry.snapshot {
            switch family {
            case .systemSmall: small(snapshot)
            case .systemLarge: large(snapshot)
            default: medium(snapshot)
            }
        } else {
            WidgetEmptyState()
        }
    }

    private func small(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header(snapshot, compact: true)
            historyChart(snapshot, height: 72, showsLegend: false)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func medium(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header(snapshot, compact: false)
            historyChart(snapshot, height: 96, showsLegend: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func large(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header(snapshot, compact: false)
            historyChart(snapshot, height: 168, showsLegend: true)
            summary(snapshot)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func header(_ snapshot: WidgetSnapshot, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Last 60 min")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: compact ? 8 : 14) {
                current("CPU", snapshot.cpuBusy, tint: .cpu)
                current("GPU", snapshot.gpuUtilization, tint: .gpu)
                current("RAM", snapshot.memoryUsedFraction, tint: .memory)
                Spacer(minLength: 0)
            }
        }
    }

    private func current(_ title: String, _ fraction: Double?, tint: WidgetMetricTint) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(renderingMode == .fullColor ? tint.color : .primary)
                .frame(width: 6, height: 6)
                .widgetAccentable()
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(fraction.map(WidgetFormat.percent) ?? WidgetFormat.missing())
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.primary)
        }
    }

    @ViewBuilder
    private func historyChart(_ snapshot: WidgetSnapshot, height: CGFloat, showsLegend: Bool) -> some View {
        let points = chartPoints(snapshot.history)
        if points.count >= 2 {
            Chart(points) { point in
                LineMark(
                    x: .value("Time", point.date),
                    y: .value(point.series, point.value)
                )
                .foregroundStyle(by: .value("Series", point.series))
                .interpolationMethod(.catmullRom)
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            .chartYScale(domain: 0...1)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(values: [0, 1]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(.primary.opacity(0.12))
                    AxisValueLabel {
                        if let fraction = value.as(Double.self) {
                            Text(WidgetFormat.percent(fraction))
                                .font(.system(size: 9).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .chartLegend(showsLegend ? .visible : .hidden)
            .chartForegroundStyleScale(chartColors)
            .chartPlotStyle { plot in
                plot.background(.clear)
            }
            .widgetAccentable()
            .frame(height: height)
        } else {
            Text("Collecting the last 60 minutes.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
        }
    }

    private var chartColors: KeyValuePairs<String, Color> {
        if renderingMode == .fullColor {
            return [
                "CPU": WidgetChrome.nordBlue,
                "GPU": WidgetChrome.nordPurple,
                "RAM": WidgetChrome.nordGreen,
            ]
        }
        return [
            "CPU": Color.primary,
            "GPU": Color.primary.opacity(0.7),
            "RAM": Color.primary.opacity(0.45),
        ]
    }

    private func summary(_ snapshot: WidgetSnapshot) -> some View {
        HStack(alignment: .top, spacing: 16) {
            summaryColumn("CPU", values: snapshot.history.compactMap(\.cpuBusy))
            summaryColumn("GPU", values: snapshot.history.compactMap(\.gpuUtilization))
            summaryColumn("RAM", values: snapshot.history.compactMap(\.memoryUsedFraction))
            Spacer(minLength: 0)
        }
    }

    private func summaryColumn(_ title: String, values: [Double]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            if values.isEmpty {
                Text(WidgetFormat.missing())
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.tertiary)
            } else {
                Text("\(WidgetFormat.percent(values.min()!)) – \(WidgetFormat.percent(values.max()!))")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                Text("avg \(WidgetFormat.percent(values.reduce(0, +) / Double(values.count)))")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func chartPoints(_ history: [WidgetHistoryPoint]) -> [WidgetChartPoint] {
        var points: [WidgetChartPoint] = []
        points.reserveCapacity(history.count * 3)
        for sample in history {
            if let cpu = sample.cpuBusy {
                points.append(WidgetChartPoint(date: sample.timestamp, series: "CPU", value: cpu))
            }
            if let gpu = sample.gpuUtilization {
                points.append(WidgetChartPoint(date: sample.timestamp, series: "GPU", value: gpu))
            }
            if let ram = sample.memoryUsedFraction {
                points.append(WidgetChartPoint(date: sample.timestamp, series: "RAM", value: ram))
            }
        }
        return points
    }
}

private struct WidgetChartPoint: Identifiable {
    var date: Date
    var series: String
    var value: Double
    var id: String { "\(series)-\(date.timeIntervalSince1970)" }
}
