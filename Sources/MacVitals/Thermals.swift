import Darwin
import Foundation

// Reads the temperature sensors inside the Mac. No admin rights needed.

struct TemperatureSensor: Identifiable {
    enum Kind: String, CaseIterable {
        case performance = "Performance cores", efficiency = "Efficiency cores", graphics = "Graphics"
        case chip = "Chip", storage = "Storage", battery = "Battery", other = "Other"
        /// Sensors on the processor die, which together give the chip temperature.
        var isOnChip: Bool { self == .performance || self == .efficiency || self == .graphics || self == .chip }
    }
    let name: String, kind: Kind, celsius: Double
    var id: String { name }
}

struct ThermalSample {
    var sensors: [TemperatureSensor] = []

    private var chipReadings: [Double] { sensors.filter(\.kind.isOnChip).map(\.celsius) }
    /// Average of every sensor on the chip, or nil when this Mac doesn't report any.
    var chip: Double? { Self.average(chipReadings) }
    var hottest: Double? { chipReadings.max() }
    func average(_ kind: TemperatureSensor.Kind) -> Double? { Self.average(sensors.filter { $0.kind == kind }.map(\.celsius)) }

    private static func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

/// Apple Silicon publishes its sensors through the HID event system. Apple doesn't document these calls,
/// so they are looked up by name: if macOS ever removes one, the app shows "no sensors" instead of crashing.
final class ThermalSampler {
    private typealias Pointer = UnsafeMutableRawPointer
    private typealias Create = @convention(c) (Pointer?) -> Pointer?
    private typealias SetMatching = @convention(c) (Pointer, Pointer) -> Void
    private typealias CopyServices = @convention(c) (Pointer) -> Pointer?
    private typealias CopyProperty = @convention(c) (Pointer, Pointer) -> Pointer?
    private typealias CopyEvent = @convention(c) (Pointer, Int64, Int32, Int64) -> Pointer?
    private typealias FloatValue = @convention(c) (Pointer, Int32) -> Double

    private static let temperatureEvent: Int64 = 15
    private static let temperatureField: Int32 = 15 << 16

    private let client: Pointer
    private let copyServices: CopyServices, copyProperty: CopyProperty, copyEvent: CopyEvent, floatValue: FloatValue
    private var services: [(pointer: Pointer, name: String)] = []
    private var servicesOwner: AnyObject?      // keeps the service pointers above alive
    private var readings = 0

    init?() {
        guard let library = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let create = dlsym(library, "IOHIDEventSystemClientCreate"),
              let match = dlsym(library, "IOHIDEventSystemClientSetMatching"),
              let services = dlsym(library, "IOHIDEventSystemClientCopyServices"),
              let property = dlsym(library, "IOHIDServiceClientCopyProperty"),
              let event = dlsym(library, "IOHIDServiceClientCopyEvent"),
              let value = dlsym(library, "IOHIDEventGetFloatValue"),
              let client = unsafeBitCast(create, to: Create.self)(nil) else { return nil }
        self.client = client
        copyServices = unsafeBitCast(services, to: CopyServices.self)
        copyProperty = unsafeBitCast(property, to: CopyProperty.self)
        copyEvent = unsafeBitCast(event, to: CopyEvent.self)
        floatValue = unsafeBitCast(value, to: FloatValue.self)
        // Apple's vendor page, temperature sensor usage.
        let filter = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as NSDictionary
        withExtendedLifetime(filter) {
            unsafeBitCast(match, to: SetMatching.self)(client, Unmanaged.passUnretained(filter).toOpaque())
        }
    }

    deinit { Unmanaged<AnyObject>.fromOpaque(client).release() }

    func sample() -> ThermalSample {
        if readings % 150 == 0 { findServices() }      // look for new sensors about every five minutes
        readings += 1

        // Several sensors can share a name, so those are averaged.
        var values: [String: [Double]] = [:]
        for service in services {
            guard let event = copyEvent(service.pointer, Self.temperatureEvent, 0, 0) else { continue }
            let celsius = floatValue(event, Self.temperatureField)
            Unmanaged<AnyObject>.fromOpaque(event).release()
            // Unused sensors report values such as 0 or -9200.
            if celsius > 1, celsius < 130 { values[service.name, default: []].append(celsius) }
        }
        let sensors = values.map { name, list in
            TemperatureSensor(name: name, kind: Self.kind(of: name), celsius: list.reduce(0, +) / Double(list.count))
        }
        return ThermalSample(sensors: sensors.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
    }

    private func findServices() {
        services = []
        servicesOwner = nil
        guard let raw = copyServices(client) else { return }
        let owner = Unmanaged<AnyObject>.fromOpaque(raw).takeRetainedValue()
        guard let list = owner as? NSArray else { return }
        servicesOwner = owner
        let key = "Product" as NSString
        for item in list {
            let pointer = Unmanaged.passUnretained(item as AnyObject).toOpaque()
            guard let property = copyProperty(pointer, Unmanaged.passUnretained(key).toOpaque()),
                  let name = Unmanaged<AnyObject>.fromOpaque(property).takeRetainedValue() as? String,
                  !name.contains("tcal") else { continue }      // a fixed calibration value, not a reading
            services.append((pointer, name))
        }
    }

    /// Chips name their sensors differently. M1 names each core type; newer chips mostly use "PMU tdie".
    static func kind(of name: String) -> TemperatureSensor.Kind {
        let n = name.lowercased()
        if n.contains("gas gauge") || n.contains("battery") { return .battery }
        if n.contains("nand") || n.contains("ssd") { return .storage }
        if n.hasPrefix("pacc") { return .performance }
        if n.hasPrefix("eacc") { return .efficiency }
        if n.hasPrefix("gpu") { return .graphics }
        if n.contains("tdie") || n.contains("soc") || n.hasPrefix("ane") || n.hasPrefix("isp") { return .chip }
        return .other
    }
}

extension Format {
    static func temperature(_ celsius: Double) -> String { "\(Int(celsius.rounded()))°C" }
    static func degrees(_ celsius: Double?) -> String { celsius.map { "\(Int($0.rounded()))°" } ?? "--" }
}

/// What macOS itself says about heat.
func thermalStateName(_ state: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState) -> String {
    switch state {
    case .nominal: "Normal"
    case .fair: "Slightly warm"
    case .serious: "Hot, slowing down"
    case .critical: "Very hot, slowing down"
    @unknown default: "Unknown"
    }
}
