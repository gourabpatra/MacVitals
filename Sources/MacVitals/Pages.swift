import AppKit
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case overview = "Overview", cpu = "CPU & GPU", temperature = "Temperature", memory = "Memory", disk = "Disk"
    case network = "Network", battery = "Battery", processes = "Processes", history = "History"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .cpu: "cpu"
        case .temperature: "thermometer.medium"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        case .network: "network"
        case .battery: "battery.75percent"
        case .processes: "list.bullet.rectangle"
        case .history: "chart.xyaxis.line"
        }
    }
}

struct PageView: View {
    let page: Page
    var body: some View {
        switch page {
        case .overview: OverviewPage()
        case .cpu: CPUPage()
        case .temperature: TemperaturePage()
        case .memory: MemoryPage()
        case .disk: DiskPage()
        case .network: NetworkPage()
        case .battery: BatteryPage()
        case .processes: ProcessesPage()
        case .history: HistoryPage()
        }
    }
}

struct PageScroll<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 16) { content }.padding(20) }
            .background(PageBackground())
    }
}

/// The last five minutes of one or two readings.
struct LiveChart: View {
    @EnvironmentObject var store: VitalsStore
    let series: [(name: String, color: Color, value: (Snapshot) -> Double)]
    var maximum: Double?
    let format: (Double) -> String

    var body: some View {
        let end = store.now.time
        TimeChart(series: series.map { item in
            Series(name: item.name, color: item.color, points: store.recent.map { ($0.time, item.value($0)) })
        }, domain: end.addingTimeInterval(-VitalsStore.liveWindow)...end, gap: 10, maximum: maximum, format: format)
    }
}

// MARK: Overview

struct OverviewPage: View {
    @EnvironmentObject var store: VitalsStore

    var body: some View {
        let now = store.now
        PageScroll {
            HStack(alignment: .top, spacing: 16) {
                DialPanel(now: now)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 12) {
                    StatTile(title: "CPU", symbol: "cpu", value: Format.percent(now.cpu.total),
                             detail: "\(now.cpu.cores.count) cores", fraction: now.cpu.total)
                    StatTile(title: "Memory", symbol: "memorychip", value: Format.percent(now.memory.fraction),
                             detail: "\(Format.memory(now.memory.used)) of \(Format.memory(now.memory.total))", fraction: now.memory.fraction)
                    if let gpu = now.gpu.utilization {
                        StatTile(title: "GPU", symbol: "display", value: Format.percent(gpu),
                                 detail: now.gpu.cores > 0 ? "\(now.gpu.cores) cores" : now.gpu.name, fraction: gpu)
                    }
                    if let disk = store.bootVolume {
                        StatTile(title: "Disk", symbol: "internaldrive", value: Format.percent(disk.fraction),
                                 detail: "\(Format.file(disk.available)) available", fraction: disk.fraction)
                    }
                    StatTile(title: "Download", symbol: "network", value: Format.rate(now.download),
                             detail: "Upload \(Format.rate(now.upload))")
                    if let battery = now.battery {
                        StatTile(title: "Battery", symbol: "battery.75percent", value: Format.percent(battery.charge),
                                 detail: batteryStatus(battery), fraction: battery.charge)
                    }
                }
            }
            Card(title: "CPU usage", subtitle: "Share of all cores, last 5 minutes") {
                LiveChart(series: [("CPU", Palette.blue, { $0.cpu.total })], maximum: 1, format: Format.percent)
            }
            if now.thermal.chip != nil {
                Card(title: "Chip temperature", subtitle: "Average of the chip's sensors, last 5 minutes") {
                    LiveChart(series: [("Chip", Palette.blue, { $0.thermal.chip ?? 0 })], maximum: 110, format: Format.temperature)
                }
            }
            Card(title: "Memory", subtitle: Format.memory(now.memory.total) + " installed") { MemoryBar(memory: now.memory) }
            HStack(alignment: .top, spacing: 16) {
                TopProcesses(title: "Top by CPU", rows: store.processes.sorted { $0.cpu > $1.cpu }) { String(format: "%.1f%%", $0.cpu) }
                TopProcesses(title: "Top by memory", rows: store.processes.sorted { $0.memory > $1.memory }) { Format.memory($0.memory) }
            }
        }
    }
}

