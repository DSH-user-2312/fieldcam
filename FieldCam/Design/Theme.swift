import SwiftUI
import UIKit

/// Adaptive design tokens. Dark is the original FieldCam palette; Light keeps the same warm
/// amber identity on a cool, bright paper background. Every token resolves from the active
/// SwiftUI color scheme, so a single `.preferredColorScheme` choice re-themes all shared UI.
enum Theme {
    static let background = adaptive(light: 0xF3F5F8, dark: 0x0A0E13)
    static let backgroundElevated = adaptive(light: 0xFFFFFF, dark: 0x101720)
    static let surface = adaptive(light: 0xFFFFFF, dark: 0x141C26)
    static let surfaceAlt = adaptive(light: 0xE9EEF5, dark: 0x1B2633)
    static let surfaceHigh = adaptive(light: 0xDDE5EF, dark: 0x243140)
    static let accent = adaptive(light: 0xA55200, dark: 0xFFB020)
    static let accentDeep = adaptive(light: 0x8F4700, dark: 0xFF8A1F)
    static let teal = adaptive(light: 0x0F766E, dark: 0x4FD1C5)
    static let sky = adaptive(light: 0x0969A8, dark: 0x5BB8FF)
    static let violet = adaptive(light: 0x6D4BC9, dark: 0xA78BFA)
    static let danger = adaptive(light: 0xC62828, dark: 0xFF5252)
    static let success = adaptive(light: 0x157A3B, dark: 0x5BE38A)
    static let textPrimary = adaptive(light: 0x101820, dark: 0xFFFFFF)
    static let textSecondary = adaptive(light: 0x4B5A6B, dark: 0xFFFFFF, darkAlpha: 0.66)
    static let textTertiary = adaptive(light: 0x5F6C7C, dark: 0xFFFFFF, darkAlpha: 0.42)
    static let hairline = adaptive(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.10, darkAlpha: 0.09)
    /// Foreground for labels on a solid `Theme.accent` fill.
    static let onAccent = adaptive(light: 0xFFFFFF, dark: 0x1A1200)
    static let cornerRadius: CGFloat = 20

    static let accentGradient = LinearGradient(
        colors: [Color(hex: 0xFFC857), Color(hex: 0xFF8A1F)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let screenGradient = LinearGradient(
        colors: [adaptive(light: 0xF4F6F9, dark: 0x0B1118), adaptive(light: 0xE8EEF5, dark: 0x080B10)],
        startPoint: .top,
        endPoint: .bottom
    )

    static let cardGradient = LinearGradient(
        colors: [adaptive(light: 0xFFFFFF, dark: 0x17222F), adaptive(light: 0xF8FAFD, dark: 0x111922)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    private static func adaptive(
        light: UInt32,
        dark: UInt32,
        lightAlpha: CGFloat = 1,
        darkAlpha: CGFloat = 1
    ) -> Color {
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let hex = isDark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: isDark ? darkAlpha : lightAlpha
            )
        })
    }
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
            .overlay(Capsule().stroke(Theme.hairline, lineWidth: 0.8))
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
