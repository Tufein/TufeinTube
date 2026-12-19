import SmartTubeIOSCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// Pure decision logic for the W7 top-zone swipe-down-to-dismiss in Shorts.
///
/// Analysis of the existing gestures (see `ShortsPlayerView` /
/// `ShortsPlayerView+Overlay`):
/// - Vertical paging is the dominant Shorts gesture and is available from the
///   whole surface: swipe up = next Short, swipe down = previous Short — or,
///   at index 0, load-more-at-start (fetch and prepend older Shorts). It is
///   driven by the window-level pan in `SwipeGestureOverlay` plus the
///   simultaneous overlay `DragGesture` while playing.
/// - A tap toggles play/pause; taps in the bottom ~12% while paused pass
///   through to the native embed controls. The top bar holds the
///   back/loop/mute buttons (back = the labelled dismiss equivalent).
///
/// Gating rule (safest correct): dismissal is claimed ONLY for a downward
/// drag that *starts* in the top zone (top 12% of the surface, clamped to
/// 64–128pt so the zone tracks the top bar on small/large screens) AND
/// reaches the higher dismiss threshold (≥90pt translation or ≥800pt/s
/// downward velocity, per the W7 roadmap §1). Sub-threshold top-zone drags
/// keep the legacy paging outcome, and drags starting elsewhere are never
/// affected — so every paging capability remains reachable from every
/// index state (previous / load-more-at-start from a sub-threshold top
/// drag or any drag below the zone). No index-based gating: the gesture's
/// meaning must not depend on invisible index state; the same strong top
/// pull dismisses consistently, while the remaining ~88% of the surface
/// still pages exactly as before.
enum ShortsSwipeDownDismissPolicy {

    /// Roadmap §1 thresholds: releasing at or past either dismisses.
    static let dismissTranslationThreshold: CGFloat = 90
    static let dismissVelocityThreshold: CGFloat = 800

    /// Top-zone height as a fraction of the container height, clamped so
    /// the zone tracks the top bar (back button ends at roughly the top
    /// 56pt) on both small and large screens.
    static let topZoneFraction: CGFloat = 0.12
    static let minTopZoneHeight: CGFloat = 64
    static let maxTopZoneHeight: CGFloat = 128

    /// Interactive-follow scale: at most this much shrinkage at (and past)
    /// `fullFollowDistance` of downward follow.
    static let maxScaleReduction: CGFloat = 0.08
    static let fullFollowDistance: CGFloat = 300

    static func topZoneHeight(containerHeight: CGFloat) -> CGFloat {
        guard containerHeight > 0 else { return minTopZoneHeight }
        return min(max(containerHeight * topZoneFraction, minTopZoneHeight), maxTopZoneHeight)
    }

    static func isInTopZone(startY: CGFloat, containerHeight: CGFloat) -> Bool {
        guard startY >= 0 else { return false }
        return startY <= topZoneHeight(containerHeight: containerHeight)
    }

    /// Whether a completed downward drag that started at `startY` should
    /// dismiss the Shorts player instead of paging. Only a predominantly
    /// vertical downward drag starting in the top zone can dismiss, and
    /// only at the higher dismiss threshold; everything else falls through
    /// to legacy paging (previous / load-more-at-start) unchanged.
    static func shouldDismiss(
        startY: CGFloat,
        translationY: CGFloat,
        translationX: CGFloat,
        velocityY: CGFloat,
        containerHeight: CGFloat
    ) -> Bool {
        guard isInTopZone(startY: startY, containerHeight: containerHeight),
            translationY > 0,
            translationY > abs(translationX)
        else { return false }
        return translationY >= dismissTranslationThreshold
            || velocityY >= dismissVelocityThreshold
    }

    /// Interactive follow scale while a top-zone drag is in flight.
    /// Reduce Motion disables the scale entirely (threshold-only dismissal).
    static func followScale(translationY: CGFloat, reduceMotion: Bool) -> CGFloat {
        guard !reduceMotion, translationY > 0 else { return 1 }
        let progress = min(translationY / fullFollowDistance, 1)
        return 1 - maxScaleReduction * progress
    }
}