struct TopProcesses: View {
    let title: String
    let rows: [ProcessRow]
    let value: (ProcessRow) -> String
    var body: some View {
        Card(title: title) {
            VStack(spacing: 8) {
                ForEach(rows.prefix(6)) { row in
                    HStack {
                        Text(row.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(value(row)).monospacedDigit().foregroundStyle(Palette.secondary)
                    }
                    .font(.callout)
                }
            }
        }
    }
}

// MARK: CPU

struct CPUPage: View {
    @EnvironmentObject var store: VitalsStore

    var body: some View {
        let cpu = store.now.cpu, gpu = store.now.gpu
        PageScroll {
            Card(title: store.chip) {
                FactGrid(facts: [
                    ("Total", Format.percent(cpu.total)), ("Apps (user)", Format.percent(cpu.user)),
                    ("System", Format.percent(cpu.system)),
                    ("Load, 1 / 5 / 15 min", cpu.load.map { String(format: "%.1f", $0) }.joined(separator: " / ")),
                    ("Chip temperature", store.now.thermal.chip.map { Format.temperature($0) } ?? "No sensor"),
                    ("Heat, according to macOS", thermalStateName()),
                    ("Time since restart", Format.duration(minutes: Self.uptimeMinutes())),
                ])
            }
            Card(title: "CPU usage", subtitle: "Share of all cores, last 5 minutes") {
                LiveChart(series: [("CPU", Palette.blue, { $0.cpu.total })], maximum: 1, format: Format.percent)
            }
            ForEach(store.coreGroups) { group in
                Card(title: "\(group.name) cores", subtitle: "\(group.cores.count) cores, usage now") {
                    HStack(alignment: .bottom, spacing: 8) {
                        ForEach(group.cores, id: \.self) { core in
                            CoreColumn(number: core, usage: cpu.cores.indices.contains(core) ? cpu.cores[core] : 0)
                        }
                    }
                }
            }
            if gpu.utilization != nil {
                Card(title: "GPU usage", subtitle: "\(gpu.name)\(gpu.cores > 0 ? ", \(gpu.cores) cores" : "") · \(Format.memory(gpu.memory)) of memory in use") {
                    LiveChart(series: [("GPU", Palette.blue, { $0.gpu.utilization ?? 0 })], maximum: 1, format: Format.percent)
                }
            }
        }
    }

    static func uptimeMinutes() -> Int {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 else { return 0 }
        return max(0, (Int(Date().timeIntervalSince1970) - boot.tv_sec) / 60)
    }
}

struct CoreColumn: View {
    let number: Int, usage: Double
    var body: some View {
        VStack(spacing: 5) {
            Text(Format.percent(usage)).font(.caption2).monospacedDigit().foregroundStyle(Palette.ink).fixedSize()
            ZStack(alignment: .bottom) {
                Rectangle().fill(Palette.grid)
                UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4).fill(Palette.blue)
                    .frame(height: max(1, 70 * usage))
            }
            .frame(maxWidth: 24).frame(height: 70)
            Text("\(number + 1)").font(.caption2).foregroundStyle(Palette.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Core \(number + 1), \(Format.percent(usage))")
    }
}

// MARK: Memory

struct MemoryBar: View {
    let memory: MemorySample
    var body: some View {
        CompositionBar(parts: [
            Part(name: "Apps", value: memory.app, color: Palette.blue),
            Part(name: "Wired (system)", value: memory.wired, color: Palette.orange),
            Part(name: "Compressed", value: memory.compressed, color: Palette.aqua),
            Part(name: "Cached files", value: memory.cached, color: Palette.yellow),
            Part(name: "Free", value: memory.free, color: Palette.grid),
        ], format: Format.memory)
    }
}

struct MemoryPage: View {
    @EnvironmentObject var store: VitalsStore
    var body: some View {
        let memory = store.now.memory
        PageScroll {
            Card(title: "Memory in use", subtitle: "Cached files are released when apps need the space") {
                MemoryBar(memory: memory)
                Divider()
                FactGrid(facts: [("Used", Format.memory(memory.used)), ("Installed", Format.memory(memory.total)),
                                 ("Swap on disk", memory.swapUsed == 0 ? "None" : Format.memory(memory.swapUsed))])
                PressureLabel(level: memory.pressure)
            }
            Card(title: "Memory usage", subtitle: "Share of installed memory, last 5 minutes") {
                LiveChart(series: [("Memory", Palette.blue, { $0.memory.fraction })], maximum: 1, format: Format.percent)
            }
            TopProcesses(title: "Top by memory", rows: store.processes.sorted { $0.memory > $1.memory }) { Format.memory($0.memory) }
        }
    }
}

struct PressureLabel: View {
    let level: Int
    var body: some View {
        let (text, symbol, color) = level >= 4 ? ("Memory pressure: critical", "exclamationmark.octagon.fill", Palette.critical)
            : level >= 2 ? ("Memory pressure: high", "exclamationmark.triangle.fill", Palette.warning)
            : ("Memory pressure: normal", "checkmark.circle.fill", Palette.good)
        Label { Text(text).foregroundStyle(Palette.ink) } icon: { Image(systemName: symbol).foregroundStyle(color) }
            .font(.callout)
    }
}

// MARK: Disk

struct DiskPage: View {
    @EnvironmentObject var store: VitalsStore
    @EnvironmentObject var scanner: FolderScanner

