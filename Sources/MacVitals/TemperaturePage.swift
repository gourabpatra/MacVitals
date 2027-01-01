import SwiftUI

struct TemperaturePage: View {
    @EnvironmentObject var store: VitalsStore

    /// Chip first, then whatever else this Mac reports.
    private var gauges: [(String, Double?)] {
        let now = store.now
        var list: [(String, Double?)] = [("Chip average", now.thermal.chip), ("Hottest spot", now.thermal.hottest)]
        for kind in [TemperatureSensor.Kind.performance, .efficiency, .graphics, .storage] {
            if let value = now.thermal.average(kind) { list.append((kind.rawValue, value)) }
        }
        if let battery = now.batteryTemperature { list.append(("Battery", battery)) }
        return list
    }

    var body: some View {
        let thermal = store.now.thermal
        PageScroll {
            Card(title: "Temperature", subtitle: "macOS reports: \(thermalStateName())") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: min(4, gauges.count)), spacing: 18) {
                    ForEach(gauges, id: \.0) { TemperatureGauge(title: $0.0, celsius: $0.1) }
                }
                if thermal.chip == nil {
                    Text("This Mac doesn't share its chip sensors with apps, so only the other readings are shown.")
                        .font(.caption).foregroundStyle(Palette.secondary)
                }
            }
            if thermal.chip != nil {
                Card(title: "Chip temperature", subtitle: "Last 5 minutes") {
                    LiveChart(series: [("Average", Palette.blue, { $0.thermal.chip ?? 0 }),
                                       ("Hottest spot", Palette.orange, { $0.thermal.hottest ?? 0 })],
                              maximum: 110, format: Format.temperature)
                }
            }
            if !thermal.sensors.isEmpty {
                Card(title: "All sensors", subtitle: "\(thermal.sensors.count) sensors, with the names Apple gives them") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 24)], spacing: 9) {
                        ForEach(thermal.sensors) { SensorRow(sensor: $0) }
                    }
                }
            }
        }
    }
}

struct SensorRow: View {
    let sensor: TemperatureSensor
    var body: some View {
        HStack(spacing: 10) {
            Text(sensor.name).lineLimit(1).truncationMode(.middle).foregroundStyle(Palette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Meter(fraction: Heat.fraction(sensor.celsius), color: Heat.color(sensor.celsius)).frame(width: 60)
            Text(String(format: "%.1f°", sensor.celsius)).monospacedDigit().foregroundStyle(Palette.secondary)
                .frame(width: 46, alignment: .trailing)
        }
        .font(.callout)
        .help(sensor.kind.rawValue)
        .accessibilityElement(children: .combine)
    }
}
