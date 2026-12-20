import SwiftUI

enum Theme {
    static let background = Color(hex: 0x0A0E13)
    static let backgroundElevated = Color(hex: 0x101720)
    static let surface = Color(hex: 0x141C26)
    static let surfaceAlt = Color(hex: 0x1B2633)
    static let surfaceHigh = Color(hex: 0x243140)
    static let accent = Color(hex: 0xFFB020)
    static let accentDeep = Color(hex: 0xFF8A1F)
    static let teal = Color(hex: 0x4FD1C5)
    static let sky = Color(hex: 0x5BB8FF)
    static let violet = Color(hex: 0xA78BFA)
    static let danger = Color(hex: 0xFF5252)
    static let success = Color(hex: 0x5BE38A)
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.66)
    static let textTertiary = Color.white.opacity(0.42)
    static let hairline = Color.white.opacity(0.09)
    static let cornerRadius: CGFloat = 20

    static let accentGradient = LinearGradient(
        colors: [Color(hex: 0xFFC857), Color(hex: 0xFF8A1F)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let screenGradient = LinearGradient(
        colors: [Color(hex: 0x0B1118), Color(hex: 0x080B10)],
        startPoint: .top,
        endPoint: .bottom
    )

    static let cardGradient = LinearGradient(
        colors: [Color(hex: 0x17222F), Color(hex: 0x111922)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

extension View {
    func cardStyle(padding: CGFloat = 16, cornerRadius: CGFloat = Theme.cornerRadius) -> some View {
        self
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Theme.cardGradient)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Theme.hairline, lineWidth: 1)
            )
    }

    func glassCapsule() -> some View {
        self
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
    }
}

enum AppFormat {
    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    static func bytes(_ value: Int) -> String {
        bytes(Int64(value))
    }

    static func duration(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded())
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let clamped = max(0, seconds)
        let minutes = Int(clamped) / 60
        let secs = Int(clamped) % 60
        let tenths = Int((clamped - floor(clamped)) * 10)
        return String(format: "%02d:%02d.%d", minutes, secs, tenths)
    }

    static func dateTime(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    static func fullDate(_ date: Date) -> String {
        date.formatted(date: .long, time: .standard)
    }

    static func coordinate(_ value: Double, isLatitude: Bool) -> String {
        let hemisphere: String
        if isLatitude {
            hemisphere = value >= 0 ? "N" : "S"
        } else {
            hemisphere = value >= 0 ? "E" : "W"
        }
        return String(format: "%.6f° %@", abs(value), hemisphere)
    }

    static func fixed(_ value: Double, decimals: Int = 2) -> String {
        NumberText.fixed(value, decimals: decimals)
    }

    static func signed(_ value: Double, decimals: Int = 2) -> String {
        let text = NumberText.fixed(value, decimals: decimals)
        return value >= 0 ? "+\(text)" : text
    }

    static func zoom(_ value: Double) -> String {
        if abs(value - 0.5) < 0.03 { return "0.5×" }
        if abs(value.rounded() - value) < 0.04 { return String(format: "%.0f×", value) }
        return String(format: "%.1f×", value)
    }

    static func chipZoom(_ value: Double) -> String {
        if abs(value - value.rounded()) < 0.01 { return String(format: "%.0f", value) }
        return String(format: "%.1f", value)
    }
}