    var body: some View {
        PageScroll {
            // The startup volume reports itself as read-only because macOS seals it.
            let main = store.volumes.filter { $0.path == "/" || !$0.isReadOnly }
            let readOnly = store.volumes.filter { $0.path != "/" && $0.isReadOnly }
            ForEach(main) { volume in
                Card(title: volume.name, subtitle: "\(Format.file(volume.total)) \(volume.isInternal ? "internal" : "external")") {
                    CompositionBar(parts: [
                        Part(name: "Used", value: volume.used, color: Palette.blue),
                        Part(name: "Purgeable", value: volume.purgeable, color: Palette.orange),
                        Part(name: "Free", value: volume.available - volume.purgeable, color: Palette.grid),
                    ].filter { $0.name != "Purgeable" || $0.value > 0 }, format: Format.file)
                }
            }
            Card(title: "Disk activity", subtitle: "Last 5 minutes · since restart: \(Format.file(store.diskTotals.read)) read, \(Format.file(store.diskTotals.written)) written") {
                LiveChart(series: [("Read", Palette.blue, { $0.diskRead }), ("Write", Palette.orange, { $0.diskWrite })], format: Format.rate)
            }
            Card(title: "Largest folders", subtitle: "Your home folder and Applications") {
                HStack(spacing: 10) {
                    Button(scanner.finished ? "Measure again" : "Measure folders") { scanner.scan() }.disabled(scanner.isScanning)
                    if scanner.isScanning { ProgressView().controlSize(.small); Text("Measuring. This can take a few minutes.").foregroundStyle(Palette.secondary) }
                }
                if scanner.folders.isEmpty && !scanner.isScanning {
                    Text("macOS may ask for access to folders such as Documents. Folders you decline are undercounted.")
                        .font(.caption).foregroundStyle(Palette.secondary)
                }
                let largest = Double(scanner.folders.first?.bytes ?? 1)
                ForEach(scanner.folders.prefix(15)) { folder in
                    HStack(spacing: 12) {
                        Text((folder.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                            .frame(width: 170, alignment: .leading)
                        Meter(fraction: Double(folder.bytes) / max(1, largest))
                        Text(Format.file(folder.bytes)).monospacedDigit().foregroundStyle(Palette.secondary).frame(width: 80, alignment: .trailing)
                    }
                    .font(.callout)
                }
            }
            if !readOnly.isEmpty {
                Card(title: "Read-only volumes", subtitle: "Usually app installers you can eject in Finder") {
                    ForEach(readOnly) { volume in
                        HStack {
                            Text(volume.name)
                            Spacer()
                            Text(Format.file(volume.total)).monospacedDigit().foregroundStyle(Palette.secondary)
                        }
                        .font(.callout)
                    }
                }
            }
        }
    }
}

// MARK: Network

struct NetworkPage: View {
    @EnvironmentObject var store: VitalsStore
    var body: some View {
        PageScroll {
            Card(title: "Right now") {
                FactGrid(facts: [("Download", Format.rate(store.now.download)), ("Upload", Format.rate(store.now.upload))])
            }
            Card(title: "Network activity", subtitle: "Last 5 minutes") {
                LiveChart(series: [("Download", Palette.blue, { $0.download }), ("Upload", Palette.orange, { $0.upload })], format: Format.rate)
            }
            let active = store.interfaces.filter { $0.address != nil || $0.received + $0.sent > 0 }
            Card(title: "Connections", subtitle: "Totals since restart") {
                if active.isEmpty { Text("No active connections").foregroundStyle(Palette.secondary) }
                ForEach(active) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                            Text([item.id, item.address].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(Palette.secondary)
                        }
                        Spacer()
                        Text("\(Format.file(item.received)) down, \(Format.file(item.sent)) up").monospacedDigit().foregroundStyle(Palette.secondary)
                    }
                }
            }
        }
    }
}

// MARK: Battery

func batteryStatus(_ b: BatterySample) -> String {
    if b.isCharging { return b.minutesRemaining.map { "Full in \(Format.duration(minutes: $0))" } ?? "Charging" }
    if b.onPower { return "Plugged in, not charging" }
    return b.minutesRemaining.map { "\(Format.duration(minutes: $0)) left" } ?? "On battery"
}

struct BatteryPage: View {
    @EnvironmentObject var store: VitalsStore
    var body: some View {
        PageScroll {
            if let b = store.now.battery {
                Card(title: "Battery", subtitle: batteryStatus(b)) {
                    Text(Format.percent(b.charge)).font(.system(size: 44, weight: .light).width(.expanded)).monospacedDigit().foregroundStyle(Palette.ink)
                    Meter(fraction: b.charge)
                    FactGrid(facts: [
                        ("Health", b.health.map(Format.percent) ?? "Unknown"),
                        ("Charge cycles", b.cycles.map(String.init) ?? "Unknown"),
                        ((b.watts ?? 0) > 0 ? "Charging at" : "Power draw", b.watts.map { String(format: "%.1f W", abs($0)) } ?? "Unknown"),
                    ] + (b.temperature.map { [("Temperature", String(format: "%.1f °C", $0))] } ?? []))
                }
                Card(title: "Battery power", subtitle: "Watts flowing in or out, last 5 minutes") {
                    LiveChart(series: [("Power", Palette.blue, { abs($0.battery?.watts ?? 0) })],
                              maximum: max(10, (store.recent.compactMap { $0.battery?.watts.map(abs) }.max() ?? 0) * 1.1)) { String(format: "%.0f W", $0) }
                }
            } else {
                Card(title: "Battery") { Text("This Mac has no battery.").foregroundStyle(Palette.secondary) }
            }
        }
    }
}

// MARK: Processes

final class ProcessFilter: ObservableObject {
    @Published var text = ""
    @Published var order = [KeyPathComparator(\ProcessRow.cpu, order: .reverse)]
}

struct ProcessesPage: View {
    @EnvironmentObject var store: VitalsStore
    @StateObject private var filter = ProcessFilter()

