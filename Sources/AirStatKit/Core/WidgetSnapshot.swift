import Foundation

/// Compact reading the WidgetKit extension can draw without sampling the machine.
///
/// The widget is sandboxed and cannot open the SMC or Mach ports the collectors
/// use, so the host app writes this file after every ingest and the extension
/// only reads it. Optional fields stay optional: a missing GPU is absent, never 0.
public struct WidgetSnapshot: Codable, Sendable, Equatable {
    public var capturedAt: Date
    public var cpuBusy: Double?
    public var gpuUtilization: Double?
    public var memoryUsedFraction: Double?
    public var memoryUsedBytes: UInt64?
    public var memoryTotalBytes: UInt64?
    public var cpuCelsius: Double?
    public var gpuCelsius: Double?
    public var fans: [WidgetFan]
    public var thermalPressure: String?
    public var batteryPercent: Double?
    public var isCharging: Bool?
    /// Last 60 minutes of CPU, GPU and RAM, already downsampled for the widget chart.
    public var history: [WidgetHistoryPoint]

    /// The widget chart covers one hour. Sixty points is one per minute, which is
    /// enough to see a spike and small enough to rewrite on every sample.
    public static let historyWindow: TimeInterval = 3600
    public static let historyPointLimit = 60

    public init(capturedAt: Date = Date(),
                cpuBusy: Double? = nil,
                gpuUtilization: Double? = nil,
                memoryUsedFraction: Double? = nil,
                memoryUsedBytes: UInt64? = nil,
                memoryTotalBytes: UInt64? = nil,
                cpuCelsius: Double? = nil,
                gpuCelsius: Double? = nil,
                fans: [WidgetFan] = [],
                thermalPressure: String? = nil,
                batteryPercent: Double? = nil,
                isCharging: Bool? = nil,
                history: [WidgetHistoryPoint] = []) {
        self.capturedAt = capturedAt
        self.cpuBusy = cpuBusy
        self.gpuUtilization = gpuUtilization
        self.memoryUsedFraction = memoryUsedFraction
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
        self.cpuCelsius = cpuCelsius
        self.gpuCelsius = gpuCelsius
        self.fans = fans
        self.thermalPressure = thermalPressure
        self.batteryPercent = batteryPercent
        self.isCharging = isCharging
        self.history = history
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        capturedAt = try c.decode(Date.self, forKey: .capturedAt)
        cpuBusy = try c.decodeIfPresent(Double.self, forKey: .cpuBusy)
        gpuUtilization = try c.decodeIfPresent(Double.self, forKey: .gpuUtilization)
        memoryUsedFraction = try c.decodeIfPresent(Double.self, forKey: .memoryUsedFraction)
        memoryUsedBytes = try c.decodeIfPresent(UInt64.self, forKey: .memoryUsedBytes)
        memoryTotalBytes = try c.decodeIfPresent(UInt64.self, forKey: .memoryTotalBytes)
        cpuCelsius = try c.decodeIfPresent(Double.self, forKey: .cpuCelsius)
        gpuCelsius = try c.decodeIfPresent(Double.self, forKey: .gpuCelsius)
        fans = try c.decodeIfPresent([WidgetFan].self, forKey: .fans) ?? []
        thermalPressure = try c.decodeIfPresent(String.self, forKey: .thermalPressure)
        batteryPercent = try c.decodeIfPresent(Double.self, forKey: .batteryPercent)
        isCharging = try c.decodeIfPresent(Bool.self, forKey: .isCharging)
        history = try c.decodeIfPresent([WidgetHistoryPoint].self, forKey: .history) ?? []
    }