extension ShortsPlayerView {

    // MARK: - Top-zone swipe-down dismiss (W7)

    /// Dismisses the Shorts player back to the presenting tab — the exact
    /// path the overlay's back button uses, so SwiftUI's `onDisappear`
    /// fires `vm.stop()` (pause + `saveProgress()`) identically. No new
    /// player instance is created and no standby/prewarm path is touched
    /// (ADR-0008 stays in force).
    ///
    /// W11: if a PiP pop-up is currently up, it is stopped first (the close
    /// path restores the web view inline and stops playback); when PiP was
    /// never started this is a no-op and the dismiss is exactly as before.
    func dismissShortsPlayer() {
        #if os(iOS)
        vm.stopShortsPictureInPictureIfNeeded()
        #endif
        dismiss()
    }

    /// Granted top-zone swipe-down release (past the W7 threshold): try the
    /// W11 PiP pop-up first (`startShortsPiPPopup()`); only when PiP cannot
    /// start now take the existing W7 dismiss (`dismissShortsPlayer()` —
    /// back-button semantics, `stop()`/`saveProgress()` via `onDisappear`)
    /// EXACTLY as before W11. Sub-threshold drags and drags starting outside
    /// the top zone never reach here (W7 policy unchanged), so paging is
    /// untouched.
    ///
    /// On PiP success the Shorts view STAYS presented underneath the floating
    /// pop-up (no dismiss, no navigation): that is what lets tap-to-restore
    /// return the transplanted web view to its Shorts host and resume, and
    /// what keeps `onDisappear`/`stop()` from firing under a live PiP. The
    /// drag offset springs back exactly like a cancelled drag. The dismiss
    /// latch is set either way, so the sibling recognizer callback for the
    /// same touch cannot resurrect paging (and its second pop-up attempt is
    /// a no-op via the reducer's already-starting phase).
    func handleTopZoneSwipeDownRelease() {
        topZoneDismissLatched = true
        #if os(iOS)
        if vm.startShortsPiPPopup() {
            DesignTokens.Motion.perform(
                reduceMotion: reduceMotion,
                animation: .spring(response: 0.3, dampingFraction: 0.7)
            ) {
                slideOffset = 0
            }
            return
        }
        #endif
        dismissShortsPlayer()
    }

    /// Height of the surface the top-zone fraction is measured against.
    var shortsContainerHeight: CGFloat {
        #if os(iOS)
        UIScreen.main.bounds.height
        #else
        800
        #endif
    }

    /// Clears the in-flight top-zone drag state. The dismiss latch can be
    /// kept across the sibling callbacks of the same touch (the window pan
    /// and the simultaneous overlay `DragGesture` both end for one drag)
    /// so a second callback cannot resurrect paging after a dismiss
    /// decision; it is cleared at the next drag's start.
    func resetTopZoneDragState(clearLatch: Bool = true) {
        topZoneStartY = nil
        topZoneTranslationX = 0
        topZoneTranslationY = 0
        topZoneVelocityY = 0
        if clearLatch { topZoneDismissLatched = false }
    }

    /// Scale applied while a top-zone drag follows the finger; `1` unless
    /// a top-zone drag is in flight. Reduce Motion forces `1` in the
    /// policy, so there is no scale animation for those users.
    var shortsTopZoneDismissScale: CGFloat {
        guard topZoneStartY != nil else { return 1 }
        return ShortsSwipeDownDismissPolicy.followScale(
            translationY: topZoneTranslationY, reduceMotion: reduceMotion)
    }

    // MARK: - Navigation

