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
        Color(hex: secondaryTextOnElevatedHex)
    }

    public var secondaryTextOnElevatedHex: UInt32 {
        self == AppTheme.light ? 0x3F4856 : 0xC3CBD8
    }

    // MARK: Semantic surfaces

    /// Theme-resolved surface/border/brand colors for the main (non-player)
    /// screens. Hex values are stored explicitly so contrast invariants can be
    /// verified for dark/light/OLED without resolving platform colors.
    ///
    /// `borderHex` aliases the separator hex: it is a hairline, not body text,
    /// so it is intentionally subtler than the WCAG AA text pairs. Text and
    /// brand-accent pairs on the surfaces are the AA-checked invariants.
    public struct SemanticSurfaces: Sendable, Equatable {
        public let borderHex: UInt32
        /// Brand mint as a foreground on app surfaces. Darker teal in light
        /// theme so small brand text/icons keep AA contrast on light surfaces;
        /// identical mint in dark/OLED.
        public let brandAccentHex: UInt32
        /// Brand mint over media (capsule, progress track): always the light
        /// mint because the backdrop is a dark scrim in every theme.
        public let brandAccentOnMediaHex: UInt32
        public let selectedChipGradientStartHex: UInt32
        public let selectedChipGradientEndHex: UInt32
        public let selectedChipTextHex: UInt32
        public let playCapsuleGradientStartHex: UInt32
        public let playCapsuleGradientEndHex: UInt32
        public let onMediaTextHex: UInt32

        public var border: Color { Color(hex: borderHex) }
        public var brandAccent: Color { Color(hex: brandAccentHex) }
        public var brandAccentOnMedia: Color { Color(hex: brandAccentOnMediaHex) }
        public var selectedChipGradientStart: Color { Color(hex: selectedChipGradientStartHex) }
        public var selectedChipGradientEnd: Color { Color(hex: selectedChipGradientEndHex) }
        public var selectedChipText: Color { Color(hex: selectedChipTextHex) }
        public var playCapsuleGradientStart: Color { Color(hex: playCapsuleGradientStartHex) }
        public var playCapsuleGradientEnd: Color { Color(hex: playCapsuleGradientEndHex) }
        public var onMediaText: Color { Color(hex: onMediaTextHex) }
    }

    /// Semantic surfaces tuned per appearance. Gradient/brand-on-media hexes
    /// are theme-independent because those elements always sit on a light
    /// gradient or a dark media scrim respectively.
    public var semanticSurfaces: SemanticSurfaces {
        SemanticSurfaces(
            borderHex: separatorHex,
            brandAccentHex: self == AppTheme.light ? 0x0A5C4F : 0x5EEBD4,
            brandAccentOnMediaHex: 0x5EEBD4,
            selectedChipGradientStartHex: 0xFFFFFF,
            selectedChipGradientEndHex: 0xDBF8F2,
            selectedChipTextHex: 0x080D17,
            playCapsuleGradientStartHex: 0xFF0A3D,
            playCapsuleGradientEndHex: 0xDB002E,
            onMediaTextHex: 0xFFFFFF
        )
    }

    /// Hairline border color (the separator token) for chrome on `background`/`surface`.
    public var border: Color { semanticSurfaces.border }

    /// Brand accent for foreground use on app surfaces (see `SemanticSurfaces`).
    public var brandAccent: Color { semanticSurfaces.brandAccent }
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
        public static let xxs: CGFloat = 2
        public static let xs: CGFloat = 4
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 12
        public static let lg: CGFloat = 16
        public static let xl: CGFloat = 24
        public static let xxl: CGFloat = 32
        public static let xxxl: CGFloat = 48
    }

    public enum Radius {
        public static let xSmall: CGFloat = 4
        public static let small: CGFloat = 8
        public static let thumbnail: CGFloat = 10
        public static let medium: CGFloat = 12
        public static let card: CGFloat = 14
        public static let large: CGFloat = 16
        public static let xLarge: CGFloat = 28
        public static let pill: CGFloat = 999
    }

    /// Motion helpers that automatically collapse to no animation when Reduce
    /// Motion is enabled.
    public enum Motion {
        public static let standard: Animation = .easeInOut(duration: 0.25)
        public static let quick: Animation = .easeInOut(duration: 0.16)
        /// tvOS focus/segment transitions (matches the pre-token 0.15s chips).
        public static let focus: Animation = .easeInOut(duration: 0.15)
        public static let spring: Animation = .spring(response: 0.45, dampingFraction: 0.78)

        /// tvOS focus scale: the 1.12 growth is motion, so it collapses to
        /// identity when Reduce Motion is enabled.
        public static func focusScale(isFocused: Bool, reduceMotion: Bool) -> CGFloat {
            (!reduceMotion && isFocused) ? 1.12 : 1.0
        }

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
        public static var caption2Semibold: Font { .caption2.weight(.semibold) }
        public static var buttonLabel: Font { .subheadline.weight(.semibold) }
        /// Home wordmark: title3 (20pt at .large) rounded bold — the former
        /// fixed 20pt brand size, now Dynamic Type-aware.
        public static var brandWordmark: Font { .system(.title3, design: .rounded).weight(.bold) }
        /// "AD-FREE" badge: caption2 (11pt at .large) rounded heavy.
        public static var brandBadge: Font { .system(.caption2, design: .rounded).weight(.heavy) }
        /// Channel page title: title2 semibold.
        public static var channelTitle: Font { .title2.weight(.semibold) }
        /// Plain title2 (22pt at `.large`).
        public static var title2: Font { .title2 }
        /// Title2 semibold (22pt at `.large`): the generic role behind
        /// `channelTitle`, for title2 headings that are not channel names.
        public static var title2Semibold: Font { .title2.weight(.semibold) }
        /// Media duration badge: caption2 monospaced digits semibold.
        public static var durationBadge: Font { .caption2.monospacedDigit().weight(.semibold) }
        /// Unscaled caption-cue base size: 17pt at `.large` (36pt on tvOS).
        /// `CaptionCueView` feeds this through `@ScaledMetric(relativeTo: .body)`
        /// (unchanged at `.large`) and then the user's caption-size setting.
        public static let captionCueBaseSize: CGFloat = {
            #if os(tvOS)
            36
            #else
            17
            #endif
        }()
        /// Top-bar glyph base size (15pt at `.large`, relative to body) for the
        /// TOS player's `@ScaledMetric` icon buttons.
        public static let topBarGlyphBasePointSize: CGFloat = 15
        /// Caption-cue font at an explicit size. Callers pass the
        /// `@ScaledMetric`-scaled base through `CaptionStylePreference.fontSize(base:)`
        /// so the user's Small/Medium/Large caption setting still applies.
        public static func captionCue(size: CGFloat, weight: Font.Weight = .semibold) -> Font {
            .system(size: size, weight: weight)
        }
        /// SF Symbol glyph font at an explicit (typically `@ScaledMetric`) size.
        public static func glyph(size: CGFloat, weight: Font.Weight = .semibold) -> Font {
            .system(size: size, weight: weight)
        }

        // MARK: Pure scaling helpers (rendering still uses the fonts above /
        // @ScaledMetric; these exist so token tests can pin the invariants).

        public enum TextRole: CaseIterable, Sendable {
            case largeTitle
            case title
            case title2
            case title3
            case headline
            case body
            case callout
            case subheadline
            case footnote
            case caption
            case caption2
        }

        /// Point size at the `.large` content size category (Apple defaults).
        public static func basePointSize(for role: TextRole) -> CGFloat {
            switch role {
            case .largeTitle: return 34
            case .title: return 28
            case .title2: return 22
            case .title3: return 20
            case .headline: return 17
            case .body: return 17
            case .callout: return 16
            case .subheadline: return 15
            case .footnote: return 13
            case .caption: return 12
            case .caption2: return 11
            }
        }

        /// Approximate growth factor per content size category, relative to
        /// `.large` (1.0). Monotonically non-decreasing by construction.
        public static func scaleFactor(for category: ContentSizeCategory) -> CGFloat {
            if category == .extraSmall {
                return 0.82
            } else if category == .small {
                return 0.88
            } else if category == .medium {
                return 0.94
            } else if category == .extraLarge {
                return 1.09
            } else if category == .extraExtraLarge {
                return 1.18
            } else if category == .extraExtraExtraLarge {
                return 1.27
            } else if category == .accessibilityMedium {
                return 1.45
            } else if category == .accessibilityLarge {
                return 1.65
            } else if category == .accessibilityExtraLarge {
                return 1.85
            } else if category == .accessibilityExtraExtraLarge {
                return 2.05
            } else if category == .accessibilityExtraExtraExtraLarge {
                return 2.35
            }
            return 1.0  // .large and any unknown category
        }

        public static func scaledPointSize(_ base: CGFloat, for category: ContentSizeCategory) -> CGFloat {
            (base * scaleFactor(for: category)).rounded()
        }
    }

    // MARK: - Brand / surface / overlay tokens

    /// Theme-independent brand hexes for elements that always sit on a dark
    /// media scrim or a light gradient. Foreground brand color *on app
    /// surfaces* is theme-dependent — use `AppTheme.brandAccent` there.
    public enum Brand {
        public static let accentOnMediaHex: UInt32 = 0x5EEBD4
        public static let playCapsuleGradientStartHex: UInt32 = 0xFF0A3D
        public static let playCapsuleGradientEndHex: UInt32 = 0xDB002E
        public static let selectedChipGradientStartHex: UInt32 = 0xFFFFFF
        public static let selectedChipGradientEndHex: UInt32 = 0xDBF8F2
        public static let selectedChipTextHex: UInt32 = 0x080D17
        public static let progressGradientStartHex: UInt32 = 0xFF0038
        public static let progressGradientEndHex: UInt32 = 0x5EEBD4
        /// "Live" badge fill (white text on top). Formerly an inline
        /// `Color(red: 0.93, green: 0.08, blue: 0.16)` in the TOS watch page;
        /// snapped to the nearest 8-bit hex so the badge is theme-independent.
        public static let liveBadgeHex: UInt32 = 0xED1429
        /// Return YouTube Dislike "dislikes" data color (paired with the mint
        /// likes segment). Formerly an inline
        /// `Color(red: 1.0, green: 0.27, blue: 0.23)`; snapped to 8-bit hex.
        public static let dislikeAccentHex: UInt32 = 0xFF453B

        public static var accentOnMedia: Color { Color(hex: accentOnMediaHex) }
        public static var liveBadge: Color { Color(hex: liveBadgeHex) }
        public static var dislikeAccent: Color { Color(hex: dislikeAccentHex) }
        public static var playCapsuleGradientStart: Color { Color(hex: playCapsuleGradientStartHex) }
        public static var playCapsuleGradientEnd: Color { Color(hex: playCapsuleGradientEndHex) }
        public static var selectedChipGradientStart: Color { Color(hex: selectedChipGradientStartHex) }
        public static var selectedChipGradientEnd: Color { Color(hex: selectedChipGradientEndHex) }
        public static var selectedChipText: Color { Color(hex: selectedChipTextHex) }
        public static var progressGradientStart: Color { Color(hex: progressGradientStartHex) }
        public static var progressGradientEnd: Color { Color(hex: progressGradientEndHex) }
        public static var playCapsuleShadow: Color { Color.red.opacity(0.45) }
    }

    /// Adaptive chrome colors for app surfaces (not over media). `Color.primary`
    /// is white in dark and black in light, so an opacity that read as a faint
    /// white hairline in dark reads as a faint dark hairline in light — the
    /// same token works in every appearance without a per-cell theme read.
    public enum Surface {
        public static func border(opacity: CGFloat) -> Color {
            Color.primary.opacity(opacity)
        }

        public static func fill(opacity: CGFloat) -> Color {
            Color.primary.opacity(opacity)
        }
    }

    /// Colors/opacities for overlays *on media thumbnails*. These are
    /// intentionally always dark scrims with light text, in every theme: the
    /// backdrop is an arbitrary image, not an app surface. Opacities are the
    /// pre-token values, centralized so contrast tests can pin them.
    public enum Overlay {
        public static let onMediaTextHex: UInt32 = 0xFFFFFF
        public static let scrimHex: UInt32 = 0x000000
        /// Warning glyph color *on media* (system yellow): always light,
        /// because the backdrop is a dark scrim in every theme — unlike
        /// `AppTheme.warning`, which is tuned for app surfaces.
        public static let warningOnMediaHex: UInt32 = 0xFFFF00
        public static let gradientMidOpacity: Double = 0.45
        public static let gradientEndOpacity: Double = 0.88
        public static let secondaryTextOpacity: Double = 0.72
        public static let badgeOpacity: Double = 0.72
        public static let iconBadgeOpacity: Double = 0.55
        public static let durationBadgeOpacity: Double = 0.45
        public static let progressTrackOpacity: Double = 0.45
        public static let mediaShadowOpacity: Double = 0.35

        public static var onMediaText: Color { Color(hex: onMediaTextHex) }
        public static var warningOnMedia: Color { Color(hex: warningOnMediaHex) }
        public static var mediaShadow: Color { Color.black.opacity(mediaShadowOpacity) }
        public static var mediaGradientColors: [Color] {
            [Color.clear, mediaScrim(opacity: gradientMidOpacity), mediaScrim(opacity: gradientEndOpacity)]
        }

        public static func onMediaText(opacity: Double) -> Color {
            Color.white.opacity(opacity)
        }

        public static func mediaScrim(opacity: Double) -> Color {
            Color.black.opacity(opacity)
        }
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

    /// True when the pair meets an explicit minimum ratio (e.g. 3.0 for
    /// non-text graphical objects such as the play-capsule glyph).
    public static func meetsContrast(
        foregroundHex: UInt32,
        backgroundHex: UInt32,
        minimumRatio: Double
    ) -> Bool {
        contrastRatio(foregroundHex, backgroundHex) >= minimumRatio
    }

    /// Alpha-blends `foregroundHex` over `backgroundHex` in sRGB space.
    /// Alpha is clamped to 0...1. Used to compute the effective backdrop of
    /// text over a media scrim (worst case: a pure-white thumbnail).
    public static func blendedHex(foregroundHex: UInt32, backgroundHex: UInt32, alpha: Double) -> UInt32 {
        let clamped = min(1.0, max(0.0, alpha))
        func channel(_ shift: UInt32) -> UInt32 {
            let fg = Double((foregroundHex >> shift) & 0xFF)
            let bg = Double((backgroundHex >> shift) & 0xFF)
            return UInt32((fg * clamped + bg * (1.0 - clamped)).rounded())
        }
        return (channel(16) << 16) | (channel(8) << 8) | channel(0)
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
