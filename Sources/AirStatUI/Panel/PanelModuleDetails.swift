import SwiftUI
import AirStatKit

/// The second-look content of every module.
///
/// Split from `PanelModuleView` so the module shell — header, disclosure, hover,
/// accessibility — stays readable next to nine bodies of metric-specific layout.
extension PanelModuleView {

    @ViewBuilder
    var detail: some View {
        switch module {
        case .cpu:       cpuDetail
        case .memory:    memoryDetail
        case .gpu:       gpuDetail
        case .network:   networkDetail
        case .disk:      diskDetail
        case .battery:   batteryDetail
        case .thermal:   thermalDetail
        case .processes: processesDetail
        case .system:    systemDetail
        }
    }

    /// The history chart under a module's rows, when the module has a series and the
    /// user has not switched the charts off.
    ///
    /// Under the rows rather than over them: the rows are what the module is for, and
    /// the chart is the same headline value the header already shows, spread over
    /// time. `available` lets a module withhold the chart when the series behind it
    /// cannot exist on this machine, a battery chart on a desktop being the case.
    @ViewBuilder
    func history(available: Bool = true) -> some View {
        if available, settings.settings.panel.showsHistoryChart,
           let series = module.historySeries {
            HistoryChart(series,
                         history: engine.history,
                         day: engine.dayHistory,
                         settings: settings.settings.charts,
                         tint: chartTint,
                         band: bandTint,
                         range: $historyRange)

                .padding(.top, Design.Space.s)
        }
    }

    /// Detail when the module is open, and the reason when the metric is unavailable.
    ///
    /// A failure is shown whether or not the module is collapsed: for a module that
    /// has no value, the explanation *is* the summary, and hiding it would leave a
    /// header with a blank space where the number belongs.
    @ViewBuilder
    private func section<V: Sendable & Equatable, C: View>(
        _ state: MetricState<V>,
        @ViewBuilder content: @escaping (V) -> C
    ) -> some View {
        if isExpanded {
            // The transition lives here, on the view that is actually inserted and
            // removed. On the container in `PanelModuleView` it applied to nothing.
            MetricContent(state) { content($0) }
                .transition(.disclosure)
        } else if let failure = state.failure {
            UnavailableNote(failure)
        }
    }

    // MARK: CPU

    private var cpuDetail: some View {
        section(engine.cpu) { cpu in
            VStack(alignment: .leading, spacing: Design.Space.xs) {
                coreClusters(cpu)
                PanelDetailGrid(entries: cpuEntries(cpu))
                history()
            }
        }
    }

    @ViewBuilder
    private func coreClusters(_ cpu: CPUSnapshot) -> some View {
        let efficiency = cores(cpu, of: .efficiency)
        let performance = cores(cpu, of: .performance)
        if efficiency.isEmpty || performance.isEmpty {
            if !cpu.perCore.isEmpty {
                PanelCoreRow(label: "\(cpu.perCore.count) cores", loads: cpu.perCore,
                             busy: cpu.total.busy, tint: tint,
                             slotWidth: PanelCoreRow.slotWidth(sharedAcross: cpu.perCore.count))
            }
        } else {
            let slot = PanelCoreRow.slotWidth(sharedAcross: max(efficiency.count, performance.count))
            VStack(alignment: .leading, spacing: Design.Space.xs) {
                PanelCoreRow(label: "\(efficiency.count) E-cores", loads: efficiency,
                             busy: cpu.efficiencyBusy, tint: tint, slotWidth: slot)
                PanelCoreRow(label: "\(performance.count) P-cores", loads: performance,
                             busy: cpu.performanceBusy, tint: tint, slotWidth: slot)
            }
        }
    }

    private func cores(_ cpu: CPUSnapshot, of kind: CoreKind) -> [CPULoad] {
        guard cpu.coreKinds.count == cpu.perCore.count else { return [] }
        return zip(cpu.perCore, cpu.coreKinds).compactMap { $0.1 == kind ? $0.0 : nil }
    }

