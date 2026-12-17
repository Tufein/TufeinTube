import Foundation
import SwiftUI
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Semantic surfaces / brand contrast (UX-01 / UX-08)

@Suite("DesignTokens fluid semantic surfaces")
struct DesignTokensFluidSurfaceTests {

    private static let allThemes: [AppTheme] = [.dark, .light, .oled]

    @Test("Brand accent meets WCAG AA on every theme surface", arguments: allThemes)
    func brandAccentMeetsContrast(theme: AppTheme) {
        let surfaces: [(String, UInt32)] = [
            ("background", theme.backgroundHex),
            ("surface", theme.surfaceHex),
            ("elevated", theme.elevatedSurfaceHex),
        ]
        for (surfaceName, surfaceHex) in surfaces {
            #expect(
                DesignTokens.meetsWCAGAA(
                    foregroundHex: theme.semanticSurfaces.brandAccentHex,
                    backgroundHex: surfaceHex),
                "brand accent on \(surfaceName) failed AA")
        }
    }

    @Test("Brand accent is the dark mint in dark/OLED and a darker teal in light", arguments: allThemes)
    func brandAccentPerTheme(theme: AppTheme) {
        if theme == .light {
            #expect(theme.semanticSurfaces.brandAccentHex == 0x0A5C4F)
        } else {
            #expect(theme.semanticSurfaces.brandAccentHex == 0x5EEBD4)
        }
        // On media the mint is theme-independent (dark scrim backdrop).
        #expect(theme.semanticSurfaces.brandAccentOnMediaHex == 0x5EEBD4)
        #expect(DesignTokens.Brand.accentOnMediaHex == theme.semanticSurfaces.brandAccentOnMediaHex)
    }

    @Test("Border token aliases the separator and differs from the surfaces it sits on", arguments: allThemes)
    func borderTokenInvariants(theme: AppTheme) {
        #expect(theme.semanticSurfaces.borderHex == theme.separatorHex)
        #expect(theme.semanticSurfaces.borderHex != theme.backgroundHex)
        #expect(theme.semanticSurfaces.borderHex != theme.surfaceHex)
    }

    @Test("Secondary text on the elevated surface meets WCAG AA", arguments: allThemes)
    func secondaryTextOnElevatedMeetsContrast(theme: AppTheme) {
        #expect(
            DesignTokens.meetsWCAGAA(
                foregroundHex: theme.secondaryTextOnElevatedHex,
                backgroundHex: theme.elevatedSurfaceHex))
    }

    @Test("Selected-chip text meets WCAG AA on both gradient stops", arguments: allThemes)
    func selectedChipTextMeetsContrast(theme: AppTheme) {
        let surfaces = theme.semanticSurfaces
        #expect(
            DesignTokens.meetsWCAGAA(
                foregroundHex: surfaces.selectedChipTextHex,
                backgroundHex: surfaces.selectedChipGradientStartHex))
        #expect(
            DesignTokens.meetsWCAGAA(
                foregroundHex: surfaces.selectedChipTextHex,
                backgroundHex: surfaces.selectedChipGradientEndHex))
    }

    @Test("Play-capsule glyph (white on red gradient) meets 3:1 non-text contrast")
    func playCapsuleGlyphMeetsNonTextContrast() {
        // Glyph is a graphical object, so WCAG non-text 3:1 applies, not 4.5:1 text.
        #expect(
            DesignTokens.meetsContrast(
                foregroundHex: DesignTokens.Overlay.onMediaTextHex,
                backgroundHex: DesignTokens.Brand.playCapsuleGradientStartHex,
                minimumRatio: 3.0))
        #expect(
            DesignTokens.meetsContrast(
                foregroundHex: DesignTokens.Overlay.onMediaTextHex,
                backgroundHex: DesignTokens.Brand.playCapsuleGradientEndHex,
                minimumRatio: 3.0))
    }
}

// MARK: - Media overlay contrast (worst-case white thumbnail)

@Suite("DesignTokens media overlay contrast")
struct DesignTokensMediaOverlayTests {

    /// Effective backdrop of bottom-overlay text: the gradient-end scrim over
    /// the brightest possible thumbnail (pure white).
    private var worstCaseGradientEndHex: UInt32 {
        DesignTokens.blendedHex(
            foregroundHex: DesignTokens.Overlay.scrimHex,
            backgroundHex: 0xFFFFFF,
            alpha: DesignTokens.Overlay.gradientEndOpacity)
    }

