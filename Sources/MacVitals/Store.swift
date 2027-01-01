import AppKit
import Combine
import Foundation

struct Snapshot {
    var time = Date()
    var cpu = CPUSample()
    var memory = MemorySample()
    var gpu = GPUInfo()
    var battery: BatterySample?
    var thermal = ThermalSample()
    /// The battery's own gauge first, since not every Mac has a separate battery sensor.
    var batteryTemperature: Double? { battery?.temperature ?? thermal.average(.battery) }
    var download = 0.0, upload = 0.0       // bytes per second
    var diskRead = 0.0, diskWrite = 0.0
    var interval = 0.0                     // seconds covered by the rates above
}

/// Reads every sensor on a background queue and publishes the results to the interface.
final class VitalsStore: ObservableObject {
    static let interval = 2.0
    static let liveWindow = 300.0          // seconds shown in live charts

    @Published private(set) var now = Snapshot()
    @Published private(set) var recent: [Snapshot] = []
    @Published private(set) var processes: [ProcessRow] = []
    @Published private(set) var volumes: [Volume] = []
    @Published private(set) var interfaces: [NetworkInterface] = []
    @Published private(set) var diskTotals = IOCounters()

    let coreGroups = CPUSampler.coreGroups()
    let chip = sysctlString("machdep.cpu.brand_string") ?? "Mac"
    let history: HistoryStore

    private let queue = DispatchQueue(label: "MacVitals.sampler", qos: .utility)
    private var timer: DispatchSourceTimer?
    private let cpuSampler = CPUSampler()
    private let thermalSampler = ThermalSampler()
    private var previous: (time: Date, disk: IOCounters, network: [String: NetworkInterface])?
    private var tick = 0

    init(history: HistoryStore) { self.history = history }

    var bootVolume: Volume? { volumes.first { $0.path == "/" } }

    func start() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: Self.interval, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.sample() }
        self.timer = timer
        timer.resume()
    }

    private func sample() {
        var s = Snapshot()
        s.cpu = cpuSampler.sample()
        s.memory = MemorySampler.sample()
        s.gpu = GPUSampler.sample()
        s.battery = BatterySampler.sample()
        s.thermal = thermalSampler?.sample() ?? ThermalSample()

        let disk = DiskSampler.counters()
        let interfaces = NetworkSampler.interfaces()
        if let previous {
            let seconds = s.time.timeIntervalSince(previous.time)
            if seconds > 0 {
                s.interval = seconds
                s.diskRead = Double(delta(disk.read, previous.disk.read)) / seconds
                s.diskWrite = Double(delta(disk.written, previous.disk.written)) / seconds
                for item in interfaces {
                    guard let old = previous.network[item.id] else { continue }
                    s.download += Double(delta(item.received, old.received)) / seconds
                    s.upload += Double(delta(item.sent, old.sent)) / seconds
                }
            }
        }
        previous = (s.time, disk, Dictionary(uniqueKeysWithValues: interfaces.map { ($0.id, $0) }))

        // Slower-moving data is refreshed less often to keep the app itself light.
        let processes = tick % 2 == 0 ? ProcessSampler.sample() : nil
        let volumes = tick % 15 == 0 ? DiskSampler.volumes() : nil
        tick += 1

        DispatchQueue.main.async { [self] in
            now = s
            self.interfaces = interfaces
            diskTotals = disk
            if let processes { self.processes = processes }
            if let volumes { self.volumes = volumes }
            guard s.interval > 0 else { return }     // the first reading has no rates yet
            recent.append(s)
            recent.removeAll { s.time.timeIntervalSince($0.time) > Self.liveWindow }
            history.add(s)
        }
    }
}

// MARK: History

/// One minute of activity. Bytes are totals; everything else is an average or a peak.
struct MinuteRecord: Codable {
    var t: Date
    var n: Int                             // readings in this minute
    var cpu: Double, cpuMax: Double
    var mem: Double, memMax: Double
    var gpu: Double?
    var battery: Double?
    var down: Double, up: Double
    var read: Double, write: Double
    var temp: Double?, tempMax: Double?    // chip, °C. Missing in records saved before version 1.1
}

/// Keeps per-minute records on disk for 30 days. Nothing leaves this Mac.
final class HistoryStore: ObservableObject {
    static let keepDays = 30.0
    @Published private(set) var records: [MinuteRecord] = []
    @Published private(set) var writeError: String?

    let file: URL
    private var pending: [Snapshot] = []

    init(file: URL? = nil) {
        self.file = file ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacVitals/history.jsonl")
        load()
    }

    private static func minute(_ date: Date) -> Int { Int(date.timeIntervalSince1970 / 60) }