    private func cpuEntries(_ cpu: CPUSnapshot) -> [PanelDetailEntry] {
        var entries = [
            PanelDetailEntry("User", formatter.percent(cpu.total.user)),
            PanelDetailEntry("System", formatter.percent(cpu.total.system)),
            PanelDetailEntry("Idle", formatter.percent(cpu.total.idle)),
            PanelDetailEntry("Load", loadAverage(cpu.loadAverage)),
            PanelDetailEntry("Processes", formatter.count(cpu.processCount)),
            PanelDetailEntry("Threads", formatter.count(cpu.threadCount)),
        ]
        if let performance = cpu.performanceBusy {
            entries.append(PanelDetailEntry("P-cores", formatter.percent(performance)))
        }
        if let efficiency = cpu.efficiencyBusy {
            entries.append(PanelDetailEntry("E-cores", formatter.percent(efficiency)))
        }
        return entries
    }

    /// One decimal, not two: three two-decimal figures do not fit a half-width
    /// column, and the second decimal of a load average carries nothing.
    private func loadAverage(_ load: LoadAverage) -> String {
        [load.one, load.five, load.fifteen]
            .map { formatter.fixed($0, decimals: 1) }
            .joined(separator: " · ")
    }

    // MARK: Memory

    private var memoryDetail: some View {
        section(engine.memory) { memory in
            let segments = Self.readableSegments(CompositionSegment.memory(memory))
            VStack(alignment: .leading, spacing: Design.Space.xs) {
                StackedCompositionBar(segments, format: .memoryBytes,
                                      title: "Memory composition",
                                      barHeight: Design.Space.s, showsLegend: false)
                PanelSegmentLegend(segments: segments, format: .memoryBytes)
                PanelBarRow(label: "Pressure",
                            value: "\(memory.memoryPressure.label) · \(formatter.percent(memory.pressureFraction))",
                            fraction: memory.pressureFraction,
                            tint: PanelModuleView.barTint)
                PanelDetailGrid(entries: memoryEntries(memory))
                memoryProcesses
                history()
            }
        }
    }

    private func memoryEntries(_ memory: MemorySnapshot) -> [PanelDetailEntry] {
        [
            PanelDetailEntry("App", formatter.memory(memory.appBytes)),
            PanelDetailEntry("Wired", formatter.memory(memory.wiredBytes)),
            PanelDetailEntry("Compressed", formatter.memory(memory.compressedBytes)),
            PanelDetailEntry("Cached", formatter.memory(memory.cachedBytes)),
            PanelDetailEntry("Free", formatter.memory(memory.freeBytes)),
            PanelDetailEntry("Total", formatter.memory(memory.totalBytes)),
            PanelDetailEntry("Swap", formatter.memory(memory.swapUsedBytes)
                             + " / " + formatter.memory(memory.swapTotalBytes)),
            PanelDetailEntry("Page in", formatter.fixed(memory.pageInsPerSecond, decimals: 0) + "/s"),
            PanelDetailEntry("Page out", formatter.fixed(memory.pageOutsPerSecond, decimals: 0) + "/s"),
            PanelDetailEntry("Swap in", formatter.fixed(memory.swapInsPerSecond, decimals: 0) + "/s"),
            PanelDetailEntry("Swap out", formatter.fixed(memory.swapOutsPerSecond, decimals: 0) + "/s"),
        ]
    }

    /// The biggest memory users, ranked here rather than in the Top Processes module
    /// because that list answers "what is busy" and this one answers "where did the
    /// memory go", and a user with 2 GB free is asking the second question.
    @ViewBuilder
    private var memoryProcesses: some View {
        if let processes = engine.processes.value {
            let ranked = processes.processes
                .sorted { $0.memoryBytes > $1.memoryBytes }
                .prefix(PanelSettings.processRowCount)
            VStack(alignment: .leading, spacing: 0) {
                Text("Top processes")
                    .font(Design.Text.label)
                    .foregroundStyle(Design.Palette.secondaryText)
                    .padding(.bottom, Design.Space.xxs)
                ForEach(Array(ranked)) { process in
                    processRow(process, value: formatter.memory(process.memoryBytes))
                }
            }
            .padding(.top, Design.Space.s)
        }
    }

