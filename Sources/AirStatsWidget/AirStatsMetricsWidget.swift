import WidgetKit
import SwiftUI
import AirStatKit

struct AirStatsMetricsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.airstat.AirStats.status",
                            provider: AirStatsTimelineProvider()) { entry in
            AirStatsMetricsView(entry: entry)
                .airStatsWidgetBackground()
        }
        .configurationDisplayName("AirStats")
        .description("CPU, GPU, memory, thermals, and fans, with the original horizontal bars.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct AirStatsMetricsView: View {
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
            WidgetEmptyState()
        }
    }

    private func small(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            cpuModule(snapshot, showsDetail: false)
            gpuModule(snapshot, showsDetail: false)
            memoryModule(snapshot, showsDetail: false)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func medium(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            cpuModule(snapshot, showsDetail: true)
            gpuModule(snapshot, showsDetail: false)
            memoryModule(snapshot, showsDetail: true)
            thermalModule(snapshot, showsDetail: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func large(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            cpuModule(snapshot, showsDetail: true)
            gpuModule(snapshot, showsDetail: true)
            memoryModule(snapshot, showsDetail: true)
            thermalModule(snapshot, showsDetail: true)
            if snapshot.batteryPercent != nil {
                batteryModule(snapshot)
            }
            ForEach(snapshot.fans) { fan in
                fanModule(fan)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func cpuModule(_ snapshot: WidgetSnapshot, showsDetail: Bool) -> some View {
        WidgetMetricModule(
            title: "CPU",
            tint: .cpu,
            value: snapshot.cpuBusy.map(WidgetFormat.percent) ?? WidgetFormat.missing(),
            fraction: snapshot.cpuBusy,
            detailLabel: showsDetail ? snapshot.cpuCelsius.map { _ in "CPU" } : nil,
            detailValue: showsDetail ? snapshot.cpuCelsius.map(WidgetFormat.temperature) : nil
        )
    }

    private func gpuModule(_ snapshot: WidgetSnapshot, showsDetail: Bool) -> some View {
        WidgetMetricModule(
            title: "GPU",
            tint: .gpu,
            value: snapshot.gpuUtilization.map(WidgetFormat.percent) ?? WidgetFormat.missing(),
            fraction: snapshot.gpuUtilization,
            detailLabel: showsDetail ? snapshot.gpuCelsius.map { _ in "GPU" } : nil,
            detailValue: showsDetail ? snapshot.gpuCelsius.map(WidgetFormat.temperature) : nil
        )
    }

    private func memoryModule(_ snapshot: WidgetSnapshot, showsDetail: Bool) -> some View {
        let detail: String? = {
            guard showsDetail,
                  let used = snapshot.memoryUsedBytes,
                  let total = snapshot.memoryTotalBytes,
                  total > 0 else { return nil }
            return "\(WidgetFormat.gigabytes(used)) of \(WidgetFormat.gigabytes(total))"
        }()
        return WidgetMetricModule(
            title: "Memory",
            tint: .memory,
            value: snapshot.memoryUsedFraction.map(WidgetFormat.percent) ?? WidgetFormat.missing(),
            fraction: snapshot.memoryUsedFraction,
            detailLabel: detail == nil ? nil : "Used",
            detailValue: detail
        )
    }

    private func thermalModule(_ snapshot: WidgetSnapshot, showsDetail: Bool) -> some View {
        let fan = snapshot.fans.max(by: { $0.rpm < $1.rpm })
        let value: String
        if let celsius = snapshot.cpuCelsius {
            value = WidgetFormat.temperature(celsius)
        } else if let fan {
            value = WidgetFormat.rpm(fan.rpm)
        } else {
            value = snapshot.thermalPressure ?? WidgetFormat.missing()
        }
        return WidgetMetricModule(
            title: "Thermals",
            tint: .thermal,
            value: value,
            fraction: fan.flatMap(fanFraction),
            detailLabel: showsDetail ? fan?.name : nil,
            detailValue: showsDetail ? fan.map { WidgetFormat.rpm($0.rpm) } : nil
        )
    }

    private func batteryModule(_ snapshot: WidgetSnapshot) -> some View {
        let percent = snapshot.batteryPercent
        return WidgetMetricModule(
            title: "Battery",
            tint: .power,
            value: percent.map(WidgetFormat.batteryPercent) ?? WidgetFormat.missing(),
            fraction: percent.map { $0 / 100 },
            detailLabel: snapshot.isCharging == true ? "Status" : nil,
            detailValue: snapshot.isCharging == true ? "Charging" : nil
        )
    }

    private func fanModule(_ fan: WidgetFan) -> some View {
        WidgetMetricModule(
            title: fan.name,
            tint: .thermal,
            value: WidgetFormat.rpm(fan.rpm),
            fraction: fanFraction(fan)
        )
    }

    private func fanFraction(_ fan: WidgetFan) -> Double? {
        guard let maxRPM = fan.maxRPM, maxRPM > 0 else { return nil }
        return min(max(fan.rpm / maxRPM, 0), 1)
    }
}
