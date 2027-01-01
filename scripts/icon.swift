// Draws the app icon: swift scripts/icon.swift <output.iconset>
import AppKit
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for (points, scale) in [16, 32, 128, 256, 512].flatMap({ p in [(p, 1), (p, 2)] }) {
    let size = points * scale, s = CGFloat(size) / 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let shape = NSBezierPath(roundedRect: NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s), xRadius: 185 * s, yRadius: 185 * s)
    NSColor(srgbRed: 0.04, green: 0.06, blue: 0.1, alpha: 1).setFill()
    shape.fill()
    let line = NSBezierPath()
    let points: [(CGFloat, CGFloat)] = [(200, 500), (350, 500), (430, 700), (560, 300), (650, 560), (700, 500), (824, 500)]
    line.move(to: NSPoint(x: points[0].0 * s, y: points[0].1 * s))
    for p in points.dropFirst() { line.line(to: NSPoint(x: p.0 * s, y: p.1 * s)) }
    line.lineWidth = 56 * s; line.lineCapStyle = .round; line.lineJoinStyle = .round
    NSColor(srgbRed: 0.25, green: 0.78, blue: 0.97, alpha: 1).setStroke()
    line.stroke()
    let name = "icon_\(size / scale)x\(size / scale)\(scale == 2 ? "@2x" : "").png"
    try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
}