    /// Animates the current content off-screen in `direction` (-1 = up, +1 = down),
    /// runs `action` to switch to the new video, then slides the new content in
    /// from the opposite side.
    func performVerticalTransition(direction: CGFloat, action: @escaping () -> Void) {
        #if os(iOS)
        let screenHeight = UIScreen.main.bounds.height
        #else
        let screenHeight: CGFloat = 800
        #endif
        isTransitioning = true
        withAnimation(.easeIn(duration: 0.2)) {
            slideOffset = direction * screenHeight
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            action()  // switch video, clears AVPlayer
            slideOffset = -direction * screenHeight  // snap to opposite side (off-screen)
            withAnimation(.easeOut(duration: 0.25)) {
                slideOffset = 0  // slide new content in
            }
            try? await Task.sleep(for: .milliseconds(270))
            isTransitioning = false
        }
    }

    func goTo(_ index: Int) {
        guard index >= 0, index < videos.count else { return }

        // The standby-swap/previous-swap "hot paths" (#271/#272/#274/#277) promoted a
        // pre-warmed VM by moving its WKWebView from a hidden/off-screen container
        // into the visible one, which retargets ShortsTOSWebView and triggers a
        // UIKit reparent. Confirmed on a physical device (#279, ADR-0008): that
        // reparent reliably leaves the screen solid black afterward — brightness=0
        // — even though decode is completely correct underneath (readyState=4, zero
        // errors in the [diag] log) the whole time. Three independent fixes were
        // tried (forcing a fresh layout + isHidden toggle nudge, positioning the
        // hidden hosts off-screen at full opacity instead of near-zero opacity,
        // explicitly deactivating stale Auto Layout constraints from the old
        // superview before reparenting) — none changed the outcome. With every swipe
        // forced through the plain loadVideo(at:) fallback below (same WKWebView,
        // never reparented — just an iframe-src swap), all 4 checks in
        // ShortsVisualPlaybackUITests.testHomeFirstShortPlaysAcrossThreeSwipes
        // rendered correctly (real brightness, no black frames) with no measurable
        // slowdown. Reparenting a WKWebView between view-hierarchy positions is not
        // reliable here — disabled permanently rather than continuing to chase a
        // UIKit/WebKit-level fix for a problem the simpler fallback path doesn't
        // have. Do not re-enable standby promotion without root-causing #279 first
        // (ADR-0008).
        currentIndex = index
        loadVideo(at: index)

        // Pre-fetch more Shorts when within 2 of the end.
        if index >= videos.count - 2 {
            loadMoreIfNeeded()
        }
        // Pre-fetch the next 2 shorts so swiping is instant.
        let lookahead = videos[(index + 1)..<min(index + 3, videos.count)].map(\.id)
        if !lookahead.isEmpty {
            let token = authService.accessToken
            let cats = store.settings.activeSponsorCategories
            Task(priority: .background) {
                for videoId in lookahead {
                    await VideoPreloadCache.shared.prefetch(
                        videoId: videoId,
                        sponsorCategories: cats,
                        authToken: token,
                        priority: .speculative
                    )
                }
            }
        }
        // Standby pre-warming was removed in the W5 dead-code cleanup: it was
        // never called (promotion is permanently disabled per ADR-0008/#279), so
        // pre-warming a standby WKWebView that is never promoted would just burn
        // CPU/battery/memory decoding video nobody sees. See the long comment above.
    }

    /// Fetches an additional batch of Shorts and appends them, deduplicating by id.
    func loadMoreIfNeeded() {
        guard !ProcessInfo.processInfo.arguments.contains("--uitesting") else { return }
        guard !isFetchingMore else { return }
        isFetchingMore = true
        let existingIDs = Set(videos.map(\.id))
        Task { @MainActor in
            defer { isFetchingMore = false }
            guard let group = try? await api.fetchShorts() else { return }
            let newVideos = group.videos.filter { !existingIDs.contains($0.id) }
            guard !newVideos.isEmpty else { return }
            videos.append(contentsOf: newVideos)
        }
    }

