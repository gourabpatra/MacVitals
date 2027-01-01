import AppKit
import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

/// The app is always dark. Series colours are checked for colour blindness and contrast on `card`,
/// and are always used in this order.
enum Palette {
    static let blue = Color(hex: 0x1FA8D8)
    static let orange = Color(hex: 0xF0702A)
    static let aqua = Color(hex: 0x12AE8C)
    static let yellow = Color(hex: 0xC99410)

    static let page = Color(hex: 0x05080E)
    static let glow = Color(hex: 0x0E2236)
    static let card = Color(hex: 0x0A0F18)
    static let cardTop = Color(hex: 0x101927)
    static let edge = Color(hex: 0x2F435C)
    static let grid = Color(hex: 0x1B2635)
    static let ink = Color(hex: 0xE8F1FA)
    static let secondary = Color(hex: 0x8FA3B8)

    static let good = Color(hex: 0x2BD48A)
    static let warning = Color(hex: 0xF5B93A)
    static let critical = Color(hex: 0xFF5A4F)
}

enum Format {
    static func percent(_ fraction: Double) -> String { "\(Int((fraction * 100).rounded()))%" }
    static func memory(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .memory)
    }
    static func file(_ bytes: UInt64) -> String {
        // The system formatter rounds to whole kilobytes, which gave 1.5 KB and 2 KB the same chart label.
        if (1000..<10_000).contains(bytes) {
            return (Double(bytes) / 1000).formatted(.number.precision(.fractionLength(0...1))) + " KB"
        }
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowsNonnumericFormatting = false
        return f.string(fromByteCount: Int64(clamping: bytes))
    }
    static func file(_ bytes: Double) -> String { file(UInt64(max(0, bytes))) }
    static func rate(_ bytes: Double) -> String { file(bytes) + "/s" }
    static func duration(minutes: Int) -> String {
        let days = minutes / 1440, hours = minutes % 1440 / 60, rest = minutes % 60
        if days > 0 { return "\(days)d \(hours)h" }
        return hours > 0 ? "\(hours)h \(rest)m" : "\(rest)m"
    }
}