    @Test("On-media text meets WCAG AA over the worst-case gradient end")
    func onMediaTextMeetsContrastOverWorstCase() {
        #expect(
            DesignTokens.meetsWCAGAA(
                foregroundHex: DesignTokens.Overlay.onMediaTextHex,
                backgroundHex: worstCaseGradientEndHex))
    }

    @Test("Secondary on-media text (0.72 white over the scrim) meets WCAG AA")
    func secondaryOnMediaTextMeetsContrast() {
        let effectiveForeground = DesignTokens.blendedHex(
            foregroundHex: DesignTokens.Overlay.onMediaTextHex,
            backgroundHex: worstCaseGradientEndHex,
            alpha: DesignTokens.Overlay.secondaryTextOpacity)
        #expect(
            DesignTokens.meetsWCAGAA(
                foregroundHex: effectiveForeground,
                backgroundHex: worstCaseGradientEndHex))
    }

    @Test("Badge scrims keep white text legible over a white thumbnail")
    func badgeScrimsMeetContrast() {
        for opacity in [DesignTokens.Overlay.badgeOpacity, DesignTokens.Overlay.iconBadgeOpacity] {
            let effectiveBackground = DesignTokens.blendedHex(
                foregroundHex: DesignTokens.Overlay.scrimHex,
                backgroundHex: 0xFFFFFF,
                alpha: opacity)
            #expect(
                DesignTokens.meetsWCAGAA(
                    foregroundHex: DesignTokens.Overlay.onMediaTextHex,
                    backgroundHex: effectiveBackground),
                "badge opacity \(opacity) failed AA over white thumbnail")
        }
    }

    @Test("Blend helper clamps alpha and hits its endpoints")
    func blendedHexEndpointsAndClamping() {
        #expect(DesignTokens.blendedHex(foregroundHex: 0x112233, backgroundHex: 0xAABBCC, alpha: 0) == 0xAABBCC)
        #expect(DesignTokens.blendedHex(foregroundHex: 0x112233, backgroundHex: 0xAABBCC, alpha: 1) == 0x112233)
        #expect(DesignTokens.blendedHex(foregroundHex: 0x112233, backgroundHex: 0xAABBCC, alpha: 2.5) == 0x112233)
        #expect(DesignTokens.blendedHex(foregroundHex: 0x112233, backgroundHex: 0xAABBCC, alpha: -1) == 0xAABBCC)
        #expect(DesignTokens.blendedHex(foregroundHex: 0x000000, backgroundHex: 0xFFFFFF, alpha: 0.5) == 0x808080)
    }

    @Test("Explicit minimum-ratio helper honors its threshold")
    func meetsContrastThreshold() {
        #expect(DesignTokens.meetsContrast(foregroundHex: 0xFFFFFF, backgroundHex: 0x000000, minimumRatio: 21.0))
        #expect(!DesignTokens.meetsContrast(foregroundHex: 0xFFFFFF, backgroundHex: 0xFFFFFF, minimumRatio: 3.0))
    }
}

// MARK: - Typography scaling helpers

@Suite("DesignTokens typography scaling")
struct DesignTokensTypographyTests {

    @Test("Base point sizes descend the text-style hierarchy")
    func basePointSizesDescend() {
        typealias Role = DesignTokens.Typography.TextRole
        let ordered: [Role] = [
            .largeTitle, .title, .title2, .title3, .headline, .callout, .subheadline, .footnote, .caption, .caption2,
        ]
        for (higher, lower) in zip(ordered, ordered.dropFirst()) {
            #expect(
                DesignTokens.Typography.basePointSize(for: higher)
                    > DesignTokens.Typography.basePointSize(for: lower),
                "\(higher) should be larger than \(lower)")
        }
        #expect(
            DesignTokens.Typography.basePointSize(for: .headline)
                == DesignTokens.Typography.basePointSize(for: .body))
    }

    @Test("Scaled sizes are monotonic across content size categories and identity at .large")
    func scaledSizesAreMonotonic() {
        let categories: [ContentSizeCategory] = [
            .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge,
            .extraExtraExtraLarge, .accessibilityMedium, .accessibilityLarge,
            .accessibilityExtraLarge, .accessibilityExtraExtraLarge,
            .accessibilityExtraExtraExtraLarge,
        ]
        let scaled = categories.map { DesignTokens.Typography.scaledPointSize(17, for: $0) }
        for (smaller, larger) in zip(scaled, scaled.dropFirst()) {
            #expect(larger >= smaller)
        }
        #expect(DesignTokens.Typography.scaledPointSize(17, for: .large) == 17)
        #expect(DesignTokens.Typography.scaledPointSize(17, for: .extraSmall) < 17)
        #expect(DesignTokens.Typography.scaledPointSize(17, for: .accessibilityExtraLarge) > 17)
    }
}

// MARK: - Motion / spacing / radius invariants

@Suite("DesignTokens motion and scale invariants")
struct DesignTokensMotionScaleTests {

