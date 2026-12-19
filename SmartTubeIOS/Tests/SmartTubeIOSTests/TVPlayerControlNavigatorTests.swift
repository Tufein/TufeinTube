import Foundation
import SwiftUI
import Testing

@testable import SmartTubeIOS

// MARK: - W6 tvOS focus audit: TVPlayerControlNavigator (pure routing table)
//
// PlayerView+tvOS.swift keeps the control enum + navigator outside its
// `#if os(tvOS)` guard so this mapping is testable on the macOS host.

@Suite("TV player control navigation")
struct TVPlayerControlNavigatorTests {

    typealias Control = PlayerView.TVPlayerControl

    private func next(
        _ current: Control,
        _ direction: TVNavigationDirection,
        hasChapters: Bool = true,
        enabled: Set<Control> = Control.allRendered(hasChapters: true)
    ) -> Control {
        TVPlayerControlNavigator.next(
            from: current,
            direction: direction,
            hasChapters: hasChapters,
            isEnabled: { enabled.contains($0) })
    }

    // MARK: Column preservation (top ↔ centre, 1:1)

    @Test("Centre up preserves the column (seekBack→back, playPause→channel, seekForward→more)")
    func centerUpPreservesColumn() {
        #expect(next(.seekBack, .up) == .back)
        #expect(next(.playPause, .up) == .channel)
        #expect(next(.seekForward, .up) == .more)
    }

    @Test("Top down preserves the column (back→seekBack, channel→playPause, more→seekForward)")
    func topDownPreservesColumn() {
        #expect(next(.back, .down) == .seekBack)
        #expect(next(.channel, .down) == .playPause)
        #expect(next(.more, .down) == .seekForward)
    }

    // MARK: Centre ↔ bottom

    @Test(
        "Centre down maps by index with chapters (seekBack→prevVideo, playPause→prevChapter, seekForward→nextChapter)")
    func centerDownWithChapters() {
        #expect(next(.seekBack, .down) == .prevVideo)
        #expect(next(.playPause, .down) == .prevChapter)
        #expect(next(.seekForward, .down) == .nextChapter)
    }

    @Test("Bottom up maps to the centre row with chapters (playPause reachable from below)")
    func bottomUpWithChapters() {
        #expect(next(.prevVideo, .up) == .seekBack)
        #expect(next(.prevChapter, .up) == .playPause)
        #expect(next(.nextChapter, .up) == .seekForward)
        #expect(next(.nextVideo, .up) == .seekForward)
    }

    @Test("Without chapters the bottom row is prev/next video only")
    func withoutChapters() {
        let enabled = Control.allRendered(hasChapters: false)
        #expect(next(.seekBack, .down, hasChapters: false, enabled: enabled) == .prevVideo)
        #expect(next(.playPause, .down, hasChapters: false, enabled: enabled) == .nextVideo)
        #expect(next(.seekForward, .down, hasChapters: false, enabled: enabled) == .nextVideo)
        #expect(next(.prevVideo, .right, hasChapters: false, enabled: enabled) == .nextVideo)
        #expect(next(.nextVideo, .left, hasChapters: false, enabled: enabled) == .prevVideo)
        #expect(next(.prevVideo, .up, hasChapters: false, enabled: enabled) == .seekBack)
        #expect(next(.nextVideo, .up, hasChapters: false, enabled: enabled) == .seekForward)
    }

    // MARK: Horizontal chains + edges

    @Test("Horizontal chains traverse each row and stop at the edges")
    func horizontalChains() {
        #expect(next(.back, .right) == .channel)
        #expect(next(.channel, .right) == .more)
        #expect(next(.more, .right) == .more)
        #expect(next(.back, .left) == .back)
        #expect(next(.seekBack, .right) == .playPause)
        #expect(next(.seekForward, .right) == .seekForward)
        #expect(next(.prevVideo, .right) == .prevChapter)
        #expect(next(.prevChapter, .right) == .nextChapter)
        #expect(next(.nextChapter, .right) == .nextVideo)
        #expect(next(.nextVideo, .left) == .nextChapter)
        #expect(next(.prevVideo, .left) == .prevVideo)
        #expect(next(.back, .up) == .back)
        #expect(next(.prevVideo, .down) == .prevVideo)
    }

    // MARK: Disabled controls are skipped (activation would be a no-op)

    @Test("Disabled channel is skipped along the top row in both directions")
    func disabledChannelSkipped() {
        let enabled = Control.allRendered(hasChapters: true).subtracting([.channel])
        #expect(next(.back, .right, enabled: enabled) == .more)
        #expect(next(.more, .left, enabled: enabled) == .back)
    }

    @Test("Disabled channel above playPause keeps the highlight in place")
    func disabledChannelAbovePlayPause() {
        let enabled = Control.allRendered(hasChapters: true).subtracting([.channel])
        // ↑ targets the (disabled) channel column; routing stays rather than
        // landing on a control whose Select would do nothing.
        #expect(next(.playPause, .up, enabled: enabled) == .playPause)
    }

    @Test("Disabled next video blocks rightward movement at the row end")
    func disabledNextVideo() {
        let enabled = Control.allRendered(hasChapters: true).subtracting([.nextVideo])
        #expect(next(.nextChapter, .right, enabled: enabled) == .nextChapter)
        #expect(next(.seekForward, .down, enabled: enabled) == .nextChapter)
    }

    @Test("Disabled prev chapter below playPause keeps the highlight in place")
    func disabledPrevChapterBelowPlayPause() {
        let enabled = Control.allRendered(hasChapters: true).subtracting([.prevChapter])
        #expect(next(.playPause, .down, enabled: enabled) == .playPause)
    }

    @Test("A disabled control between enabled ones is passed through horizontally")
    func disabledMiddleSkippedHorizontally() {
        let enabled = Control.allRendered(hasChapters: true).subtracting([.prevChapter])
        #expect(next(.prevVideo, .right, enabled: enabled) == .nextChapter)
        #expect(next(.nextChapter, .left, enabled: enabled) == .prevVideo)
    }

    // MARK: Reachability (all enabled, from the centre entry point)

    @Test("Every rendered control is reachable from playPause (chapters and without)")
    func allControlsReachable() {
        for hasChapters in [true, false] {
            let enabled = Control.allRendered(hasChapters: hasChapters)
            var reached: Set<Control> = [.playPause]
            var frontier: [Control] = [.playPause]
            while let current = frontier.popLast() {
                for direction: TVNavigationDirection in [.up, .down, .left, .right] {
                    let candidate = next(current, direction, hasChapters: hasChapters, enabled: enabled)
                    if reached.insert(candidate).inserted {
                        frontier.append(candidate)
                    }
                }
            }
            #expect(reached == enabled)
        }
    }
}

extension PlayerView.TVPlayerControl {
    /// Controls the overlay renders for the given chapter state
    /// (chapter buttons appear only when the video has chapters).
    static func allRendered(hasChapters: Bool) -> Set<PlayerView.TVPlayerControl> {
        var controls: Set<PlayerView.TVPlayerControl> = [
            .back, .channel, .more, .seekBack, .playPause, .seekForward, .prevVideo, .nextVideo,
        ]
        if hasChapters {
            controls.formUnion([.prevChapter, .nextChapter])
        }
        return controls
    }
}