    private func load() {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return }
        let decoder = JSONDecoder()
        let lines = text.split(separator: "\n")
        let cutoff = Date().addingTimeInterval(-Self.keepDays * 86400)
        let all = lines.compactMap { try? decoder.decode(MinuteRecord.self, from: Data($0.utf8)) }
        records = all.filter { $0.t > cutoff }.sorted { $0.t < $1.t }
        // Trim only expired records. Unreadable lines are left alone rather than erased.
        if records.count < all.count, all.count == lines.count {
            let encoder = JSONEncoder()
            let kept = records.compactMap { try? encoder.encode($0) }.map { String(decoding: $0, as: UTF8.self) + "\n" }
            try? kept.joined().write(to: file, atomically: true, encoding: .utf8)
        }
    }

    func add(_ s: Snapshot) {
        if let first = pending.first, Self.minute(first.time) != Self.minute(s.time) { flush() }
        pending.append(s)
    }

    /// Writes the minute in progress. Called when the minute ends and when the app quits.
    func flush() {
        guard let first = pending.first else { return }
        let count = Double(pending.count)
        func average(_ value: (Snapshot) -> Double) -> Double { pending.map(value).reduce(0, +) / count }
        func averageOptional(_ value: (Snapshot) -> Double?) -> Double? {
            let values = pending.compactMap(value)
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        func bytes(_ rate: (Snapshot) -> Double) -> Double { pending.map { rate($0) * $0.interval }.reduce(0, +) }
        let record = MinuteRecord(
            t: first.time, n: pending.count,
            cpu: average { $0.cpu.total }, cpuMax: pending.map(\.cpu.total).max() ?? 0,
            mem: average { $0.memory.fraction }, memMax: pending.map(\.memory.fraction).max() ?? 0,
            gpu: averageOptional { $0.gpu.utilization }, battery: averageOptional { $0.battery?.charge },
            down: bytes(\.download), up: bytes(\.upload), read: bytes(\.diskRead), write: bytes(\.diskWrite),
            temp: averageOptional { $0.thermal.chip }, tempMax: pending.compactMap(\.thermal.hottest).max())
        pending = []
        records.append(record)
        let cutoff = Date().addingTimeInterval(-Self.keepDays * 86400)
        if let oldest = records.first, oldest.t < cutoff { records.removeAll { $0.t < cutoff } }
        append(record)
    }

    private func append(_ record: MinuteRecord) {
        do {
            let line = try JSONEncoder().encode(record) + Data("\n".utf8)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: file.path) {
                try line.write(to: file)
            } else {
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: line)
            }
            writeError = nil
        } catch {
            writeError = error.localizedDescription
        }
    }

    /// Groups records into equal time steps so long ranges stay readable.
    static func bucket(_ records: [MinuteRecord], seconds: Double) -> [MinuteRecord] {
        let groups = Dictionary(grouping: records) { Int($0.t.timeIntervalSince1970 / seconds) }
        return groups.keys.sorted().map { key in
            let group = groups[key]!
            let n = Double(group.map(\.n).reduce(0, +))
            func average(_ value: (MinuteRecord) -> Double) -> Double {
                n > 0 ? group.map { value($0) * Double($0.n) }.reduce(0, +) / n : 0
            }
            func averageOptional(_ value: (MinuteRecord) -> Double?) -> Double? {
                let values = group.compactMap(value)
                return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
            }
            func sum(_ value: (MinuteRecord) -> Double) -> Double { group.map(value).reduce(0, +) }
            return MinuteRecord(
                t: Date(timeIntervalSince1970: Double(key) * seconds), n: Int(n),
                cpu: average(\.cpu), cpuMax: group.map(\.cpuMax).max() ?? 0,
                mem: average(\.mem), memMax: group.map(\.memMax).max() ?? 0,
                gpu: averageOptional(\.gpu), battery: averageOptional(\.battery),
                down: sum(\.down), up: sum(\.up), read: sum(\.read), write: sum(\.write),
                temp: averageOptional(\.temp), tempMax: group.compactMap(\.tempMax).max())
        }
    }

    static func csv(_ records: [MinuteRecord]) -> String {
        let format = ISO8601DateFormatter()
        func number(_ value: Double?) -> String { value.map { String(format: "%.4f", $0) } ?? "" }
        let rows = records.map { r in
            [format.string(from: r.t), number(r.cpu), number(r.cpuMax), number(r.mem), number(r.memMax),
             number(r.gpu), number(r.battery), String(Int(r.down)), String(Int(r.up)),
             String(Int(r.read)), String(Int(r.write)), number(r.temp), number(r.tempMax)].joined(separator: ",")
        }
        return (["time,cpu_avg,cpu_peak,memory_avg,memory_peak,gpu_avg,battery,download_bytes,upload_bytes,disk_read_bytes,disk_write_bytes,chip_celsius_avg,chip_celsius_peak"] + rows)
            .joined(separator: "\n") + "\n"
    }
}

// MARK: Folder sizes

struct FolderSize: Identifiable {
    let path: String, bytes: UInt64
    var id: String { path }
}

/// Measures the biggest folders. Runs only when asked, because macOS may prompt for access.
final class FolderScanner: ObservableObject {
    @Published private(set) var folders: [FolderSize] = []
    @Published private(set) var isScanning = false
    @Published private(set) var finished = false

    func scan() {
        guard !isScanning else { return }
        isScanning = true
        finished = false
        folders = []
        let home = NSHomeDirectory()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home)) ?? []
        let paths = names.map { home + "/" + $0 } + ["/Applications"]
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .utility
        for path in paths {
            queue.addOperation {
                guard let output = run("/usr/bin/du", ["-skx", path]),
                      let kilobytes = output.split(separator: "\t").first.flatMap({ UInt64($0) }) else { return }
                DispatchQueue.main.async {
                    self.folders.append(FolderSize(path: path, bytes: kilobytes * 1024))
                    self.folders.sort { $0.bytes > $1.bytes }
                }
            }
        }
        queue.addBarrierBlock {
            DispatchQueue.main.async { self.isScanning = false; self.finished = true }
        }
    }
}
