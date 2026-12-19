import Foundation
import SwiftUI
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - W6 player polish tokens (UX-01 / UX-06)
//
// Pins the additive typography/color tokens added for the player surfaces
// (title2 roles, caption-cue/glyph helpers, live/dislike/warning colors)
// and byte-identical accessibility identifiers for the migrated surfaces.

@Suite("DesignTokens player polish typography")
struct DesignTokensPlayerPolishTypographyTests {

    @Test("title2 roles match their Dynamic Type styles")
    func title2Roles() {
        #expect(DesignTokens.Typography.title2 == Font.title2)
        #expect(DesignTokens.Typography.title2Semibold == Font.title2.weight(.semibold))
        // The pre-existing channel-title role is the same font, kept untouched.
        #expect(DesignTokens.Typography.channelTitle == DesignTokens.Typography.title2Semibold)
        #expect(DesignTokens.Typography.basePointSize(for: .title2) == 22)
        #expect(DesignTokens.Typography.scaledPointSize(22, for: .large) == 22)
        #expect(DesignTokens.Typography.scaledPointSize(22, for: .accessibilityExtraLarge) > 22)
    }

    @Test("Caption-cue helper wraps the exact system font at Large")
    func captionCueHelper() {
        #expect(
            DesignTokens.Typography.captionCue(size: 17, weight: .semibold)
                == Font.system(size: 17, weight: .semibold))
        #expect(
            DesignTokens.Typography.captionCue(size: 21.25, weight: .bold)
                == Font.system(size: 21.25, weight: .bold))
        // Default weight is semibold, matching the pre-token caption cue.
        #expect(
            DesignTokens.Typography.captionCue(size: 17) == Font.system(size: 17, weight: .semibold))
    }

    @Test("Caption-cue base size is 17pt off-tvOS and 36pt on tvOS, unscaled at Large")
    func captionCueBaseSize() {
        #if os(tvOS)
        #expect(DesignTokens.Typography.captionCueBaseSize == 36)
        #else
        #expect(DesignTokens.Typography.captionCueBaseSize == 17)
        #endif
        let base = DesignTokens.Typography.captionCueBaseSize
        // @ScaledMetric(relativeTo: .body) is the identity at .large, so the
        // pre-token fixed sizes (17/36) are preserved exactly there.
        #expect(DesignTokens.Typography.scaledPointSize(base, for: .large) == base)
        #expect(DesignTokens.Typography.scaledPointSize(base, for: .accessibilityLarge) > base)
        #expect(DesignTokens.Typography.scaledPointSize(base, for: .extraSmall) < base)
    }

    @Test("Caption size setting still scales the scaled-metric base")
    func captionSizeSettingScalesBase() {
        let base = Double(DesignTokens.Typography.captionCueBaseSize)
        let small = AppSettings.CaptionStylePreference(size: .small)
        let medium = AppSettings.CaptionStylePreference(size: .medium)
        let large = AppSettings.CaptionStylePreference(size: .large)
        #expect(medium.fontSize(base: base) == base)
        #expect(small.fontSize(base: base) < medium.fontSize(base: base))
        #expect(large.fontSize(base: base) > medium.fontSize(base: base))
        #expect(large.fontSize(base: base) == base * 1.25)
    }

    @Test("Glyph helper and top-bar base match the pre-token 15pt semibold glyphs")
    func glyphHelper() {
        #expect(DesignTokens.Typography.topBarGlyphBasePointSize == 15)
        #expect(
            DesignTokens.Typography.glyph(size: 15, weight: .semibold)
                == Font.system(size: 15, weight: .semibold))
        #expect(DesignTokens.Typography.scaledPointSize(15, for: .large) == 15)
        #expect(DesignTokens.Typography.scaledPointSize(15, for: .accessibilityMedium) > 15)
    }
}

@Suite("DesignTokens player polish color contrast")
struct DesignTokensPlayerPolishColorTests {

    private static let allThemes: [AppTheme] = [.dark, .light, .oled]