    @Test("Focus scale collapses under Reduce Motion")
    func focusScaleReduceMotion() {
        #expect(DesignTokens.Motion.focusScale(isFocused: true, reduceMotion: false) == 1.12)
        #expect(DesignTokens.Motion.focusScale(isFocused: true, reduceMotion: true) == 1.0)
        #expect(DesignTokens.Motion.focusScale(isFocused: false, reduceMotion: false) == 1.0)
        #expect(DesignTokens.Motion.animation(reduceMotion: true, DesignTokens.Motion.focus) == nil)
        #expect(DesignTokens.Motion.animation(reduceMotion: false, DesignTokens.Motion.focus) != nil)
    }

    @Test("Spacing and radius scales are strictly ordered")
    func scaleOrdering() {
        let spacing = [
            DesignTokens.Spacing.xxs, DesignTokens.Spacing.xs, DesignTokens.Spacing.sm,
            DesignTokens.Spacing.md, DesignTokens.Spacing.lg, DesignTokens.Spacing.xl,
            DesignTokens.Spacing.xxl, DesignTokens.Spacing.xxxl,
        ]
        for (smaller, larger) in zip(spacing, spacing.dropFirst()) {
            #expect(larger > smaller)
        }
        #expect(DesignTokens.Radius.xSmall < DesignTokens.Radius.small)
        #expect(DesignTokens.Radius.small < DesignTokens.Radius.thumbnail)
        #expect(DesignTokens.Radius.thumbnail < DesignTokens.Radius.card)
        #expect(DesignTokens.Radius.card < DesignTokens.Radius.large)
        #expect(DesignTokens.Radius.large < DesignTokens.Radius.xLarge)
        #expect(DesignTokens.Radius.xLarge < DesignTokens.Radius.pill)
    }

    @Test("Layout tap-target invariants hold")
    func layoutInvariants() {
        #expect(DesignTokens.Layout.minTapTarget == 44)
        #expect(DesignTokens.Layout.compactIconSize < DesignTokens.Layout.minTapTarget)
    }
}

// MARK: - Identifier compatibility for migrated screens

@Suite("Migrated-screen accessibility identifiers")
struct MigratedScreenIdentifierTests {

    @Test("Home, Channel, and Playlist registry identifiers are unchanged")
    func registryIdentifiersPreserved() {
        #expect(AccessibilityID.Home.feedErrorState == "home.feedErrorState")
        #expect(AccessibilityID.Home.feedErrorRetryButton == "home.feedErrorRetryButton")
        #expect(AccessibilityID.Home.feedEmptyState == "home.feedEmptyState")
        #expect(AccessibilityID.Home.feedRefreshButton == "home.feedRefreshButton")
        #expect(AccessibilityID.Home.refreshErrorBanner == "home.refreshErrorBanner")
        #expect(AccessibilityID.Home.refreshRetryButton == "home.refreshRetryButton")

        #expect(AccessibilityID.Channel.header == "channel.header")
        #expect(AccessibilityID.Channel.banner == "channel.banner")
        #expect(AccessibilityID.Channel.title == "channel.title")
        #expect(AccessibilityID.Channel.stats == "channel.stats")
        #expect(AccessibilityID.Channel.subscribeButton == "channel.subscribeButton")
        #expect(AccessibilityID.Channel.followButton == "channel.followButton")
        #expect(AccessibilityID.Channel.notificationMenu == "channel.notificationMenu")
        #expect(AccessibilityID.Channel.searchBar == "channel.searchBar")
        #expect(AccessibilityID.Channel.searchField == "channel.searchField")
        #expect(AccessibilityID.Channel.searchClearButton == "channel.searchClearButton")
        #expect(AccessibilityID.Channel.playlistsGrid == "channel.playlistsGrid")
        #expect(AccessibilityID.Channel.playlist("p1") == "channel.playlist.p1")

        #expect(AccessibilityID.Playlist.header == "playlist.header")
        #expect(AccessibilityID.Playlist.headerCover == "playlist.header.cover")
        #expect(AccessibilityID.Playlist.headerTitle == "playlist.header.title")
        #expect(AccessibilityID.Playlist.headerCount == "playlist.header.count")
        #expect(AccessibilityID.Playlist.headerDescription == "playlist.header.description")
        #expect(AccessibilityID.Playlist.reorderButton == "playlistView.reorderButton")
        #expect(AccessibilityID.Playlist.reorderList == "playlistView.reorderList")
        #expect(AccessibilityID.Playlist.errorState == "playlistView.errorState")
        #expect(AccessibilityID.Playlist.emptyState == "playlistView.emptyState")
        #expect(AccessibilityID.Playlist.videoCard("v1") == "video.card.v1")
        #expect(AccessibilityID.Playlist.reorderMoveUp("v1") == "playlist.reorderMoveUp.v1")
        #expect(AccessibilityID.Playlist.reorderMoveDown("v1") == "playlist.reorderMoveDown.v1")
    }
}
