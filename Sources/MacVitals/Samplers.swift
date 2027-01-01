import Darwin
import Foundation
import IOKit
import IOKit.ps
import SystemConfiguration

// Each sampler reads one kind of system counter. None of them need admin rights.

// MARK: Helpers

func sysctlInt(_ name: String) -> Int? {
    var value: Int64 = 0
    var size = MemoryLayout<Int64>.size
    guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
    // Little-endian: a 4-byte result leaves the upper half zero.
    return Int(value)
}

func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buffer = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
    return String(cString: buffer)
}

/// Calls `body` with every IOKit service of the given class.
func forEachService(_ className: String, _ body: (io_registry_entry_t) -> Void) {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == KERN_SUCCESS
    else { return }
    defer { IOObjectRelease(iterator) }
    while case let service = IOIteratorNext(iterator), service != 0 {
        body(service)
        IOObjectRelease(service)
    }
}

func ioProperty(_ entry: io_registry_entry_t, _ key: String) -> Any? {
    IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}

/// Counter difference that treats a reset (device unplugged, counter restarted) as zero.
func delta(_ now: UInt64, _ before: UInt64) -> UInt64 { now >= before ? now - before : 0 }

// MARK: CPU

struct CoreGroup: Identifiable {
    let name: String
    let cores: [Int]
    var id: String { name }
}

struct CPUSample {
    var user = 0.0, system = 0.0          // fractions of all cores, 0...1
    var cores: [Double] = []              // busy fraction per core
    var load: [Double] = [0, 0, 0]
    var total: Double { user + system }
}

final class CPUSampler {
    private var previous: [[UInt32]] = []

    func sample() -> CPUSample {
        var result = CPUSample()
        getloadavg(&result.load, 3)

        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return result }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }

        let states = Int(CPU_STATE_MAX)
        let current = (0..<Int(count)).map { cpu in
            (0..<states).map { UInt32(bitPattern: info[cpu * states + $0]) }
        }
        defer { previous = current }
        guard previous.count == current.count else {
            result.cores = Array(repeating: 0, count: current.count)
            return result
        }

        var user = 0.0, system = 0.0, all = 0.0
        for (now, before) in zip(current, previous) {
            let ticks = zip(now, before).map { Double($0 &- $1) }
            let total = ticks.reduce(0, +)
            let u = ticks[Int(CPU_STATE_USER)] + ticks[Int(CPU_STATE_NICE)]
            let s = ticks[Int(CPU_STATE_SYSTEM)]
            result.cores.append(total > 0 ? (u + s) / total : 0)
            user += u; system += s; all += total
        }
        if all > 0 { result.user = user / all; result.system = system / all }
        return result
    }

    /// Which logical cores belong to which core type, fastest first.
    /// Read from the device tree because the numbering order differs between chips.
    static func coreGroups() -> [CoreGroup] {
        let count = sysctlInt("hw.logicalcpu") ?? ProcessInfo.processInfo.processorCount
        let single = [CoreGroup(name: "Cores", cores: Array(0..<count))]

        var byType: [String: [Int]] = [:]
        let cpus = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard cpus != 0 else { return single }
        defer { IOObjectRelease(cpus) }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(cpus, "IODeviceTree", &iterator) == KERN_SUCCESS else { return single }
        defer { IOObjectRelease(iterator) }
        while case let cpu = IOIteratorNext(iterator), cpu != 0 {
            defer { IOObjectRelease(cpu) }
            guard let id = (ioProperty(cpu, "logical-cpu-id") as? NSNumber)?.intValue,
                  let data = ioProperty(cpu, "cluster-type") as? Data else { continue }
            let type = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
            byType[type, default: []].append(id)
        }
        guard byType.values.map(\.count).reduce(0, +) == count else { return single }

        let rank = ["P": 0, "M": 1, "E": 2]
        let types = byType.keys.sorted { (rank[$0] ?? 9, $0) < (rank[$1] ?? 9, $1) }
        return types.enumerated().map { level, type in
            let cores = byType[type]!.sorted()
            // Only trust Apple's name for this level when the core counts agree.
            let matches = sysctlInt("hw.perflevel\(level).logicalcpu") == cores.count
            let name = matches ? sysctlString("hw.perflevel\(level).name") : nil
            return CoreGroup(name: name ?? "Type \(type)", cores: cores)
        }
    }
}

// MARK: Memory