    /// Composition shades, re-tinted so every segment can actually be read.
    ///
    /// Measured against a light panel: `systemGreen` itself is 1.97:1, so the metric
    /// hue cannot carry a segment no matter how the segments are ordered, and
    /// `ChartPalette.composition` ramps down to 28% opacity, which is fainter still.
    /// Apple's system hues are all in that range in light mode, so "use distinct hues"
    /// cannot meet a 3:1 bar either. Four compressed steps of the label colour can:
    /// they land at 13.7, 8.9, 5.8 and 3.9:1, roughly 30 RGB apart from each other, and
    /// the palest still reads against the track.
    private static let compositionShades: [Double] = [1.0, 0.85, 0.70, 0.55]

    private static func readableSegments(_ segments: [CompositionSegment]) -> [CompositionSegment] {
        var index = 0
        return segments.map { segment in
            guard !segment.isRemainder else { return segment }
            defer { index += 1 }
            let shade = compositionShades[min(index, compositionShades.count - 1)]
            return CompositionSegment(id: segment.id, label: segment.label,
                                      shortLabel: segment.shortLabel,
                                      value: segment.value,
                                      tint: Design.Palette.primaryText.opacity(shade),
                                      isRemainder: false)
        }
    }

    // MARK: GPU

    private var gpuDetail: some View {
        section(engine.gpu) { gpu in
            if let device = gpu.primary {
                VStack(alignment: .leading, spacing: Design.Space.xs) {
                    if let used = device.vramUsedBytes, let total = device.vramTotalBytes, total > 0 {
                        PanelBarRow(label: device.memoryLabel,
                                    value: "\(formatter.memory(used)) of \(formatter.memory(total))",
                                    fraction: Double(used) / Double(total),
                                    tint: tint)
                    }
                    let entries = gpuEntries(device)
                    if !entries.isEmpty { PanelDetailGrid(entries: entries) }
                    history(available: device.utilization != nil)
                }
            } else {
                UnavailableNote(.failed("No graphics device reported"))
            }
        }
    }

    /// The device is named in the header, so the detail carries only what the header
    /// cannot: the split between renderer and tiler, where the driver reports it.
    private func gpuEntries(_ device: GPUDevice) -> [PanelDetailEntry] {
        var entries: [PanelDetailEntry] = []
        if let renderer = device.rendererUtilization {
            entries.append(PanelDetailEntry("Renderer", formatter.percent(renderer)))
        }
        if let tiler = device.tilerUtilization {
            entries.append(PanelDetailEntry("Tiler", formatter.percent(tiler)))
        }
        if let cores = device.coreCount {
            entries.append(PanelDetailEntry("Cores", formatter.count(cores)))
        }
        return entries
    }

    // MARK: Network

    private var networkDetail: some View {
        section(engine.network) { network in
            VStack(alignment: .leading, spacing: Design.Space.xs) {
                PanelDetailGrid(entries: networkEntries(network))
                if let publicIP = publicIPValue(network.publicIP) {
                    // Full width rather than a grid cell, the way the battery's adapter
                    // row is: a grid cell is half of 340pt and truncated "203.0.113…"
                    // after the label, and an IPv6 answer is three times longer again.
                    ReadoutRow("Public IP", publicIP)
                }
                if let wifi = network.wifi, let quality = wifi.signalQuality {
                    // The network's name labels its own signal bar; a row that said
                    // "Signal" and a row that said "Network" would be two lines
                    // saying one thing.
                    PanelBarRow(label: wifi.ssid ?? "Signal", value: signalValue(wifi),
                                fraction: quality, tint: tint)
                }
                history()
            }
        }
    }

