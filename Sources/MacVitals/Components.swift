import Charts
import SwiftUI

struct Card<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold).width(.expanded)).foregroundStyle(Palette.ink)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(Palette.secondary) }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
    }
}

struct StatTile: View {
    let title: String, symbol: String, value: String, detail: String
    var fraction: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol).font(.subheadline).foregroundStyle(Palette.secondary)
            Text(value).font(.system(size: 24, weight: .light).width(.expanded)).monospacedDigit().foregroundStyle(Palette.ink)
                .lineLimit(1).minimumScaleFactor(0.5)
            Text(detail).font(.caption).foregroundStyle(Palette.secondary).lineLimit(1)
            if let fraction { Meter(fraction: fraction) } else { Color.clear.frame(height: 8) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
        .accessibilityElement(children: .combine)
    }
}

/// A row of small lights that fills from the left.
struct Meter: View {
    let fraction: Double
    var color = Palette.blue
    var body: some View {
        Canvas { context, size in
            let count = max(1, Int((size.width + 2) / 5))
            let share = min(1, max(0, fraction))
            // Any activity lights at least one.
            let lit = share > 0.005 ? max(1, Int((share * Double(count)).rounded())) : 0
            for index in 0..<count {
                let light = CGRect(x: CGFloat(index) * 5, y: 0, width: 3, height: size.height)
                context.fill(Path(light), with: .color(index < lit ? color : Palette.grid))
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

struct Part: Identifiable {
    let name: String, value: UInt64, color: Color
    var id: String { name }
}

/// One bar split into parts, with every value listed underneath.
struct CompositionBar: View {
    let parts: [Part]
    let format: (UInt64) -> String

    var body: some View {
        let total = max(1, Double(parts.map(\.value).reduce(0, +)))
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { geo in
                let width = geo.size.width - 2 * CGFloat(parts.count - 1)
                HStack(spacing: 2) {
                    ForEach(parts) { part in
                        Rectangle().fill(part.color)
                            .frame(width: max(0, width * Double(part.value) / total))
                            .help("\(part.name): \(format(part.value))")
                    }
                }
            }
            .frame(height: 20)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: 10) {
                ForEach(parts) { part in
                    HStack(alignment: .top, spacing: 7) {
                        RoundedRectangle(cornerRadius: 2).fill(part.color).frame(width: 10, height: 10).padding(.top, 3)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(part.name).font(.caption).foregroundStyle(Palette.secondary)
                            Text(format(part.value)).font(.callout.weight(.medium)).foregroundStyle(Palette.ink)
                        }
                    }
                }
            }
        }
    }
}

struct FactGrid: View {
    let facts: [(String, String)]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 14) {
            ForEach(facts, id: \.0) { fact in
                VStack(alignment: .leading, spacing: 2) {
                    Text(fact.0).font(.caption).foregroundStyle(Palette.secondary)
                    Text(fact.1).font(.title3.weight(.medium)).foregroundStyle(Palette.ink)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: Time chart

struct Series: Identifiable {
    let name: String, color: Color
    let points: [(time: Date, value: Double)]
    var id: String { name }
}

final class HoverState: ObservableObject { @Published var time: Date? }

struct TimeChart: View {
    let series: [Series]
    let domain: ClosedRange<Date>
    /// Points further apart than this are not joined, so time the app wasn't running shows as a gap.
    let gap: TimeInterval
    var maximum: Double?
    var height: CGFloat = 150
    let format: (Double) -> String
    @StateObject private var hover = HoverState()

    private struct Mark: Identifiable {
        let id: Int, series: String, color: Color, time: Date, value: Double
    }

    private var marks: [Mark] {
        var result: [Mark] = []
        for item in series {
            var segment = 0
            var last: Date?
            for point in item.points {
                if let last, point.time.timeIntervalSince(last) > gap { segment += 1 }
                last = point.time
                result.append(Mark(id: result.count, series: "\(item.name)-\(segment)", color: item.color,
                                   time: point.time, value: point.value))
            }
        }
        return result
    }

    /// The reading nearest the pointer, or nil over a gap.
    private var selected: Date? {
        guard let time = hover.time,
              let near = series.first?.points.min(by: {
                  abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time))
              })?.time, abs(near.timeIntervalSince(time)) <= gap else { return nil }
        return near
    }

    var body: some View {
        let top = maximum ?? max(1000, (series.flatMap(\.points).map(\.value).max() ?? 0) * 1.1)
        let selected = selected
        let longRange = domain.upperBound.timeIntervalSince(domain.lowerBound) > 86400
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                if series.count > 1 || selected != nil {
                    ForEach(series) { item in
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 1).fill(item.color).frame(width: 12, height: 3)
                            Text(item.name).foregroundStyle(Palette.secondary)
                            if let selected, let value = item.points.first(where: { $0.time == selected })?.value {
                                Text(format(value)).foregroundStyle(Palette.ink).fontWeight(.semibold)
                            }
                        }
                    }
                }
                Spacer()
                if let selected {
                    Text(selected.formatted(date: longRange ? .abbreviated : .omitted,
                                            time: gap < 60 ? .standard : .shortened))
                        .foregroundStyle(Palette.secondary)
                }
            }
            .font(.caption).monospacedDigit().frame(height: 14)

            Chart {
                ForEach(marks) { mark in
                    if series.count == 1 {
                        AreaMark(x: .value("Time", mark.time), y: .value("Value", mark.value), series: .value("Series", mark.series))
                            .foregroundStyle(LinearGradient(colors: [mark.color.opacity(0.35), mark.color.opacity(0)], startPoint: .top, endPoint: .bottom))
                    }
                    LineMark(x: .value("Time", mark.time), y: .value("Value", mark.value), series: .value("Series", mark.series))
                        .foregroundStyle(mark.color)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                if let selected {
                    RuleMark(x: .value("Time", selected)).foregroundStyle(Palette.secondary).lineStyle(StrokeStyle(lineWidth: 1))
                    ForEach(series) { item in
                        if let value = item.points.first(where: { $0.time == selected })?.value {
                            PointMark(x: .value("Time", selected), y: .value("Value", value))
                                .foregroundStyle(item.color).symbolSize(64)
                        }
                    }
                }
            }
            .chartXScale(domain: domain)
            .chartYScale(domain: 0...top)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            // Fixed size, so the label nearest the edge isn't cut short.
                            Text(date, format: longRange ? .dateTime.month(.abbreviated).day() : .dateTime.hour().minute())
                                .foregroundStyle(Palette.secondary).fixedSize()
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Palette.grid)
                    AxisValueLabel { if let v = value.as(Double.self) { Text(format(v)).foregroundStyle(Palette.secondary) } }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                        if case .active(let point) = phase, let plot = proxy.plotFrame {
                            hover.time = proxy.value(atX: point.x - geo[plot].minX, as: Date.self)
                        } else {
                            hover.time = nil
                        }
                    }
                }
            }
            .frame(height: height)
        }
    }
}