struct MemorySample {
    var total: UInt64 = 0
    var app: UInt64 = 0, wired: UInt64 = 0, compressed: UInt64 = 0, cached: UInt64 = 0
    var swapUsed: UInt64 = 0, swapTotal: UInt64 = 0
    var pressure = 1                       // 1 normal, 2 warning, 4 critical
    var used: UInt64 { app + wired + compressed }
    var free: UInt64 { total > used + cached ? total - used - cached : 0 }
    var fraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

enum MemorySampler {
    static func sample() -> MemorySample {
        var result = MemorySample()
        result.total = ProcessInfo.processInfo.physicalMemory

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if status == KERN_SUCCESS {
            let page = UInt64(getpagesize())
            // Same grouping Activity Monitor uses.
            result.app = delta(UInt64(stats.internal_page_count), UInt64(stats.purgeable_count)) * page
            result.wired = UInt64(stats.wire_count) * page
            result.compressed = UInt64(stats.compressor_page_count) * page
            result.cached = (UInt64(stats.external_page_count) + UInt64(stats.purgeable_count)) * page
        }

        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            result.swapUsed = swap.xsu_used
            result.swapTotal = swap.xsu_total
        }
        result.pressure = sysctlInt("kern.memorystatus_vm_pressure_level") ?? 1
        return result
    }
}

// MARK: Disk

struct Volume: Identifiable {
    let path: String, name: String
    let total: UInt64, available: UInt64, purgeable: UInt64
    let isReadOnly: Bool, isInternal: Bool
    var used: UInt64 { total > available ? total - available : 0 }
    var fraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
    var id: String { path }
}

struct IOCounters { var read: UInt64 = 0, written: UInt64 = 0 }

enum DiskSampler {
    static func volumes() -> [Volume] {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey, .volumeIsReadOnlyKey, .volumeIsInternalKey,
        ]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys),
                                                         options: .skipHiddenVolumes) ?? []
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: keys), let total = v.volumeTotalCapacity, total > 0
            else { return nil }
            let free = UInt64(max(0, v.volumeAvailableCapacity ?? 0))
            // "Important usage" is what Finder shows: free space plus what macOS can purge.
            let important = UInt64(max(0, v.volumeAvailableCapacityForImportantUsage ?? 0))
            let available = max(free, important)
            return Volume(path: url.path, name: v.volumeName ?? url.lastPathComponent,
                          total: UInt64(total), available: available, purgeable: available - free,
                          isReadOnly: v.volumeIsReadOnly ?? false, isInternal: v.volumeIsInternal ?? false)
        }
    }

    /// Bytes moved since boot by physical drives. Mounted disk images are skipped,
    /// since their traffic already shows up on the drive that holds the image.
    static func counters() -> IOCounters {
        var result = IOCounters()
        forEachService("IOBlockStorageDriver") { driver in
            let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
            let link = IORegistryEntrySearchCFProperty(driver, kIOServicePlane, "Protocol Characteristics" as CFString,
                                                       kCFAllocatorDefault, options) as? [String: Any]
            if link?["Physical Interconnect"] as? String == "Virtual Interface" { return }
            guard let stats = ioProperty(driver, "Statistics") as? [String: Any] else { return }
            result.read += (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            result.written += (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
        return result
    }
}

// MARK: GPU

struct GPUInfo {
    var name = "GPU", cores = 0
    var utilization: Double?
    var memory: UInt64 = 0
}

enum GPUSampler {
    static func sample() -> GPUInfo {
        var result = GPUInfo()
        forEachService("IOAccelerator") { gpu in
            guard let stats = ioProperty(gpu, "PerformanceStatistics") as? [String: Any],
                  let busy = stats["Device Utilization %"] as? NSNumber else { return }
            result.utilization = max(result.utilization ?? 0, min(1, busy.doubleValue / 100))
            result.memory += (stats["In use system memory"] as? NSNumber)?.uint64Value ?? 0
            if let name = ioProperty(gpu, "model") as? String { result.name = name }
            if let cores = ioProperty(gpu, "gpu-core-count") as? NSNumber { result.cores = cores.intValue }
        }
        return result
    }
}

// MARK: Network

struct NetworkInterface: Identifiable {
    let id: String
    var name: String
    var address: String?
    var received: UInt64 = 0, sent: UInt64 = 0
}

enum NetworkSampler {
    static let displayNames: [String: String] = {
        var names: [String: String] = [:]
        for item in (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface]) ?? [] {
            if let bsd = SCNetworkInterfaceGetBSDName(item) as String?,
               let name = SCNetworkInterfaceGetLocalizedDisplayName(item) as String? { names[bsd] = name }
        }
        return names
    }()

    /// Physical interfaces only. VPN tunnels and bridges would count the same bytes twice.
    /// `netstat` is used because macOS cuts these counters to 32 bits (4 GB) for ordinary apps.
    static func interfaces() -> [NetworkInterface] {
        let addresses = ipv4Addresses()
        return (run("/usr/sbin/netstat", ["-ibn"]) ?? "").split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            // The address column can be empty, so byte counts are found from the end of the row.
            guard parts.count >= 10, parts[2].hasPrefix("<Link#"), parts[0].hasPrefix("en"),
                  let received = UInt64(parts[parts.count - 5]), let sent = UInt64(parts[parts.count - 2]) else { return nil }
            let bsd = parts[0].trimmingCharacters(in: ["*"])
            return NetworkInterface(id: bsd, name: displayNames[bsd] ?? bsd, address: addresses[bsd],
                                    received: received, sent: sent)
        }
    }

    private static func ipv4Addresses() -> [String: String] {
        var result: [String: String] = [:]
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return result }
        defer { freeifaddrs(head) }
        var cursor = head
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                result[String(cString: entry.pointee.ifa_name)] = String(cString: host)
            }
        }
        return result
    }
}

