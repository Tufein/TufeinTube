import SmartTubeIOSCore
import SwiftUI

// MARK: - AppTheme
//
// Color palette for the three concrete appearances (dark, light, OLED).
// Hex values are stored explicitly so unit tests can verify contrast/OLED
// invariants without resolving platform colors.

public struct AppTheme: Sendable, Equatable {
    public let backgroundHex: UInt32
    public let surfaceHex: UInt32
    public let elevatedSurfaceHex: UInt32
    public let separatorHex: UInt32
    public let primaryTextHex: UInt32
    public let secondaryTextHex: UInt32
    public let isOLED: Bool

    public var background: Color { Color(hex: backgroundHex) }
    public var surface: Color { Color(hex: surfaceHex) }
    public var elevatedSurface: Color { Color(hex: elevatedSurfaceHex) }
    public var separator: Color { Color(hex: separatorHex) }
    public var primaryText: Color { Color(hex: primaryTextHex) }
    public var secondaryText: Color { Color(hex: secondaryTextHex) }

    public static let dark = AppTheme(
        backgroundHex: 0x06080D,
        surfaceHex: 0x121620,
        elevatedSurfaceHex: 0x1B2030,
        separatorHex: 0x2A3142,
        primaryTextHex: 0xF5F7FA,
        secondaryTextHex: 0xA7B0C0,
        isOLED: false
    )

    public static let light = AppTheme(
        backgroundHex: 0xF5F6F8,
        surfaceHex: 0xFFFFFF,
        elevatedSurfaceHex: 0xFFFFFF,
        separatorHex: 0xD5D9E0,
        primaryTextHex: 0x11151C,
        secondaryTextHex: 0x515B6B,
        isOLED: false
    )

    /// True black background for OLED panels.
    public static let oled = AppTheme(
        backgroundHex: 0x000000,
        surfaceHex: 0x0A0A0A,
        elevatedSurfaceHex: 0x141414,
        separatorHex: 0x262626,
        primaryTextHex: 0xFFFFFF,
        secondaryTextHex: 0xA8A8A8,
        isOLED: true
    )

    public static func resolve(themeName: AppSettings.ThemeName, systemScheme: ColorScheme) -> AppTheme {
        switch themeName {
        case .oled: return .oled
        case .dark: return .dark
        case .light: return .light
        case .system: return systemScheme == .dark ? .dark : .light
        }
    }
}

extension Color {
    init(hex: UInt32) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(red: red, green: green, blue: blue)
    }
}

// MARK: - DesignTokens

public enum DesignTokens {
    /// 4-point spacing scale shared by new and refactored surfaces.
    public enum Spacing {
        public static let xs: CGFloat = 4
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 12
        public static let lg: CGFloat = 16
        public static let xl: CGFloat = 24
        public static let xxl: CGFloat = 32
        public static let xxxl: CGFloat = 48
    }

    public enum Radius {
        public static let small: CGFloat = 8
        public static let medium: CGFloat = 12
        public static let large: CGFloat = 16
        public static let xLarge: CGFloat = 28
        public static let pill: CGFloat = 999
    }

    /// Motion helpers that automatically collapse to no animation when Reduce
    /// Motion is enabled.
    public enum Motion {
        public static let standard: Animation = .easeInOut(duration: 0.25)
        public static let quick: Animation = .easeInOut(duration: 0.16)
        public static let spring: Animation = .spring(response: 0.45, dampingFraction: 0.78)

        public static func shouldAnimate(reduceMotion: Bool) -> Bool {
            !reduceMotion
        }

        public static func animation(
            reduceMotion: Bool,
            _ animation: Animation = standard
        ) -> Animation? {
            reduceMotion ? nil : animation
        }

        @discardableResult
        public static func perform<V>(
            reduceMotion: Bool,
            animation: Animation = standard,
            _ body: () -> V
        ) -> V {
            if reduceMotion {
                return body()
            }
            return withAnimation(animation) { body() }
        }
    }
}