    /// Fetches a batch of Shorts, prepends them before the current video, adjusts
    /// `currentIndex` to keep the current video in place, then animates down into
    /// the last prepended video — giving the user new content above.
    func loadMoreAtStart() {
        guard !ProcessInfo.processInfo.arguments.contains("--uitesting") else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { slideOffset = 0 }
            return
        }
        guard !isFetchingMore else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { slideOffset = 0 }
            return
        }
        isFetchingMore = true
        // Spring back to centre while the fetch is in flight.
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { slideOffset = 0 }
        let existingIDs = Set(videos.map(\.id))
        Task { @MainActor in
            defer { isFetchingMore = false }
            guard let group = try? await api.fetchShorts() else { return }
            let newVideos = group.videos.filter { !existingIDs.contains($0.id) }
            guard !newVideos.isEmpty else { return }
            // Prepend the new videos; re-anchor currentIndex so the on-screen
            // video doesn't change, then animate down to the last prepended video.
            videos.insert(contentsOf: newVideos, at: 0)
            currentIndex += newVideos.count
            performVerticalTransition(direction: 1) { goTo(currentIndex - 1) }
        }
    }

    func loadVideo(at index: Int) {
        let video = videos[index]
        CrashlyticsLogger.setIntendedVideo(id: video.id, title: video.title)
        #if os(iOS)
        vm.updateSettings(store.settings)
        vm.loadShort(video: video)
        #else
        vm.load(video: video)
        vm.setPlaybackSpeed(store.settings.playbackSpeed)
        vm.updateSettings(store.settings)
        #endif
    }

    #if os(iOS)

    // MARK: - End of video / error recovery (iOS)

    /// Replicates `PlaybackViewModel.handlePlaybackEnd()`'s decision tree
    /// (PlaybackViewModel+Navigation.swift:114-163) for Shorts, via
    /// `ShortsEndOfVideoDecision` (Task 3) — called from `.onChange(of:
    /// vm.playerState)` when the TOS embed's `"stateChange"` reports `.ended`.
    func handleShortEnded() {
        switch ShortsEndOfVideoDecision.decide(
            settings: store.settings, currentIndex: currentIndex, count: videos.count)
        {
        case .replay:
            vm.seekTo(0)
            vm.play()
        case .advance(let next):
            performVerticalTransition(direction: -1) { goTo(next) }
        case .freeze:
            vm.videoEnded = true
        }
    }

    /// Per the design spec's Error Handling section: on a per-Short load failure or
    /// "ready" timeout, log it and auto-advance to the next Short after a brief
    /// delay (so the error banner is visible), mirroring swipe-up. If there's no
    /// next Short, freeze like a natural end.
    func advanceAfterError() {
        guard let error = vm.playerError, error.isFatal else { return }
        let erroredVideoId = vm.currentVideoId
        logEmbedLoadError(error, videoId: erroredVideoId)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1500))
            guard vm.currentVideoId == erroredVideoId, !isTransitioning else { return }
            if let next = ShortsNavigation.targetIndex(
                vertical: -100, horizontal: 0, current: currentIndex, count: videos.count)
            {
                performVerticalTransition(direction: -1) { goTo(next) }
            } else {
                vm.videoEnded = true
            }
        }
    }

    /// Logs a Shorts embed load failure via Crashlytics — mirrors the stall-logging
    /// pattern at PlaybackViewModel+Loading.swift:938 (bug #193), giving visibility
    /// into real-world embed failure rates per the design spec's Error Handling
    /// section.
    private func logEmbedLoadError(_ error: TOSPlayerError, videoId: String) {
        let reason: String
        switch error {
        case .notFound: reason = "notFound"
        case .embeddingDisabled: reason = "embeddingDisabled"
        case .iframeError(let code): reason = "iframeError(\(code))"
        case .webViewLoadFailed: reason = "readyTimeout"
        case .signInRequired: reason = "signInRequired"
        }
        let nsError = NSError(
            domain: "SmartTube.ShortsEmbedLoadFailure",
            code: 0,
            userInfo: [NSLocalizedDescriptionKey: "Shorts embed load failure: \(reason) (video \(videoId))"]
        )
        CrashlyticsLogger(category: "ShortsPlayer").recordNonFatal(
            nsError,
            userInfo: [
                "video_id": videoId,
                "reason": reason,
            ])
    }

    #endif
}