// MARK: Battery

struct BatterySample {
    var charge = 0.0                       // 0...1
    var isCharging = false, onPower = false
    var minutesRemaining: Int?             // until empty, or until full while charging
    var cycles: Int?
    var health: Double?                    // current full capacity compared with the design capacity
    var temperature: Double?               // °C
    var watts: Double?                     // positive while charging, negative while draining
}

enum BatterySampler {
    /// Returns nil on Macs without a battery.
    static func sample() -> BatterySample? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        let sources = list.compactMap { IOPSGetPowerSourceDescription(blob, $0)?.takeUnretainedValue() as? [String: Any] }
        guard let source = sources.first(where: { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType }),
              let current = source[kIOPSCurrentCapacityKey] as? Int,
              let maximum = source[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { return nil }

        var result = BatterySample()
        result.charge = Double(current) / Double(maximum)
        result.isCharging = source[kIOPSIsChargingKey] as? Bool ?? false
        result.onPower = source[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        let key = result.isCharging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
        if result.isCharging || !result.onPower, let minutes = source[key] as? Int, minutes > 0 {
            result.minutesRemaining = minutes
        }

        forEachService("AppleSmartBattery") { battery in
            let nested = ioProperty(battery, "BatteryData") as? [String: Any]
            func number(_ key: String) -> NSNumber? {
                (ioProperty(battery, key) as? NSNumber) ?? (nested?[key] as? NSNumber)
            }
            result.cycles = number("CycleCount")?.intValue
            if let full = number("NominalChargeCapacity") ?? number("AppleRawMaxCapacity"),
               let design = number("DesignCapacity"), design.doubleValue > 0 {
                result.health = min(1, full.doubleValue / design.doubleValue)   // new cells can exceed 100%
            }
            if let t = number("Temperature")?.doubleValue, t > 0 { result.temperature = t / 100 }
            if let volts = number("Voltage")?.doubleValue, let amps = number("Amperage")?.int64Value {
                result.watts = volts * Double(amps) / 1_000_000
            }
        }
        return result
    }
}

// MARK: Processes

struct ProcessRow: Identifiable {
    let id: Int32
    let cpu: Double                        // percent of one core, so it can exceed 100
    let memory: UInt64
    let user: String, name: String
}

enum ProcessSampler {
    /// `ps` is used because it can report on every user's processes without admin rights.
    static func sample() -> [ProcessRow] {
        guard let output = run("/bin/ps", ["-Aceo", "pid=,pcpu=,rss=,user=,comm="]) else { return [] }
        return output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard parts.count == 5, let pid = Int32(parts[0]),
                  let cpu = Double(parts[1].replacingOccurrences(of: ",", with: ".")),
                  let rss = UInt64(parts[2]) else { return nil }
            return ProcessRow(id: pid, cpu: cpu, memory: rss * 1024, user: String(parts[3]),
                              name: parts[4].trimmingCharacters(in: .whitespaces))
        }
    }
}

/// Runs a tool and returns what it printed, even when it exits with an error.
func run(_ path: String, _ arguments: [String]) -> String? {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}