    public static func from(_ snapshot: SystemSnapshot) -> WidgetSnapshot {
        let cpu = snapshot.cpu.value
        let gpu = snapshot.gpu.value?.primary
        let memory = snapshot.memory.value
        let thermal = snapshot.thermal.value
        let power = snapshot.power.value
        return WidgetSnapshot(
            capturedAt: snapshot.capturedAt,
            cpuBusy: cpu?.total.busy,
            gpuUtilization: gpu?.utilization,
            memoryUsedFraction: memory?.usedFraction,
            memoryUsedBytes: memory?.usedBytes,
            memoryTotalBytes: memory?.totalBytes,
            cpuCelsius: thermal?.cpuCelsius,
            gpuCelsius: thermal?.gpuCelsius,
            fans: (thermal?.fans ?? []).map {
                WidgetFan(id: $0.id, name: $0.name, rpm: $0.currentRPM,
                          minRPM: $0.minRPM, maxRPM: $0.maxRPM)
            },
            thermalPressure: thermal?.pressure.label,
            batteryPercent: power?.percentage,
            isCharging: power?.hasBattery == true ? power?.isCharging : nil
        )
    }

    /// Last hour of the minute tier, one point per sampled minute. A minute with
    /// no samples is a gap, never a zero.
    public static func history(from day: MinuteHistory) -> [WidgetHistoryPoint] {
        guard let newest = day.newestMinute else { return [] }
        let start = newest - historyPointLimit + 1
        var points: [WidgetHistoryPoint] = []
        points.reserveCapacity(historyPointLimit)
        for minute in start...newest {
            let cpuValue = day.average(.cpuTotal, minute: minute)
            let gpuValue = day.average(.gpuUtilization, minute: minute)
            let memoryValue = day.average(.memoryUsed, minute: minute)
            if cpuValue == nil && gpuValue == nil && memoryValue == nil { continue }
            points.append(WidgetHistoryPoint(
                timestamp: MinuteHistory.date(ofMinute: minute),
                cpuBusy: cpuValue,
                gpuUtilization: gpuValue,
                memoryUsedFraction: memoryValue
            ))
        }
        return points
    }
}

/// One downsampled point of the last hour, written into the widget snapshot.
public struct WidgetHistoryPoint: Codable, Sendable, Equatable, Identifiable {
    public var timestamp: Date
    public var cpuBusy: Double?
    public var gpuUtilization: Double?
    public var memoryUsedFraction: Double?

    public var id: Date { timestamp }

    public init(timestamp: Date,
                cpuBusy: Double? = nil,
                gpuUtilization: Double? = nil,
                memoryUsedFraction: Double? = nil) {
        self.timestamp = timestamp
        self.cpuBusy = cpuBusy
        self.gpuUtilization = gpuUtilization
        self.memoryUsedFraction = memoryUsedFraction
    }
}

public struct WidgetFan: Codable, Sendable, Equatable, Identifiable {
    public var id: Int
    public var name: String
    public var rpm: Double
    public var minRPM: Double?
    public var maxRPM: Double?

    public init(id: Int, name: String, rpm: Double, minRPM: Double? = nil, maxRPM: Double? = nil) {
        self.id = id
        self.name = name
        self.rpm = rpm
        self.minRPM = minRPM
        self.maxRPM = maxRPM
    }
}

public enum WidgetSnapshotError: Error, CustomStringConvertible, Equatable {
    case noWidgetReadableCopy

    public var description: String {
        switch self {
        case .noWidgetReadableCopy:
            return "widget snapshot could not be written to any location the WidgetKit extension can read"
        }
    }
}

/// Where the host writes and the widget reads.
///
/// Application Support is the lookup copy for `--probe` and Terminal. The
/// sandboxed widget cannot open that folder, so a live install also publishes
/// into every location a WidgetKit extension is allowed to read: the App Group
/// when the process is entitled to one, the widget's own container, and
/// `/Users/Shared/AirStats`. Tests write into a temporary settings directory
/// and skip those live locations.
public enum WidgetSnapshotStore {
    public static let fileName = "widget-snapshot.json"
    public static let infoPlistGroupKey = "AirStatsAppGroup"
    public static let widgetBundleID = "com.airstat.AirStats.widget"
    public static let sharedDirectoryPath = "/Users/Shared/AirStats"
    public static let fallbackAppGroupID = "group.com.airstat.AirStats"