    var body: some View {
        let rows = store.processes
            .filter { filter.text.isEmpty || $0.name.localizedCaseInsensitiveContains(filter.text) || String($0.id) == filter.text }
            .sorted(using: filter.order)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                TextField("Search by name or PID", text: $filter.text).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                Spacer()
                Text("\(rows.count) processes").foregroundStyle(Palette.secondary)
            }
            .padding(12)
            Table(rows, sortOrder: $filter.order) {
                TableColumn("Name", value: \.name)
                TableColumn("CPU", value: \.cpu) { Text(String(format: "%.1f%%", $0.cpu)).monospacedDigit() }.width(70)
                TableColumn("Memory", value: \.memory) { Text(Format.memory($0.memory)).monospacedDigit() }.width(90)
                TableColumn("PID", value: \.id) { Text(String($0.id)).monospacedDigit() }.width(70)
                TableColumn("User", value: \.user).width(120)
            }
            .scrollContentBackground(.hidden)
            .alternatingRowBackgrounds(.disabled)
            Text("CPU is a share of one core, so busy apps can pass 100%. Memory includes shared memory, so it can differ from Activity Monitor.")
                .font(.caption).foregroundStyle(Palette.secondary).padding(10)
        }
        .background(PageBackground())
    }
}

// MARK: History

enum HistoryRange: String, CaseIterable, Identifiable {
    case hour = "1 hour", day = "24 hours", week = "7 days", month = "30 days"
    var id: String { rawValue }
    var seconds: Double { [.hour: 3600, .day: 86400, .week: 604_800, .month: 2_592_000][self]! }
    var bucket: Double { [.hour: 60, .day: 600, .week: 3600, .month: 14400][self]! }
    var bucketName: String { [.hour: "minute", .day: "10 minutes", .week: "hour", .month: "4 hours"][self]! }
}

