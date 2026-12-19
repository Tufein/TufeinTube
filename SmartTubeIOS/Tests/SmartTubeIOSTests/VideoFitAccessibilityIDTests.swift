import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Video Fit accessibility identifiers (W13)
//
// `AccessibilityID.VideoFit` is the central registry for the Fit/Fill
// surfaces (toggle, canvas, stats row) plus the Player-settings picker in
// `AccessibilityID.Settings`. Values are new (no legacy literal to preserve)
// but must follow the existing `player.videoFit.*` / `settings.*` naming
// style and must not collide with any neighbouring registry value —
// XCUITest queries key off these strings.

@Suite("Video Fit accessibility identifiers")
struct VideoFitAccessibilityIDTests {

    @Test("Video Fit registry values match the chosen naming style")
    func videoFitIdentifiersPreserved() {
        #expect(AccessibilityID.VideoFit.toggle == "player.videoFit.toggle")
        #expect(AccessibilityID.VideoFit.canvas == "player.videoFit.canvas")
        #expect(AccessibilityID.VideoFit.statsRow == "player.videoFit.statsRow")
        #expect(AccessibilityID.Settings.videoFitPicker == "settings.videoFitPicker")
    }

    @Test("Video Fit identifiers are unique and non-empty")
    func videoFitIdentifiersUnique() {
        let ids: [String] = [
            AccessibilityID.VideoFit.toggle,
            AccessibilityID.VideoFit.canvas,
            AccessibilityID.VideoFit.statsRow,
            AccessibilityID.Settings.videoFitPicker,
            // Pre-existing neighbours these must not collide with.
            AccessibilityID.Player.statsOverlay,
            AccessibilityID.Player.moreMenuStatsForNerds,
            AccessibilityID.Player.moreMenuScrollView,
            AccessibilityID.Player.pipButton,
            AccessibilityID.TOSPlayer.statsOverlay,
            AccessibilityID.TOSPlayer.moreMenuPlaybackStatsRow,
            AccessibilityID.TOSPlayer.moreButton,
            AccessibilityID.Settings.playbackSpeedPicker,
            AccessibilityID.Settings.pipEnabledToggle,
            AccessibilityID.Settings.preferredQualityPicker,
            AccessibilityID.MiniPlayer.bar,
        ]
        #expect(Set(ids).count == ids.count)
        #expect(ids.allSatisfy { !$0.isEmpty })
    }

    @Test("Video Fit player-surface identifiers share the player.videoFit prefix")
    func videoFitIdentifierStyle() {
        for id in [
            AccessibilityID.VideoFit.toggle,
            AccessibilityID.VideoFit.canvas,
            AccessibilityID.VideoFit.statsRow,
        ] {
            #expect(id.hasPrefix("player.videoFit."))
            #expect(!id.contains(" "))
        }
        #expect(AccessibilityID.Settings.videoFitPicker.hasPrefix("settings."))
    }
}
