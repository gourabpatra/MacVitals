import AppKit
import SwiftUI

/// `MacVitals --self-check`: tests the readings and the history logic, and prints the values.
enum SelfCheck {
    static func run() -> Bool {
        var passed = true
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print("\(ok ? "PASS" : "FAIL")  \(name)  \(detail)")
            if !ok { passed = false }
        }

        let sampler = CPUSampler()
        _ = sampler.sample()
        Thread.sleep(forTimeInterval: 1)
        let cpu = sampler.sample()
        let groups = CPUSampler.coreGroups()
        check("cpu", (0...1.0001).contains(cpu.total) && cpu.cores.count == sysctlInt("hw.logicalcpu"), Format.percent(cpu.total))
        check("core groups", groups.flatMap(\.cores).sorted() == Array(0..<cpu.cores.count), groups.map { "\($0.name)=\($0.cores)" }.joined(separator: " "))

        let m = MemorySampler.sample()
        check("memory", m.used > 0 && m.used + m.cached <= m.total, "app=\(m.app) wired=\(m.wired) compressed=\(m.compressed) cached=\(m.cached) free=\(m.free)")
        let volumes = DiskSampler.volumes()
        check("volumes", volumes.contains { $0.path == "/" }, volumes.map { "\($0.name): \($0.used)/\($0.total) purgeable=\($0.purgeable)" }.joined(separator: "; "))
        let io = DiskSampler.counters()
        check("disk counters", io.read > 0, "read=\(io.read) written=\(io.written)")
        let network = NetworkSampler.interfaces()
        check("network", !network.isEmpty, network.filter { $0.received > 0 }.map { "\($0.id) \($0.name) in=\($0.received) out=\($0.sent)" }.joined(separator: "; "))
        print("INFO  gpu  \(GPUSampler.sample())")
        print("INFO  battery  \(BatterySampler.sample().map { "\($0)" } ?? "none")")
        let thermal = ThermalSampler()?.sample() ?? ThermalSample()
        check("temperatures", thermal.sensors.allSatisfy { (1...130).contains($0.celsius) },
              "\(thermal.sensors.count) sensors, chip \(Format.degrees(thermal.chip)), hottest \(Format.degrees(thermal.hottest))")
        for sensor in thermal.sensors { print("INFO  sensor  \(sensor.name)  \(sensor.kind.rawValue)  \(String(format: "%.1f", sensor.celsius))") }
        let processes = ProcessSampler.sample()
        check("processes", processes.contains { $0.id == 1 } && processes.contains { $0.id == getpid() }, "\(processes.count)")

        let labels = [500.0, 1000, 1500, 2000, 2500, 10_000].map(Format.rate)
        check("chart labels", Set(labels).count == labels.count, labels.joined(separator: ", "))

        // History: minute grouping, saving, reloading, expiry and bucketing, in a temporary file.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("macvitals-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        let base = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 3600).rounded(.down) * 3600 - 7200)
        let history = HistoryStore(file: file)
        for i in 0..<90 {                  // 3 minutes, one reading every 2 seconds
            var s = Snapshot()
            s.time = base.addingTimeInterval(Double(i) * 2)
            s.interval = 2
            s.download = 100
            s.cpu.user = i < 30 ? 0.2 : 0.5
            s.thermal.sensors = [TemperatureSensor(name: "a", kind: .chip, celsius: 40), TemperatureSensor(name: "b", kind: .chip, celsius: 60)]
            history.add(s)
        }
        history.flush()
        let r = history.records
        check("history minutes", r.count == 3 && r.allSatisfy { $0.n == 30 && abs($0.down - 6000) < 0.01 } && abs(r[0].cpu - 0.2) < 1e-9)
        check("history reload", HistoryStore(file: file).records.count == 3)
        let hour = HistoryStore.bucket(r, seconds: 3600)
        check("history bucket", hour.count == 1 && abs(hour[0].cpu - 0.4) < 1e-9 && abs(hour[0].down - 18000) < 0.01 && hour[0].cpuMax == 0.5)
        check("history temperature", hour.first?.temp == 50 && hour.first?.tempMax == 60)
        // Records saved by version 1.0 have no temperature and must still load.
        let before = #"{"t":0,"n":1,"cpu":0,"cpuMax":0,"mem":0,"memMax":0,"down":0,"up":0,"read":0,"write":0}"#
        check("version 1.0 records", (try? JSONDecoder().decode(MinuteRecord.self, from: Data(before.utf8))) != nil)
        var old = r[0]
        old.t = Date().addingTimeInterval(-40 * 86400)
        if let line = try? JSONEncoder().encode(old), let handle = try? FileHandle(forWritingTo: file) {
            _ = try? handle.seekToEnd(); try? handle.write(contentsOf: line + Data("\n".utf8)); try? handle.close()
        }
        let reloaded = HistoryStore(file: file).records.count
        let lines = (try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n").count
        check("history expiry", reloaded == 3 && lines == 3)
        check("csv", HistoryStore.csv(r).split(separator: "\n").count == 4)
        return passed
    }
}

/// `MacVitals --snapshot <folder>`: draws every page to PNG files using live data and sample history.
enum Snapshots {
    static func run(directory: URL) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("macvitals-snapshot-\(UUID().uuidString).jsonl")
        let history = HistoryStore(file: file)
        for i in 0..<50 where !(20..<28).contains(i) {
            var s = Snapshot()
            s.time = Date().addingTimeInterval(Double(i - 51) * 60)
            s.interval = 60
            s.cpu.user = 0.3 + 0.2 * sin(Double(i) / 5)
            s.memory.total = 100; s.memory.app = UInt64(45 + i / 5)
            s.download = 200_000 * (1 + sin(Double(i) / 3)); s.upload = 40_000
            s.diskRead = 500_000; s.diskWrite = 900_000 * (1 + cos(Double(i) / 4))
            s.battery = BatterySample(charge: 1 - Double(i) / 100)
            s.thermal.sensors = [TemperatureSensor(name: "a", kind: .chip, celsius: 50 + 9 * sin(Double(i) / 5)),
                                 TemperatureSensor(name: "b", kind: .chip, celsius: 62 + 12 * sin(Double(i) / 5))]
            history.add(s)
        }
        history.flush()
        let store = VitalsStore(history: history)
        store.start()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var windows: [(String, NSWindow)] = []
        do {
            for page in Page.allCases {
                let view = PageView(page: page).environmentObject(store).environmentObject(history).environmentObject(FolderScanner()).environment(\.colorScheme, .dark).tint(Palette.blue)
                let window = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 900, height: 1280), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: .darkAqua)
                window.contentView = NSHostingView(rootView: view)
                window.orderBack(nil)
                windows.append((page.rawValue.replacingOccurrences(of: " & ", with: "-"), window))
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            for (name, window) in windows {
                guard let view = window.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: image)
                try? image.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent(name + ".png"))
            }
            try? FileManager.default.removeItem(at: file)
            exit(0)
        }
        app.run()
        exit(0)
    }
}
