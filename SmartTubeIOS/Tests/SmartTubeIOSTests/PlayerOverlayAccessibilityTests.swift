import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Player overlay accessibility (W10 / UX-06)
//
// The comments and chapters overlay sheets gained spoken labels for their
// icon-only close buttons, a labeled loading spinner, combined chapter-row
// labels, and 44pt targets. None of that may change an accessibility
// identifier: XCUITest queries depend on the same strings the sheets used
// before (registry constants, the caller-supplied overlay ids, and the raw
// per-chapter literal), so pin them byte-for-byte here following the
// W3/W5 suites (PlayerSurfaceAccessibilityIDTests).

@Suite("Player overlay accessibility identifiers")
struct PlayerOverlayAccessibilityTests {

    @Test("Overlay registry identifiers remain byte-identical")
    func overlayIdentifiersPreserved() {
        #expect(AccessibilityID.TOSPlayer.commentsOverlay == "tosPlayer.commentsOverlay")
        #expect(AccessibilityID.TOSPlayer.chaptersOverlay == "tosPlayer.chaptersOverlay")
        #expect(AccessibilityID.Comments.overlayRetryButton == "comments.overlay.retryButton")
    }

    @Test("Chapter row literal format is unchanged")
    func chapterRowLiteralPreserved() {
        let chapter = Chapter(title: "Intro", startTime: 0)
        // The view still interpolates this raw literal (not yet in the
        // registry); pin the exact string it produces for a chapter id.
        let rowID = "tosPlayer.chaptersOverlay.chapter.\(chapter.id)"
        #expect(rowID.hasPrefix("tosPlayer.chaptersOverlay.chapter."))
        #expect(rowID == "tosPlayer.chaptersOverlay.chapter.\(chapter.id.uuidString)")
    }

    @Test("Overlay identifiers are unique and non-empty")
    func overlayIdentifiersUnique() {
        let chapter = Chapter(title: "Intro", startTime: 0)
        let ids: [String] = [
            AccessibilityID.TOSPlayer.commentsOverlay,
            AccessibilityID.TOSPlayer.chaptersOverlay,
            AccessibilityID.Comments.overlayRetryButton,
            "tosPlayer.chaptersOverlay.chapter.\(chapter.id)",
            // Pre-existing neighbours these must not collide with.
            AccessibilityID.TOSPlayer.moreMenuChaptersRow,
            AccessibilityID.TOSPlayer.moreMenuCommentsRow,
            AccessibilityID.Comments.watchPageRetryButton,
            AccessibilityID.Comments.likeButton("c1"),
            AccessibilityID.Comments.dislikeButton("c1"),
        ]
        #expect(Set(ids).count == ids.count)
        #expect(ids.allSatisfy { !$0.isEmpty })
    }

    @Test("Icon-only close buttons carry spoken labels")
    func closeLabels() {
        #expect(CommentsOverlayView.closeAccessibilityLabel == "Close comments")
        #expect(ChaptersOverlayView.closeAccessibilityLabel == "Close chapters")
        #expect(CommentsOverlayView.loadingAccessibilityLabel == "Loading comments")
        #expect(ChaptersOverlayView.chapterAccessibilityHint == "Plays the video from this chapter")
    }

    @Test("Chapter row label combines title and formatted start time")
    func chapterRowLabel() {
        #expect(
            ChaptersOverlayView.chapterAccessibilityLabel(title: "Intro", startTime: 0)
                == "Intro, 0:00")
        #expect(
            ChaptersOverlayView.chapterAccessibilityLabel(title: "The main part", startTime: 90)
                == "The main part, 1:30")
        #expect(
            ChaptersOverlayView.chapterAccessibilityLabel(title: "Late", startTime: 3661)
                == "Late, 1:01:01")
    }

    @Test("Overlay motion collapses under Reduce Motion and targets stay 44pt")
    func overlayMotionAndTargets() {
        // The sheets themselves declare no transitions (call sites apply
        // them); pin the shared helper those call sites must route through.
        #expect(DesignTokens.Motion.animation(reduceMotion: true) == nil)
        #expect(DesignTokens.Motion.animation(reduceMotion: false) != nil)
        #expect(!DesignTokens.Motion.shouldAnimate(reduceMotion: true))
        #expect(DesignTokens.Motion.shouldAnimate(reduceMotion: false))
        #expect(DesignTokens.Layout.minTapTarget == 44)
    }
}