    private func networkEntries(_ network: NetworkSnapshot) -> [PanelDetailEntry] {
        var entries = [
            PanelDetailEntry("Upload", formatter.networkRate(network.uploadBytesPerSecond)),
            PanelDetailEntry("Download", formatter.networkRate(network.downloadBytesPerSecond)),
            PanelDetailEntry("Sent", formatter.storage(network.totalUploadBytes)),
            PanelDetailEntry("Received", formatter.storage(network.totalDownloadBytes)),
        ]
        if let ip = network.localIPv4 {
            entries.append(PanelDetailEntry("Local IP", ip))
        } else if let name = network.primaryInterfaceName {
            entries.append(PanelDetailEntry("Interface", name))
        }
        if network.isVPNActive {
            entries.append(PanelDetailEntry("VPN", "On"))
        }
        return entries
    }

    /// What the public IP row says, or nil when there should be no row at all.
    ///
    /// The fetcher reports `.unsupported` while the toggle is off, and that is the one
    /// state with no row: a permanently empty field would read as a lookup that keeps
    /// failing rather than a feature nobody asked for. The fetcher's failure text is a
    /// sentence and this line holds a value, so the row says only which of the three
    /// things is true: an address, a lookup in flight, or one that did not answer.
    private func publicIPValue(_ state: MetricState<String>) -> String? {
        switch state {
        case .value(let address): return address
        case .failure(.unsupported): return nil
        case .failure(.pending): return "Looking up…"
        case .failure: return MetricFormatter.unavailable
        }
    }

    /// Signal strength with the negotiated rate beside it: the two together are what
    /// answer "is my Wi-Fi the problem", and neither is worth a row of its own.
    private func signalValue(_ wifi: WiFiInfo) -> String {
        var text = wifi.rssi.map { "\($0) dBm" } ?? MetricFormatter.unavailable
        if let rate = wifi.transmitRateMbps {
            text += " · \(formatter.fixed(rate, decimals: 0)) Mbps"
        }
        return text
    }

    // MARK: Disk

    private var diskDetail: some View {
        section(engine.disk) { disk in
            VStack(alignment: .leading, spacing: Design.Space.xs) {
                ForEach(disk.volumes) { volume in
                    volumeRow(volume)
                }
                PanelDetailGrid(entries: [
                    PanelDetailEntry("Read", formatter.diskRate(disk.readBytesPerSecond)),
                    PanelDetailEntry("Write", formatter.diskRate(disk.writeBytesPerSecond)),
                    PanelDetailEntry("Read ops", formatter.fixed(disk.readOpsPerSecond, decimals: 0) + "/s"),
                    PanelDetailEntry("Write ops", formatter.fixed(disk.writeOpsPerSecond, decimals: 0) + "/s"),
                    PanelDetailEntry("Read total", formatter.storage(disk.totalReadBytes)),
                    PanelDetailEntry("Write total", formatter.storage(disk.totalWriteBytes)),
                ])
                history()
            }
        }
    }