final class HistoryOptions: ObservableObject {
    @Published var range = HistoryRange.hour
    @Published var exportError: String?
}

struct HistoryPage: View {
    @EnvironmentObject var history: HistoryStore
    @StateObject private var options = HistoryOptions()

    var body: some View {
        let range = options.range, end = Date(), start = end.addingTimeInterval(-range.seconds)
        let raw = history.records.filter { $0.t >= start }
        let data = HistoryStore.bucket(raw, seconds: range.bucket)
        PageScroll {
            HStack {
                Picker("Range", selection: $options.range) { ForEach(HistoryRange.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 380)
                Spacer()
                Button("Export CSV…") { export(raw) }.disabled(raw.isEmpty)
            }
            if let error = history.writeError ?? options.exportError {
                Label("Couldn't save: \(error)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Palette.ink)
            }
            if raw.isEmpty {
                Card(title: "No history yet") {
                    Text("MacVitals saves a reading every minute while it is running, including from the menu bar. The first one appears within a minute.")
                        .foregroundStyle(Palette.secondary)
                }
            } else {
                let total = HistoryStore.bucket(raw, seconds: .greatestFiniteMagnitude)[0]
                Card(title: "Summary", subtitle: "\(Format.duration(minutes: raw.count)) recorded in the last \(range.rawValue)") {
                    FactGrid(facts: [
                        ("Average CPU", Format.percent(total.cpu)), ("Peak CPU", Format.percent(total.cpuMax)),
                        ("Average memory", Format.percent(total.mem)), ("Peak memory", Format.percent(total.memMax)),
                        ("Downloaded", Format.file(total.down)), ("Uploaded", Format.file(total.up)),
                        ("Disk read", Format.file(total.read)), ("Disk written", Format.file(total.write)),
                    ] + (total.temp.map { [("Average chip temperature", Format.temperature($0))] } ?? [])
                      + (total.tempMax.map { [("Hottest spot", Format.temperature($0))] } ?? []))
                }
                chart("CPU and memory", "Average per \(range.bucketName)", data, start...end, 1, Format.percent,
                      [("CPU", Palette.blue, { $0.cpu }), ("Memory", Palette.orange, { $0.mem })])
                if data.contains(where: { $0.temp != nil }) {
                    chart("Chip temperature", "Average and hottest spot per \(range.bucketName)", data.filter { $0.temp != nil }, start...end, 110, Format.temperature,
                          [("Average", Palette.blue, { $0.temp ?? 0 }), ("Hottest spot", Palette.orange, { $0.tempMax ?? 0 })])
                }
                chart("Network data", "Total per \(range.bucketName)", data, start...end, nil, Format.file,
                      [("Download", Palette.blue, { $0.down }), ("Upload", Palette.orange, { $0.up })])
                chart("Disk data", "Total per \(range.bucketName)", data, start...end, nil, Format.file,
                      [("Read", Palette.blue, { $0.read }), ("Write", Palette.orange, { $0.write })])
                if data.contains(where: { $0.battery != nil }) {
                    chart("Battery charge", "Average per \(range.bucketName)", data.filter { $0.battery != nil }, start...end, 1, Format.percent,
                          [("Charge", Palette.blue, { $0.battery ?? 0 })])
                }
            }
        }
    }

    private func chart(_ title: String, _ subtitle: String, _ data: [MinuteRecord], _ domain: ClosedRange<Date>, _ maximum: Double?,
                       _ format: @escaping (Double) -> String, _ series: [(String, Color, (MinuteRecord) -> Double)]) -> some View {
        Card(title: title, subtitle: subtitle) {
            TimeChart(series: series.map { item in Series(name: item.0, color: item.1, points: data.map { (max($0.t, domain.lowerBound), item.2($0)) }) },
                      domain: domain, gap: options.range.bucket * 1.5, maximum: maximum, format: format)
        }
    }

    private func export(_ records: [MinuteRecord]) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "MacVitals history.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try HistoryStore.csv(records).write(to: url, atomically: true, encoding: .utf8)
            options.exportError = nil
        } catch { options.exportError = error.localizedDescription }
    }
}
