import WidgetKit
import SwiftUI
import AirStatKit

@main
struct AirStatsWidgetBundle: WidgetBundle {
    var body: some Widget {
        AirStatsMetricsWidget()
        AirStatsHistoryWidget()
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
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15))))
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
            memoryUsedBytes: 10_400_000_000, memoryTotalBytes: 18_000_000_000,
            cpuCelsius: 52, gpuCelsius: 48,
            fans: [WidgetFan(id: 0, name: "Fan 1", rpm: 1820, minRPM: 1200, maxRPM: 6800)],
            thermalPressure: "Nominal", batteryPercent: 76, isCharging: false,
            history: history)
    }
}

enum WidgetFormat {
    static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    /// PowerCollector reports charge as 0...100, unlike the CPU/GPU/RAM fractions.
    static func batteryPercent(_ value: Double) -> String {
        "\(Int(value.rounded()))%"
    }

    static func temperature(_ celsius: Double) -> String {
        "\(Int(celsius.rounded()))°C"
    }

    static func rpm(_ value: Double) -> String {
        "\(Int(value.rounded())) RPM"
    }

    static func gigabytes(_ bytes: UInt64) -> String {
        String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
    }

    static func missing() -> String { "—" }
}

struct WidgetEmptyState: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("AirStats")
                .font(.system(size: 13, weight: .semibold))
            Text("Open AirStats to start sampling.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
