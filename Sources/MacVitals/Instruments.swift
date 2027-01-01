import SwiftUI

/// Panel outline with one cut corner, used by every card and tile.
struct CutCorner: InsettableShape {
    var cut: CGFloat = 16
    var radius: CGFloat = 6
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        var path = Path()
        path.move(to: CGPoint(x: r.minX + radius, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX - cut, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY + cut))
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: r.maxX - radius, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        path.addLine(to: CGPoint(x: r.minX + radius, y: r.maxY))
        path.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - radius), control: CGPoint(x: r.minX, y: r.maxY))
        path.addLine(to: CGPoint(x: r.minX, y: r.minY + radius))
        path.addQuadCurve(to: CGPoint(x: r.minX + radius, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> CutCorner { CutCorner(cut: cut, radius: radius, inset: inset + amount) }
}

extension View {
    /// The shared panel look: dark glass, hairline edge, brighter along the top.
    func panel() -> some View {
        background(CutCorner().fill(LinearGradient(colors: [Palette.cardTop, Palette.card], startPoint: .top, endPoint: .bottom)))
            .overlay(CutCorner().strokeBorder(LinearGradient(colors: [Palette.edge, Palette.grid], startPoint: .top, endPoint: .bottom)))
    }
}

/// Plain words and a colour for a temperature. Apple publishes no limits, so the steps are a guide.
enum Heat {
    static let range = 20.0...110.0
    static func color(_ celsius: Double?) -> Color {
        guard let celsius else { return Palette.secondary }
        return celsius < 65 ? Palette.aqua : celsius < 85 ? Palette.warning : Palette.critical
    }
    static func word(_ celsius: Double?) -> String {
        guard let celsius else { return "No sensor" }
        return celsius < 45 ? "Cool" : celsius < 65 ? "Normal" : celsius < 85 ? "Warm" : "Hot"
    }
    static func fraction(_ celsius: Double?) -> Double {
        guard let celsius else { return 0 }
        return min(1, max(0, (celsius - range.lowerBound) / (range.upperBound - range.lowerBound)))
    }
}

struct Arc: Shape {
    var start: Double, end: Double         // degrees, 0 at the top, clockwise
    var animatableData: Double {
        get { end }
        set { end = newValue }
    }
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: min(rect.width, rect.height) / 2,
                    startAngle: .degrees(start - 90), endAngle: .degrees(end - 90), clockwise: false)
        return path
    }
}

/// The main instrument. Outer ring: one spoke per CPU core, which fills outwards as the core works.
/// Middle ring: memory. Inner ring: chip temperature, with the number in the middle.
struct CoreDial: View {
    let cores: [Double], memory: Double, chip: Double?
    var size: CGFloat = 270

    var body: some View {
        let heat = Heat.color(chip)
        ZStack {
            Canvas { context, area in
                let center = CGPoint(x: area.width / 2, y: area.height / 2)
                let outer = area.width / 2, inner = outer - 34
                let count = max(1, cores.count)
                let step = 360.0 / Double(count)
                let gap = min(3.0, step * 0.18)
                func spoke(_ index: Int, to radius: CGFloat) -> Path {
                    let from = Angle.degrees(Double(index) * step + gap / 2 - 90)
                    let to = Angle.degrees(Double(index + 1) * step - gap / 2 - 90)
                    var path = Path()
                    path.addArc(center: center, radius: radius, startAngle: from, endAngle: to, clockwise: false)
                    path.addArc(center: center, radius: inner, startAngle: to, endAngle: from, clockwise: true)
                    path.closeSubpath()
                    return path
                }
                for index in 0..<count {
                    context.fill(spoke(index, to: outer), with: .color(Palette.grid))
                    let usage = cores.indices.contains(index) ? min(1, max(0, cores[index])) : 0
                    if usage > 0.01 {
                        context.fill(spoke(index, to: inner + (outer - inner) * usage), with: .color(Palette.blue))
                    }
                }
            }
            ring(inset: 48, width: 7, fraction: memory, color: Palette.orange)
            ring(inset: 66, width: 10, fraction: Heat.fraction(chip), color: heat)
                .shadow(color: heat.opacity(0.55), radius: 10)
            VStack(spacing: 0) {
                Text("CHIP").font(.system(size: 10, weight: .semibold)).tracking(2).foregroundStyle(Palette.secondary)
                Text(Format.degrees(chip)).font(.system(size: 46, weight: .light).width(.expanded)).monospacedDigit()
                    .foregroundStyle(Palette.ink).contentTransition(.numericText())
                Text(Heat.word(chip)).font(.callout.weight(.medium)).foregroundStyle(heat)
            }
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.5), value: memory)
        .animation(.easeOut(duration: 0.5), value: chip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chip \(chip.map { Format.temperature($0) } ?? "temperature unavailable"), memory \(Format.percent(memory))")
    }