    @Test("Live badge hex is the snapped pre-token red; white text clears 4:1")
    func liveBadgeContrast() {
        #expect(DesignTokens.Brand.liveBadgeHex == 0xED1429)
        // 4.44:1 measured — above the 4:1 floor for this heavy badge label,
        // though just under strict AA normal-text 4.5:1.
        #expect(
            DesignTokens.contrastRatio(
                DesignTokens.Overlay.onMediaTextHex,
                DesignTokens.Brand.liveBadgeHex) >= 4.0)
    }

    @Test("RYD dislike accent clears 3:1 non-text contrast on every theme surface", arguments: allThemes)
    func dislikeAccentContrast(theme: AppTheme) {
        #expect(DesignTokens.Brand.dislikeAccentHex == 0xFF453B)
        for surfaceHex in [theme.backgroundHex, theme.surfaceHex, theme.elevatedSurfaceHex] {
            #expect(
                DesignTokens.meetsContrast(
                    foregroundHex: DesignTokens.Brand.dislikeAccentHex,
                    backgroundHex: surfaceHex,
                    minimumRatio: 3.0))
        }
    }

    @Test("On-media warning yellow clears AA over the worst-case fatal scrim")
    func warningOnMediaContrast() {
        #expect(DesignTokens.Overlay.warningOnMediaHex == 0xFFFF00)
        // Fatal banner scrim (0.78 black) over the brightest possible video frame.
        let worstCase = DesignTokens.blendedHex(
            foregroundHex: DesignTokens.Overlay.scrimHex,
            backgroundHex: 0xFFFFFF,
            alpha: 0.78)
        #expect(
            DesignTokens.meetsWCAGAA(
                foregroundHex: DesignTokens.Overlay.warningOnMediaHex,
                backgroundHex: worstCase))
    }

    @Test("Theme warning (upcoming badge) clears AA on its own tint in every theme", arguments: allThemes)
    func warningOnTintContrast(theme: AppTheme) {
        let warningHex = theme.semanticColors.warningHex
        let tintHex = DesignTokens.blendedHex(
            foregroundHex: warningHex, backgroundHex: theme.backgroundHex, alpha: 0.14)
        #expect(
            DesignTokens.meetsWCAGAA(foregroundHex: warningHex, backgroundHex: tintHex))
        // Error text migrated to the same theme token.
        #expect(
            DesignTokens.meetsWCAGAA(
                foregroundHex: theme.semanticColors.errorHex,
                backgroundHex: theme.backgroundHex))
    }

    @Test("Watch-page mint stays the on-media mint in dark/OLED and darkens in light")
    func mintThemeResolution() {
        // TOSWatchPageView's mint now resolves via AppTheme.brandAccent:
        // byte-identical to the former Brand.accentOnMedia in dark/OLED.
        #expect(AppTheme.dark.semanticSurfaces.brandAccentHex == DesignTokens.Brand.accentOnMediaHex)
        #expect(AppTheme.oled.semanticSurfaces.brandAccentHex == DesignTokens.Brand.accentOnMediaHex)
        #expect(AppTheme.light.semanticSurfaces.brandAccentHex != DesignTokens.Brand.accentOnMediaHex)
        #expect(AppTheme.light.semanticSurfaces.brandAccentHex == 0x0A5C4F)
    }

    @Test("Stats overlay scrim tiers keep value text AA over a white frame")
    func statsOverlayContrast() {
        #expect(DesignTokens.Overlay.badgeOpacity == 0.72)
        #expect(DesignTokens.Overlay.iconBadgeOpacity == 0.55)
        let panelHex = DesignTokens.blendedHex(
            foregroundHex: DesignTokens.Overlay.scrimHex,
            backgroundHex: 0xFFFFFF,
            alpha: DesignTokens.Overlay.badgeOpacity)
        #expect(
            DesignTokens.meetsWCAGAA(
                foregroundHex: DesignTokens.Overlay.onMediaTextHex,
                backgroundHex: panelHex))
        // Secondary (label) tier: 0.55 white over the panel — 4.09:1 at the
        // worst-case white frame, pinned above a 4:1 floor.
        let labelHex = DesignTokens.blendedHex(
            foregroundHex: DesignTokens.Overlay.onMediaTextHex,
            backgroundHex: panelHex,
            alpha: DesignTokens.Overlay.iconBadgeOpacity)
        #expect(
            DesignTokens.contrastRatio(labelHex, panelHex) >= 4.0,
            "stats label tier fell below 4:1 over a white frame")
    }
}

@Suite("DesignTokens player polish motion")
struct DesignTokensPlayerPolishMotionTests {

    @Test("Overlay animation collapses to nil under Reduce Motion")
    func overlayAnimationReduceMotion() {
        let overlayAnimation = Animation.easeOut(duration: 0.2)
        #expect(DesignTokens.Motion.animation(reduceMotion: true, overlayAnimation) == nil)
        #expect(DesignTokens.Motion.animation(reduceMotion: false, overlayAnimation) != nil)
        #expect(!DesignTokens.Motion.shouldAnimate(reduceMotion: true))
        #expect(DesignTokens.Motion.shouldAnimate(reduceMotion: false))
    }
}

@Suite("Player polish accessibility identifiers")
struct PlayerPolishIdentifierTests {

    @Test("Player, TOS, and watch-page identifiers touched by W6 are unchanged")
    func playerPolishIdentifiersPreserved() {
        #expect(AccessibilityID.Player.captionCue == "player.captionCue")
        #expect(AccessibilityID.Player.moreMenuScrollView == "player.moreMenu.scrollView")
        #expect(AccessibilityID.Player.moreMenuSpeedRow == "player.moreMenu.speedRow")
        #expect(AccessibilityID.Player.moreMenuCancel == "player.moreMenu.cancel")
        #expect(AccessibilityID.Player.moreMenuStatsForNerds == "player.moreMenu.statsForNerds")

        #expect(AccessibilityID.TOSPlayer.stateLabel == "tosPlayer.stateLabel")
        #expect(AccessibilityID.TOSPlayer.backButton == "tosPlayer.backButton")
        #expect(AccessibilityID.TOSPlayer.speedButton == "tosPlayer.speedButton")
        #expect(AccessibilityID.TOSPlayer.moreButton == "tosPlayer.moreButton")
        #expect(AccessibilityID.TOSPlayer.fatalErrorBanner == "tosPlayer.fatalErrorBanner")
        #expect(AccessibilityID.TOSPlayer.fatalErrorCloseButton == "tosPlayer.fatalErrorCloseButton")
        #expect(AccessibilityID.TOSPlayer.statsOverlay == "tosPlayer.statsOverlay")
        #expect(AccessibilityID.TOSPlayer.skipToast == "tosPlayer.skipToast")

        #expect(AccessibilityID.WatchPage.liveBadge == "tosWatchPage.liveBadge")
        #expect(AccessibilityID.WatchPage.upcomingBadge == "tosWatchPage.upcomingBadge")
        #expect(AccessibilityID.WatchPage.rydRatioPill == "tosWatchPage.rydRatioPill")
        #expect(AccessibilityID.WatchPage.dislikeRatioBar == "tosWatchPage.dislikeRatioBar")
        #expect(AccessibilityID.WatchPage.likeButton == "tosWatchPage.likeButton")
        #expect(AccessibilityID.WatchPage.dislikeButton == "tosWatchPage.dislikeButton")
    }
}
