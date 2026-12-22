import Testing
import Foundation
@testable import AirStatKit

@Suite("Widget snapshots round-trip and stay readable")
struct WidgetSnapshotTests {

    @Test("fans and loads survive a JSON write next to settings")
    func writesBesideSettings() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AirStatWidget-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let snapshot = WidgetSnapshot(
            capturedAt: Date(timeIntervalSince1970: 1_766_000_000),
            cpuBusy: 0.21, gpuUtilization: 0.44, memoryUsedFraction: 0.63,
            fans: [WidgetFan(id: 0, name: "Fan 1", rpm: 3612)])
        try WidgetSnapshotStore.write(snapshot, settingsDirectory: directory)

        let url = directory.appendingPathComponent(WidgetSnapshotStore.fileName)
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let loaded = try decoder.decode(WidgetSnapshot.self, from: data)
        #expect(loaded.cpuBusy == 0.21)
        #expect(loaded.fans.first?.rpm == 3612)
        #expect(loaded.history.isEmpty)
        #expect(!WidgetSnapshotStore.publishesLiveCopies(settingsDirectory: directory))
    }

    @Test("a snapshot written before the hour chart still loads")
    func legacySnapshotWithoutHistoryLoads() throws {
        let json = """
        {"batteryPercent":76,"capturedAt":"2026-12-20T18:00:00Z","cpuBusy":0.2,\
        "fans":[],"gpuUtilization":0.4,"memoryUsedFraction":0.5}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let loaded = try decoder.decode(WidgetSnapshot.self, from: Data(json.utf8))
        #expect(loaded.cpuBusy == 0.2)
        #expect(loaded.history.isEmpty)
    }

    @Test("the widget chart keeps the last hour and drops older minutes")
    func historyKeepsLastHour() {
        var day = MinuteHistory()
        let startMinute = 1_766_000_000 / 60
        for offset in 0..<90 {
            let date = Date(timeIntervalSince1970: Double(startMinute + offset) * 60)
            day.advance(to: date)
            day.record(.cpuTotal, Double(offset) / 100)
            day.record(.gpuUtilization, 0.5)
            day.record(.memoryUsed, 0.6)
        }
        let points = WidgetSnapshot.history(from: day)
        #expect(points.count == 60)
        #expect(points.first!.timestamp >= Date(timeIntervalSince1970: Double(startMinute + 30) * 60))
        #expect(points.last!.cpuBusy != nil)
    }

    @Test("a minute with no samples is omitted from the widget chart")
    func historySkipsGaps() {
        var day = MinuteHistory(capacity: 10)
        day.advance(to: Date(timeIntervalSince1970: 600))
        day.record(.cpuTotal, 0.2)
        day.advance(to: Date(timeIntervalSince1970: 780))
        day.record(.cpuTotal, 0.8)
        let points = WidgetSnapshot.history(from: day)
        #expect(points.count == 2)
        #expect(abs((points[0].cpuBusy ?? -1) - 0.2) < 0.0001)
        #expect(abs((points[1].cpuBusy ?? -1) - 0.8) < 0.0001)
    }

    @Test("a populated system snapshot keeps fan RPM rather than dropping it")
    func fromSystemSnapshotKeepsFans() {
        let payload = WidgetSnapshot.from(SnapshotFixtures.fullyPopulated)
        #expect(!payload.fans.isEmpty)
        #expect(payload.fans[0].rpm > 0)
        #expect(payload.cpuBusy != nil)
        #expect(payload.memoryUsedFraction != nil)
        #expect(payload.batteryPercent == SnapshotFixtures.fullyPopulated.power.value?.percentage)
        if let battery = payload.batteryPercent {
            #expect(battery >= 0 && battery <= 100)
        }
    }
}