    private func ring(inset: CGFloat, width: CGFloat, fraction: Double, color: Color) -> some View {
        ZStack {
            Arc(start: 0, end: 360).stroke(Palette.grid, lineWidth: width)
            Arc(start: 0, end: 360 * min(1, max(0, fraction))).stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        .padding(inset)
    }
}

/// A 270 degree gauge for one temperature.
struct TemperatureGauge: View {
    let title: String, celsius: Double?
    var size: CGFloat = 132

    var body: some View {
        let color = Heat.color(celsius)
        VStack(spacing: 6) {
            ZStack {
                ForEach(0..<28) { index in
                    Rectangle().fill(Palette.edge).frame(width: 1, height: 5)
                        .offset(y: -size / 2 + 3)
                        .rotationEffect(.degrees(-135 + Double(index) * 10))
                }
                Arc(start: -135, end: 135).stroke(Palette.grid, style: StrokeStyle(lineWidth: 8, lineCap: .round)).padding(13)
                if celsius != nil {
                    Arc(start: -135, end: -135 + 270 * Heat.fraction(celsius))
                        .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round)).padding(13)
                        .shadow(color: color.opacity(0.5), radius: 6)
                }
                VStack(spacing: 1) {
                    Text(Format.degrees(celsius)).font(.system(size: 28, weight: .light).width(.expanded)).monospacedDigit()
                        .foregroundStyle(Palette.ink)
                    Text(Heat.word(celsius)).font(.caption).foregroundStyle(color)
                }
            }
            .frame(width: size, height: size)
            Text(title).font(.callout.weight(.medium)).foregroundStyle(Palette.ink)
        }
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.5), value: celsius)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(celsius.map { Format.temperature($0) } ?? "no sensor")")
    }
}

/// The dial with its key. Each row names a ring and gives its exact value.
struct DialPanel: View {
    let now: Snapshot
    var body: some View {
        VStack(spacing: 14) {
            CoreDial(cores: now.cpu.cores, memory: now.memory.fraction, chip: now.thermal.chip, size: 244)
            VStack(spacing: 7) {
                row("CPU, one spoke per core", Format.percent(now.cpu.total), Palette.blue)
                row("Memory", Format.percent(now.memory.fraction), Palette.orange)
                row("Chip temperature", now.thermal.chip.map { Format.temperature($0) } ?? "No sensor", Heat.color(now.thermal.chip))
                row("Hottest spot", now.thermal.hottest.map { Format.temperature($0) } ?? "No sensor", nil)
            }
            .frame(width: 244)
        }
        .padding(18)
        .panel()
    }

    private func row(_ name: String, _ value: String, _ color: Color?) -> some View {
        HStack(spacing: 8) {
            Rectangle().fill(color ?? .clear).frame(width: 3, height: 12)
            Text(name).foregroundStyle(Palette.secondary)
            Spacer()
            Text(value).monospacedDigit().foregroundStyle(Palette.ink)
        }
        .font(.caption)
    }
}

/// Near-black backdrop with a soft light from the top and a faint grid. Drawn once, never animated,
/// so the monitor doesn't warm up the Mac it is measuring.
struct PageBackground: View {
    var body: some View {
        ZStack {
            Palette.page
            RadialGradient(colors: [Palette.glow, Palette.glow.opacity(0)], center: .top, startRadius: 0, endRadius: 620)
            Canvas { context, size in
                var lines = Path()
                for x in stride(from: 0.0, through: Double(size.width), by: 40) {
                    lines.move(to: CGPoint(x: x, y: 0)); lines.addLine(to: CGPoint(x: x, y: Double(size.height)))
                }
                for y in stride(from: 0.0, through: Double(size.height), by: 40) {
                    lines.move(to: CGPoint(x: 0, y: y)); lines.addLine(to: CGPoint(x: Double(size.width), y: y))
                }
                context.stroke(lines, with: .color(Palette.edge.opacity(0.16)), lineWidth: 0.5)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