    public static func write(_ snapshot: WidgetSnapshot, settingsDirectory: URL) throws {
        let data = try JSONEncoder.widget.encode(snapshot)
        let support = settingsDirectory.appendingPathComponent(fileName)
        try data.write(to: support, options: .atomic)

        guard publishesLiveCopies(settingsDirectory: settingsDirectory) else { return }

        var published = false
        if let group = appGroupContainerURL() {
            do {
                try FileManager.default.createDirectory(at: group, withIntermediateDirectories: true)
                try data.write(to: group.appendingPathComponent(fileName), options: .atomic)
                published = true
            } catch {
                // Group containers on current macOS refuse writes unless the
                // signing team owns the group. The other copies still feed the widget.
            }
        }
        if writeIfPossible(data, to: widgetContainerFileURL()) { published = true }
        if writeSharedCopy(data) { published = true }
        if !published { throw WidgetSnapshotError.noWidgetReadableCopy }
    }

    public static func load() -> WidgetSnapshot? {
        newest(from: hostCandidateURLs())
    }

    /// Sandboxed widgets may only open locations their entitlements allow.
    public static func loadForWidget() -> WidgetSnapshot? {
        newest(from: widgetCandidateURLs())
    }

    public static func appGroupID() -> String? {
        if let value = Bundle.main.object(forInfoDictionaryKey: infoPlistGroupKey) as? String,
           !value.isEmpty {
            return value
        }
        return nil
    }

    public static func publishesLiveCopies(settingsDirectory: URL) -> Bool {
        settingsDirectory.standardizedFileURL == SettingsStore.defaultDirectory.standardizedFileURL
    }

    public static func widgetContainerFileURL(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        home
            .appendingPathComponent("Library/Containers/\(widgetBundleID)/Data", isDirectory: true)
            .appendingPathComponent(fileName)
    }

    public static func sharedFileURL() -> URL {
        URL(fileURLWithPath: sharedDirectoryPath, isDirectory: true)
            .appendingPathComponent(fileName)
    }

    private static func appGroupContainerURL() -> URL? {
        guard let groupID = appGroupID() ?? optionalFallbackGroupID() else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
    }

    /// `swift run` and unit tests have no Info.plist key. A missing key is not a
    /// live widget install, so the fallback group is only tried when the process
    /// is the packaged host or extension.
    private static func optionalFallbackGroupID() -> String? {
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        if bundleID == "com.airstat.AirStats" || bundleID == widgetBundleID {
            return fallbackAppGroupID
        }
        return nil
    }

    private static func hostCandidateURLs() -> [URL] {
        [
            appGroupContainerURL()?.appendingPathComponent(fileName),
            SettingsStore.defaultDirectory.appendingPathComponent(fileName),
            widgetContainerFileURL(),
            sharedFileURL(),
        ].compactMap { $0 }
    }

    private static func widgetCandidateURLs() -> [URL] {
        var urls: [URL] = []
        if let group = appGroupContainerURL() {
            urls.append(group.appendingPathComponent(fileName))
        }
        urls.append(URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent(fileName))
        urls.append(sharedFileURL())
        return urls
    }

    private static func newest(from urls: [URL]) -> WidgetSnapshot? {
        var best: WidgetSnapshot?
        for url in urls {
            guard let snapshot = load(from: url) else { continue }
            if best == nil || snapshot.capturedAt > best!.capturedAt {
                best = snapshot
            }
        }
        return best
    }

    private static func load(from url: URL) -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder.widget.decode(WidgetSnapshot.self, from: data)
    }

    private static func writeIfPossible(_ data: Data, to url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func writeSharedCopy(_ data: Data) -> Bool {
        let directory = URL(fileURLWithPath: sharedDirectoryPath, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                  ofItemAtPath: directory.path)
            let file = directory.appendingPathComponent(fileName)
            try data.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o644],
                                                  ofItemAtPath: file.path)
            return true
        } catch {
            return false
        }
    }
}

private extension JSONEncoder {
    static let widget: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()
}

private extension JSONDecoder {
    static let widget: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