    /// Every figure in this module is derived from `availableBytes`, including the
    /// headline.
    ///
    /// Mixing bases is what made the old row unreconcilable: the headline said
    /// "185 GB free" from `availableBytes` while the row said "71% of 494 GB" from
    /// `freeBytes`, and 29% of 494 is 143, not 185. The two differ by purgeable space,
    /// which macOS counts as available and the filesystem counts as used. Following
    /// Finder and reporting one of them everywhere means free + used = total, on screen,
    /// with no footnote.
    private func volumeRow(_ volume: VolumeInfo) -> some View {
        let total = Double(volume.totalBytes)
        let remaining = total > 0 ? Double(volume.availableBytes) / total : 0
        let occupied = volume.totalBytes > volume.availableBytes
            ? volume.totalBytes - volume.availableBytes : 0
        return VStack(alignment: .leading, spacing: Design.Space.xs) {
            HStack(spacing: Design.Space.xs) {
                Text(volume.name)
                    .font(Design.Text.label)
                    .foregroundStyle(Design.Palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if volume.isEjectable {
                    Image(systemName: "eject.fill")
                        .font(Design.Text.micro)
                        .foregroundStyle(Design.Palette.tertiaryText)
                }
                Spacer(minLength: Design.Space.m)
                Text("\(formatter.storage(occupied)) of \(formatter.storage(volume.totalBytes))")
                    .font(Design.Text.caption.monospacedDigit())
                    .foregroundStyle(Design.Palette.secondaryText)
                    .lineLimit(1)
            }
            CapacityBar(fraction: 1 - remaining, tint: PanelModuleView.barTint)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Battery

    private var batteryDetail: some View {
        section(engine.power) { power in
            VStack(alignment: .leading, spacing: Design.Space.xs) {
                if power.hasBattery, let percentage = power.percentage {
                    CapacityBar(fraction: percentage / 100, tint: PanelModuleView.barTint)
                }
                if let adapter = adapterSummary(power) {
                    ReadoutRow("Adapter", adapter)
                }
                let entries = powerEntries(power)
                if !entries.isEmpty { PanelDetailGrid(entries: entries) }
                ForEach(power.accessories) { accessory in
                    accessoryRow(accessory)
                }
                history(available: power.hasBattery && power.percentage != nil)
            }
        }
    }

    /// Laid out like a disk volume, name over its bar, rather than as a bar row:
    /// a bar row keeps 58 points for the label, and "AirPods Pro" with three part
    /// figures beside it needs the whole width.
    private func accessoryRow(_ accessory: AccessoryBattery) -> some View {
        VStack(alignment: .leading, spacing: Design.Space.xs) {
            HStack(spacing: Design.Space.xs) {
                Text(accessory.name)
                    .font(Design.Text.label)
                    .foregroundStyle(Design.Palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: Design.Space.m)
                Text(accessoryValue(accessory))
                    .font(Design.Text.caption.monospacedDigit())
                    .foregroundStyle(Design.Palette.secondaryText)
                    .lineLimit(1)
            }
            CapacityBar(fraction: accessory.percent / 100, tint: PanelModuleView.barTint)
        }
        .accessibilityElement(children: .combine)
    }

    /// "64%", or for earbuds each part in turn, "L 64%  R 71%  Case 90%", with
    /// "charging" after whatever is on power. The parts are what the user needs to
    /// know, since one flat bud is the one that gets swapped into the case.
    private func accessoryValue(_ accessory: AccessoryBattery) -> String {

        guard !accessory.parts.isEmpty else {
            let charge = formatter.percentValue(accessory.percent)
            return accessory.isCharging ? "\(charge) · charging" : charge
        }
        return accessory.parts.map { part in
            let label: String
            switch part.name.lowercased() {
            case "left": label = "L"
            case "right": label = "R"
            default: label = part.name
            }
            let charge = formatter.percentValue(part.percent)
            return part.isCharging ? "\(label) \(charge)⚡︎" : "\(label) \(charge)"
        }.joined(separator: "  ")
    }

    private func adapterSummary(_ power: PowerSnapshot) -> String? {

        if let name = power.adapterName { return name }
        if let watts = power.adapterWatts { return formatter.count(watts) + " W" }
        return nil
    }

    /// Only what the platform actually reported. A battery that does not publish a
    /// cycle count gets no cycle row, rather than a zero. A machine with no battery
    /// has nothing to say here that the header and the adapter row have not said.
    private func powerEntries(_ power: PowerSnapshot) -> [PanelDetailEntry] {
        guard power.hasBattery else { return [] }
        var entries: [PanelDetailEntry] = []
        if power.isCharging, let toFull = power.timeToFull {
            entries.append(PanelDetailEntry("Full in", formatter.duration(toFull)))
        } else if let toEmpty = power.timeToEmpty {
            entries.append(PanelDetailEntry("Time left", formatter.duration(toEmpty)))
        } else if power.isFullyCharged {
            entries.append(PanelDetailEntry("State", "Charged"))
        }
        if let health = power.healthPercent {
            entries.append(PanelDetailEntry("Health", formatter.percentValue(health)))
        }
        if let cycles = power.cycleCount {
            entries.append(PanelDetailEntry("Cycles", formatter.count(cycles)))
        }
        if let condition = power.condition {
            entries.append(PanelDetailEntry("Condition", condition))
        }
        if power.isLowPowerMode {
            entries.append(PanelDetailEntry("Low Power", "On"))
        }
        if let watts = power.batteryWatts {
            entries.append(PanelDetailEntry("Draw", formatter.watts(watts)))
        }
        if let watts = power.systemWatts {
            entries.append(PanelDetailEntry("System", formatter.watts(watts)))
        }
        if let temperature = power.temperatureCelsius {
            entries.append(PanelDetailEntry("Temp", formatter.temperature(temperature)))
        }
        if let voltage = power.voltage {
            entries.append(PanelDetailEntry("Voltage", formatter.fixed(voltage, decimals: 2) + " V"))
        }
        if let current = power.currentCapacitymAh, let max = power.maxCapacitymAh {
            entries.append(PanelDetailEntry("Capacity", "\(formatter.count(current))/\(formatter.count(max))"))
        }
        if power.isOptimizedChargingPaused {
            entries.append(PanelDetailEntry("Charge hold", "80%"))
        }
        return entries
    }

    // MARK: Thermal

    private var thermalDetail: some View {
        section(engine.thermal) { thermal in
            VStack(alignment: .leading, spacing: Design.Space.xs) {
                PanelDetailGrid(entries: thermalEntries(thermal))
                if let reason = thermal.sensorsUnavailableReason {
                    UnavailableNote(.unsupported(reason))
                }
                history(available: thermal.cpuCelsius != nil)
            }
        }
    }

    private func thermalEntries(_ thermal: ThermalSnapshot) -> [PanelDetailEntry] {
        var entries = [PanelDetailEntry("Pressure", thermal.pressure.label)]
        if let gpu = thermal.gpuCelsius {
            entries.append(PanelDetailEntry("GPU", formatter.temperature(gpu)))
        }
        // Fans are read out rather than gauged: a stopped fan is a normal state on a
        // Mac that is not working hard, and an empty dial next to a healthy machine
        // reads as a broken sensor. "0 RPM" cannot be misread.
        for fan in thermal.fans {
            entries.append(PanelDetailEntry(fan.name, formatter.rpm(fan.currentRPM)))
        }
        for sensor in thermal.sensors where sensor.category != .cpu && sensor.category != .gpu {
            entries.append(PanelDetailEntry(sensor.name, formatter.temperature(sensor.celsius)))
        }
        return entries
    }

    // MARK: Processes

    private var processesDetail: some View {
        section(engine.processes) { processes in
            VStack(alignment: .leading, spacing: 0) {
                QuietSegmentedControl(
                    selection: Binding(get: { sortKey },
                                       set: { key in settings.update { $0.panel.processSort = key } }),
                    options: PanelSettings.processSortOptions.map { ($0, $0.label) },
                    accessibilityLabel: "Sort by")
                    .padding(.bottom, Design.Space.xs)
                let ranked = topProcesses(processes)
                if ranked.isEmpty {
                    Text(sortKey == .diskIO ? "No disk activity" : "No power readings yet")
                        .font(Design.Text.body)
                        .foregroundStyle(Design.Palette.secondaryText)
                } else {
                    ForEach(ranked) { process in
                        processRow(process, value: processValue(process))
                    }
                }
            }
        }
    }

    private var sortKey: ProcessSortKey { settings.settings.panel.processSort }

    private func topProcesses(_ processes: ProcessSnapshot) -> [ProcessRow] {
        let count = PanelSettings.processRowCount
        let sorted = processes.processes.sorted { a, b in
            switch sortKey {
            case .cpu: return a.cpuPercent > b.cpuPercent
            case .memory: return a.memoryBytes > b.memoryBytes
            case .energy: return (a.powerWatts ?? 0) > (b.powerWatts ?? 0)
            case .diskIO: return diskTotal(a) > diskTotal(b)
            case .networkIO, .name: return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            case .pid: return a.pid < b.pid
            }
        }
        // Disk and power are mostly zero on a quiet Mac, and five rows of "0 B/s" rank
        // nothing. Only the processes actually doing it are listed.
        let doing = sorted.filter { process in
            switch sortKey {
            case .diskIO: return diskTotal(process) > 0
            case .energy: return (process.powerWatts ?? 0) >= 0.0005
            default: return true
            }
        }
        return Array(doing.prefix(count))
    }

    private func diskTotal(_ process: ProcessRow) -> Double {
        (process.diskReadBytesPerSecond ?? 0) + (process.diskWriteBytesPerSecond ?? 0)
    }

    private func processRow(_ process: ProcessRow, value: String) -> some View {
        HStack(spacing: Design.Space.s) {
            processIcon(process)
            Text(process.name)
                .font(Design.Text.body)
                .foregroundStyle(Design.Palette.primaryText)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: Design.Space.m)
            Text(value)
                .font(Design.Text.value)
                .foregroundStyle(Design.Palette.primaryText)
                .lineLimit(1)
                .frame(width: PanelModuleView.processValueWidth, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(process.name)
        .accessibilityValue(value)
    }

    /// A real icon for anything with a bundle, a symbol for everything else.
    ///
    /// Not `NSWorkspace.icon(for: .unixExecutable)`, which is what Activity Monitor
    /// uses: that icon is a black tile with "exec" written on it in small green type,
    /// and at the 12pt this row can afford the type disappears and it renders as a
    /// solid block. A symbol stays a symbol at any size.
    @ViewBuilder
    private func processIcon(_ process: ProcessRow) -> some View {
        switch PanelAppIcon.icon(for: process) {
        case .bundle(let image):
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: Design.Space.l, height: Design.Space.l)
        case .executable:
            Image(systemName: "gearshape.fill")
                .font(Design.Text.caption)
                .foregroundStyle(Design.Palette.secondaryText)
                .frame(width: Design.Space.l, height: Design.Space.l)
        }
    }

    private func processValue(_ process: ProcessRow) -> String {
        switch sortKey {
        case .cpu, .name, .pid: return formatter.unclampedPercent(process.cpuPercent)
        case .memory: return formatter.memory(process.memoryBytes)
        case .energy: return formatter.processPower(process.powerWatts)
        case .diskIO: return formatter.diskRate(diskTotal(process))
        case .networkIO: return MetricFormatter.unavailable
        }
    }

    // MARK: System

    private var systemDetail: some View {
        section(engine.system) { system in
            VStack(alignment: .leading, spacing: Design.Space.xxs) {
                ReadoutRow("Model", system.modelName)
                PanelDetailGrid(entries: [
                    PanelDetailEntry("Chip", system.chipName),
                    PanelDetailEntry(system.osName, system.osVersion),
                    PanelDetailEntry("Cores", system.performanceCores > 0
                                     ? "\(system.performanceCores)P + \(system.efficiencyCores)E"
                                     : formatter.count(system.logicalCores)),
                    PanelDetailEntry("Memory", formatter.memory(system.totalMemoryBytes)),
                    PanelDetailEntry("Host", system.computerName.isEmpty ? system.hostName : system.computerName),
                    PanelDetailEntry("Build", system.osBuild),
                ] + (system.gpuCoreCount.map { [PanelDetailEntry("GPU cores", formatter.count($0))] } ?? []))
            }
        }
    }

}
