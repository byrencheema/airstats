import WidgetKit
import SwiftUI
import Charts
import AirStatKit

@main
struct AirStatsWidgetBundle: WidgetBundle {
    var body: some Widget {
        AirStatsStatusWidget()
    }
}

struct AirStatsStatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.airstat.AirStats.status", provider: AirStatsTimelineProvider()) { entry in
            AirStatsWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("AirStats")
        .description("CPU, GPU, memory, temperature, fan speed, and the last 60 minutes.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct AirStatsEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct AirStatsTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> AirStatsEntry {
        AirStatsEntry(date: Date(), snapshot: placeholderSnapshot())
    }

    func getSnapshot(in context: Context, completion: @escaping (AirStatsEntry) -> Void) {
        completion(AirStatsEntry(date: Date(), snapshot: WidgetSnapshotStore.loadForWidget()
                                 ?? placeholderSnapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AirStatsEntry>) -> Void) {
        let snapshot = WidgetSnapshotStore.loadForWidget()
        let entry = AirStatsEntry(date: Date(), snapshot: snapshot)
        let next = Date().addingTimeInterval(15)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func placeholderSnapshot() -> WidgetSnapshot {
        let now = Date()
        let history = (0..<WidgetSnapshot.historyPointLimit).map { index in
            let age = Double(WidgetSnapshot.historyPointLimit - 1 - index) * 60
            return WidgetHistoryPoint(
                timestamp: now.addingTimeInterval(-age),
                cpuBusy: 0.22 + 0.12 * sin(Double(index) / 6),
                gpuUtilization: 0.40 + 0.18 * sin(Double(index) / 5),
                memoryUsedFraction: 0.58 + 0.04 * sin(Double(index) / 9)
            )
        }
        return WidgetSnapshot(
            cpuBusy: 0.34, gpuUtilization: 0.18, memoryUsedFraction: 0.57,
            cpuCelsius: 52, fans: [WidgetFan(id: 0, name: "Fan 1", rpm: 1820)],
            thermalPressure: "Nominal", batteryPercent: 76, isCharging: false,
            history: history)
    }
}

struct AirStatsWidgetView: View {
    var entry: AirStatsEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let snapshot = entry.snapshot {
            switch family {
            case .systemSmall: small(snapshot)
            case .systemLarge: large(snapshot)
            default: medium(snapshot)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("AirStats").font(.headline)
                Text("Open AirStats to start sampling.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func small(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("AirStats").font(.caption).foregroundStyle(.secondary)
            metric("CPU", snapshot.cpuBusy)
            metric("RAM", snapshot.memoryUsedFraction)
            if let fan = snapshot.fans.max(by: { $0.rpm < $1.rpm }) {
                labeled("Fan", rpm(fan.rpm))
            } else if let temp = snapshot.cpuCelsius {
                labeled("CPU", temperature(temp))
            }
            historyChart(snapshot, height: 36, showsLegend: false)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func medium(_ snapshot: WidgetSnapshot) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("AirStats").font(.caption).foregroundStyle(.secondary)
                metric("CPU", snapshot.cpuBusy)
                metric("GPU", snapshot.gpuUtilization)
                metric("RAM", snapshot.memoryUsedFraction)
                if let fan = snapshot.fans.max(by: { $0.rpm < $1.rpm }) {
                    labeled("Fan", rpm(fan.rpm))
                }
            }
            .frame(minWidth: 92, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text("Last 60 min").font(.caption).foregroundStyle(.secondary)
                historyChart(snapshot, height: 88, showsLegend: true)
                HStack(spacing: 10) {
                    if let temp = snapshot.cpuCelsius {
                        Text("CPU \(temperature(temp))")
                    }
                    if let temp = snapshot.gpuCelsius {
                        Text("GPU \(temperature(temp))")
                    }
                    Spacer(minLength: 0)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func large(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            medium(snapshot)
            if let battery = snapshot.batteryPercent {
                labeled("Battery", batteryPercent(battery) + (snapshot.isCharging == true ? " charging" : ""))
            }
            if let used = snapshot.memoryUsedBytes, let total = snapshot.memoryTotalBytes, total > 0 {
                labeled("Memory", "\(gigabytes(used)) of \(gigabytes(total))")
            }
            ForEach(snapshot.fans) { fan in
                labeled(fan.name, rpm(fan.rpm))
            }
            Text(snapshot.capturedAt, style: .relative)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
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
            }
            .chartYScale(domain: 0...1)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(values: [0, 1]) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let fraction = value.as(Double.self) {
                            Text(percent(fraction))
                        }
                    }
                }
            }
            .chartLegend(showsLegend ? .visible : .hidden)
            .chartForegroundStyleScale([
                "CPU": Color.cyan,
                "GPU": Color.orange,
                "RAM": Color.green,
            ])
            .frame(height: height)
        } else {
            Text("Collecting the last 60 minutes.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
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

    private func metric(_ title: String, _ fraction: Double?) -> some View {
        labeled(title, fraction.map(percent) ?? "—")
    }

    private func labeled(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit().fontWeight(.semibold)
        }
        .font(.body)
    }

    private func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    /// PowerCollector reports charge as 0...100, unlike the CPU/GPU/RAM fractions.
    private func batteryPercent(_ value: Double) -> String {
        "\(Int(value.rounded()))%"
    }

    private func temperature(_ celsius: Double) -> String {
        "\(Int(celsius.rounded()))°C"
    }

    private func rpm(_ value: Double) -> String {
        "\(Int(value.rounded())) RPM"
    }

    private func gigabytes(_ bytes: UInt64) -> String {
        String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
    }
}

private struct WidgetChartPoint: Identifiable {
    var date: Date
    var series: String
    var value: Double
    var id: String { "\(series)-\(date.timeIntervalSince1970)" }
}
