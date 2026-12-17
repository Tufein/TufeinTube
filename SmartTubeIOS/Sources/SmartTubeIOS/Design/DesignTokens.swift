import Foundation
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

    // MARK: Semantic colors

    /// Foreground colors for status/feedback roles. Hex values are stored explicitly
    /// so WCAG contrast can be verified for every theme without resolving platform colors.
    public struct SemanticColors: Sendable, Equatable {
        public let errorHex: UInt32
        public let warningHex: UInt32
        public let successHex: UInt32
        public let infoHex: UInt32

        public var error: Color { Color(hex: errorHex) }
        public var warning: Color { Color(hex: warningHex) }
        public var success: Color { Color(hex: successHex) }
        public var info: Color { Color(hex: infoHex) }
    }

    /// Semantic status colors tuned for contrast against the theme's surfaces.
    public var semanticColors: SemanticColors {
        if self == AppTheme.light {
            return SemanticColors(
                errorHex: 0xB3261E,
                warningHex: 0x8A4B00,
                successHex: 0x166534,
                infoHex: 0x1D4ED8
            )
        }
        return SemanticColors(
            errorHex: 0xFF6B6B,
            warningHex: 0xFFD166,
            successHex: 0x4ADE80,
            infoHex: 0x7DD3FC
        )
    }

    public var error: Color { semanticColors.error }
    public var warning: Color { semanticColors.warning }
    public var success: Color { semanticColors.success }
    public var info: Color { semanticColors.info }

    /// Secondary text color that stays legible on the elevated surface.
    public var secondaryTextOnElevated: Color {
        self == AppTheme.light ? Color(hex: 0x3F4856) : Color(hex: 0xC3CBD8)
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

    /// Minimum interactive hit target (Apple HIG) shared by icon-only controls
    /// and compact state views.
    public enum Layout {
        public static let minTapTarget: CGFloat = 44
        public static let compactIconSize: CGFloat = 34
        public static let contentMaxWidth: CGFloat = 720
    }

    /// Semantic typography roles. All roles use Dynamic Type-aware system text
    /// styles instead of fixed point sizes.
    public enum Typography {
        public static var screenTitle: Font { .system(.title2, design: .rounded).weight(.bold) }
        public static var title: Font { .title3.weight(.semibold) }
        public static var headline: Font { .headline }
        public static var body: Font { .body }
        public static var subheadline: Font { .subheadline }
        public static var subheadlineSemibold: Font { .subheadline.weight(.semibold) }
        public static var callout: Font { .callout }
        public static var footnote: Font { .footnote }
        public static var caption: Font { .caption }
        public static var captionSemibold: Font { .caption.weight(.semibold) }
        public static var caption2: Font { .caption2 }
        public static var buttonLabel: Font { .subheadline.weight(.semibold) }
    }

    // MARK: Contrast helpers (WCAG 2.1)

    /// Relative luminance of an sRGB hex color (0xRRGGBB).
    public static func relativeLuminance(hex: UInt32) -> Double {
        func linear(_ channel: UInt32) -> Double {
            let value = Double(channel) / 255.0
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let red = linear((hex >> 16) & 0xFF)
        let green = linear((hex >> 8) & 0xFF)
        let blue = linear(hex & 0xFF)
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    /// WCAG contrast ratio between two hex colors (1.0...21.0).
    public static func contrastRatio(_ firstHex: UInt32, _ secondHex: UInt32) -> Double {
        let first = relativeLuminance(hex: firstHex)
        let second = relativeLuminance(hex: secondHex)
        let lighter = max(first, second)
        let darker = min(first, second)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// True when the foreground/background pair meets WCAG AA for normal text (4.5:1).
    public static func meetsWCAGAA(foregroundHex: UInt32, backgroundHex: UInt32) -> Bool {
        contrastRatio(foregroundHex, backgroundHex) >= 4.5
    }
}

// MARK: - App theme environment

private struct AppThemeEnvironmentKey: EnvironmentKey {
    static let defaultValue = AppTheme.dark
}

extension EnvironmentValues {
    /// Resolved app theme for the current appearance. Set by `RootView`.
    public var appTheme: AppTheme {
        get { self[AppThemeEnvironmentKey.self] }
        set { self[AppThemeEnvironmentKey.self] = newValue }
    }
}
