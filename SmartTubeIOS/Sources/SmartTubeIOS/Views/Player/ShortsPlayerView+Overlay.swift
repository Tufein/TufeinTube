import SmartTubeIOSCore
import SwiftUI

// MARK: - Double-tap-like policy (W15)
//
// Pure resolution logic for the double-tap-like gesture, kept free of UIKit
// views so it is unit-testable. The gesture itself lives in
// `SwipeGestureOverlay` (window-level double-tap recognizer; the single-tap
// play/pause recognizer requires it to fail first — see that file and
// ShortsPlayerView's `onDoubleTap` call site for the latency tradeoff).
enum ShortsDoubleTapLikePolicy {

    /// Fraction of screen height below which the embed's native HTML5
    /// controls live (bottom ~12%). Single-tap play/pause already passed
    /// taps there through to WKWebView while paused (`ShortsPlayerView`
    /// `onTap`); double-tap-like honors the same zone so scrubbing/play
    /// presses on the native controls never toggle a like. One definition —
    /// both call sites read this constant.
    static let nativeControlsTopFraction: CGFloat = 0.88

    /// Snapshot of everything resolution depends on, gathered at the tap.
    struct Inputs {
        /// Tap location Y in window coords (same space as `screenHeight`).
        let pointY: CGFloat
        let screenHeight: CGFloat
        let isPaused: Bool
        let commentsPresented: Bool
        let isSignedIn: Bool
        let currentIndex: Int
        let videoCount: Int
    }

    /// The Short a double-tap applies to: always the CURRENT index, and
    /// only when it is in bounds. There is no target navigation — paging
    /// remains swipe-only.
    static func toggleTargetIndex(currentIndex: Int, videoCount: Int) -> Int? {
        guard videoCount > 0, currentIndex >= 0, currentIndex < videoCount else { return nil }
        return currentIndex
    }

    /// Whether a double-tap should toggle like right now:
    /// - comments sheet presented → its scrim/sheet owns taps (same gate as
    ///   paging/play-pause, via `ShortsCommentsPresenter`);
    /// - signed out → no like call and no burst (mirrors the TOS/AVPlayer
    ///   like rows, which are built only when `authService.isSignedIn`);
    /// - paused inside the native-controls zone → WKWebView owns the tap;
    /// - current index out of bounds → nothing to like.
    static func shouldToggleLike(_ inputs: Inputs) -> Bool {
        // `ShortsCommentsPresenter` lives in the `!os(tvOS)` comments sheet;
        // on tvOS there is no comments presentation, so paging is only ever
        // blocked by the presented flag itself.
        #if os(tvOS)
        let commentsAllowPaging = !inputs.commentsPresented
        #else
        let commentsAllowPaging = ShortsCommentsPresenter.allowsPaging(commentsPresented: inputs.commentsPresented)
        #endif
        guard commentsAllowPaging,
            inputs.isSignedIn,
            inputs.screenHeight > 0,
            toggleTargetIndex(currentIndex: inputs.currentIndex, videoCount: inputs.videoCount) != nil
        else { return false }
        if inputs.isPaused && inputs.pointY / inputs.screenHeight > nativeControlsTopFraction { return false }
        return true
    }
}

/// One in-flight heart-burst presentation (W15). `liked` is the Short's
/// like state AFTER the toggle (optimistic), so the burst's filled/outline
/// treatment reflects the new state immediately.
struct ShortsLikeBurst: Equatable {
    let id: UUID
    let location: CGPoint
    let liked: Bool
}

extension ShortsPlayerView {

    // MARK: - Always-visible index badge
    //
    // Rendered outside the ZStack (as an .overlay on the body) so UIViewRepresentable
    // elements inside the ZStack cannot absorb it from the accessibility tree.

    var indexBadge: some View {
        Text("\(currentIndex + 1) / \(videos.count)")
            .font(.caption)
            .foregroundStyle(.white.opacity(0.8))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.black.opacity(0.4))
            .clipShape(Capsule())
            .accessibilityIdentifier("shorts.indexLabel")
            .padding(.top, 12)
            .padding(.trailing, 20)
    }

    // MARK: - Overlay

    // When paused, the SwiftUI overlay must NOT use .contentShape(Rectangle()).
    // That modifier makes the full-screen UIHostingView the UIKit hit-test target,
    // blocking every touch from reaching the native HTML5 video controls inside
    // WKWebView. Without .contentShape, only the back button (which has a visible
    // background) is hit-testable; touches anywhere else fall through to WKWebView.
    // Swipe navigation while paused is handled by the window-level UIPanGestureRecognizer
    // in SwipeGestureOverlay, which fires regardless of which UIView owns the touch.

    @ViewBuilder
    var shortsOverlay: some View {
        #if os(iOS)
        // When paused, skip .contentShape so the UIHostingView doesn't intercept UIKit
        // touches in the transparent Spacer region — native controls need direct delivery.
        // Swipe navigation while paused is handled by the window-level UIPanGestureRecognizer
        // in SwipeGestureOverlay (fires regardless of which UIView owns the touch).
        if vm.playerState == .paused {
            overlayStack
        } else {
            overlayStack
                .contentShape(Rectangle())
                .simultaneousGesture(overlaySwipeGesture)
        }
        #else
        // tvOS/macOS: no iframe playerState shape on the AVPlayer VM; contentShape for
        // D-pad focus but no swipe gesture (navigation via .onMoveCommand instead).
        overlayStack
            .contentShape(Rectangle())
        #endif
    }

    private var overlayStack: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                // Back = the labelled equivalent of the W7 top-zone
                // swipe-down dismiss; both go through dismissShortsPlayer()
                // (Navigation) so stop/save-progress semantics match exactly.
                Button {
                    dismissShortsPlayer()
                } label: {
                    Image(systemName: AppSymbol.chevronLeft)
                        .font(.title2)
                        .foregroundStyle(.white)
                        .frame(
                            width: DesignTokens.Layout.minTapTarget,
                            height: DesignTokens.Layout.minTapTarget
                        )
                        .background(.black.opacity(0.4), in: Circle())
                }
                .accessibilityIdentifier("shorts.backButton")
                .accessibilityLabel(Text("Back", bundle: .module))
                Spacer()
                // In-player loop toggle (PL-08) — writes through to the persisted
                // `settings.loopEnabled` used by both the global Setting and
                // `ShortsEndOfVideoDecision` (on = replay current Short, off = advance).
                Button {
                    store.settings.loopEnabled.toggle()
                } label: {
                    Image(systemName: store.settings.loopEnabled ? AppSymbol.loopOne : AppSymbol.loop)
                        .font(.title3)
                        .foregroundStyle(store.settings.loopEnabled ? Color.white : Color.white.opacity(0.7))
                        .frame(
                            width: DesignTokens.Layout.minTapTarget,
                            height: DesignTokens.Layout.minTapTarget
                        )
                        .background(
                            store.settings.loopEnabled
                                ? Color.white.opacity(0.22) : Color.black.opacity(0.4),
                            in: Circle()
                        )
                }
                .accessibilityIdentifier(AccessibilityID.Shorts.loopButton)
                .accessibilityLabel(Text("Loop Short", bundle: .module))
                .accessibilityValue(store.settings.loopEnabled ? "On" : "Off")
                .accessibilityAddTraits(store.settings.loopEnabled ? [.isSelected] : [])
                #if os(iOS)
                // Mute/unmute toggle — persists across Shorts and is honored
                // after the muted autoplay bootstrap (PL-08).
                Button {
                    vm.toggleMuted()
                } label: {
                    Image(systemName: vm.isMuted ? AppSymbol.mute : AppSymbol.volumeUp)
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(
                            width: DesignTokens.Layout.minTapTarget,
                            height: DesignTokens.Layout.minTapTarget
                        )
                        .background(.black.opacity(0.4), in: Circle())
                }
                .accessibilityIdentifier(AccessibilityID.Shorts.muteButton)
                .accessibilityLabel(vm.isMuted ? "Unmute" : "Mute")
                #endif
                #if !os(tvOS)
                // Comments (V2) — opens the shared comments bottom sheet for
                // the current Short (see presentShortsComments below). No
                // count is shown: `Video` carries no comment count and the
                // controller's loaded count is only the first page, so a
                // number here would be invented. Hidden on tvOS, where the
                // shared overlay needs a focus namespace this player lacks.
                Button {
                    presentShortsComments()
                } label: {
                    Image(systemName: AppSymbol.bubbleLeftAndBubbleRight)
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(
                            width: DesignTokens.Layout.minTapTarget,
                            height: DesignTokens.Layout.minTapTarget
                        )
                        .background(.black.opacity(0.4), in: Circle())
                }
                .accessibilityIdentifier(AccessibilityID.Shorts.commentsButton)
                .accessibilityLabel(Text("Comments", bundle: .module))
                .disabled(shortsCommentsVideoId == nil)
                #endif
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)

            Spacer()
        }
        // Play/pause taps are handled by the window-level UITapGestureRecognizer in
        // SwipeGestureOverlay (onTap: { vm.togglePlayPause() }). A SwiftUI
        // .onTapGesture here would never fire — WKWebView absorbs UIKit touches
        // before the hosting UIView's gesture recognizers see them.
    }

    #if !os(tvOS)
    // MARK: - Comments (V2)
    //
    // Presentation mirrors TOSPlayerView/PlayerView+Overlays: a plain bool
    // toggles the shared CommentsOverlayView (via ShortsCommentsSheet) in
    // the hierarchy. The video id is snapshotted at tap time so paging
    // state changes underneath can never retarget an open sheet; the
    // gesture callbacks additionally gate on `showCommentsSheet` because
    // Shorts' paging recognizers are window-level and simultaneous.

    /// The playing view model's current video id, bridged across platforms:
    /// the iOS embed VM exposes a non-optional `videoId`, the AVPlayer VM a
    /// `currentVideo?.id`. Falls back to `videos[currentIndex]` through the
    /// presenter when empty.
    var shortsCommentsVideoId: String? {
        ShortsCommentsPresenter.resolveVideoId(
            vmVideoId: shortsVMVideoId, videos: videos, currentIndex: currentIndex)
    }

    private var shortsVMVideoId: String? {
        #if os(iOS)
        vm.currentVideoId
        #else
        vm.currentVideoId
        #endif
    }

    /// Opens the comments sheet for the current Short (no-op when no video
    /// id resolves). Presentation animation collapses under Reduce Motion.
    func presentShortsComments() {
        guard let videoId = shortsCommentsVideoId else { return }
        commentsSheetVideoId = videoId
        DesignTokens.Motion.perform(
            reduceMotion: reduceMotion,
            animation: .easeOut(duration: 0.2)
        ) {
            showCommentsSheet = true
        }
    }

    /// Closes the comments sheet (scrim tap / close button in the overlay).
    func dismissShortsComments() {
        DesignTokens.Motion.perform(
            reduceMotion: reduceMotion,
            animation: .easeOut(duration: 0.2)
        ) {
            showCommentsSheet = false
        }
    }
    #endif  // !os(tvOS)

    // MARK: - Double-tap-like heart burst (W15)

    /// Window-level double-tap (from `SwipeGestureOverlay.onDoubleTap`):
    /// toggles like on the CURRENT Short through the view model's shared
    /// `LikeDislikeController` wiring (same optimistic/rollback path as the
    /// TOS watch page), then shows a heart burst at the tap location.
    /// Resolution (comments/signed-in/native-controls-zone/index bounds) is
    /// pure policy — see `ShortsDoubleTapLikePolicy`. The extra
    /// `vm.currentVideoId == videos[target].id` guard keeps a tap landing
    /// mid-transition from liking a Short the VM has already moved past;
    /// during the slide animation `currentIndex` and the VM still agree on
    /// the outgoing Short, so a tap there likes what is on screen.
    func handleShortsDoubleTap(_ point: CGPoint) {
        #if os(iOS)
        let isPaused = vm.playerState == .paused
        #else
        let isPaused = false
        #endif
        guard
            ShortsDoubleTapLikePolicy.shouldToggleLike(
                .init(
                    pointY: point.y,
                    screenHeight: shortsContainerHeight,
                    isPaused: isPaused,
                    commentsPresented: showCommentsSheet,
                    isSignedIn: authService.isSignedIn,
                    currentIndex: currentIndex,
                    videoCount: videos.count
                )),
            let targetIndex = ShortsDoubleTapLikePolicy.toggleTargetIndex(
                currentIndex: currentIndex, videoCount: videos.count),
            videos.indices.contains(targetIndex),
            vm.currentVideoId == videos[targetIndex].id
        else { return }
        vm.like()
        showLikeBurst(location: point, liked: vm.likeStatus == .like)
    }

    /// Shows the burst and clears it after the animation window. Rapid
    /// re-taps replace the burst; the id check stops an older clear from
    /// removing a newer burst. No burst at all under Reduce Motion — the
    /// like itself still toggles (motion-only affordance).
    func showLikeBurst(location: CGPoint, liked: Bool) {
        guard !reduceMotion else { return }
        let burst = ShortsLikeBurst(id: UUID(), location: location, liked: liked)
        likeBurst = burst
        Task {
            try? await Task.sleep(for: .milliseconds(650))
            if likeBurst?.id == burst.id { likeBurst = nil }
        }
    }

    @ViewBuilder
    var likeBurstOverlay: some View {
        if let likeBurst, !reduceMotion {
            ZStack {
                Color.clear
                ShortsLikeBurstView(liked: likeBurst.liked)
                    .position(x: likeBurst.location.x, y: likeBurst.location.y)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    // MARK: - SponsorBlock toasts (PL-07)

    /// Shown independently of `controlsVisible` so an auto-skip's Undo toast and a
    /// manual skip prompt stay reachable after controls auto-hide. Gated by the
    /// shared `InterfaceClutterPolicy.showsSponsorToasts` (`hideSponsorToasts`).
    @ViewBuilder
    var sponsorToastOverlay: some View {
        Group {
            if InterfaceClutterPolicy.showsSponsorToasts(settings: store.settings) {
                VStack {
                    Spacer()
                    VStack(alignment: .leading, spacing: 8) {
                        if let segment = vm.recentAutoSkip {
                            undoAutoSkipToast(segment)
                        }
                        if let segment = vm.currentToastSegment {
                            skipToast(segment)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 16)
                    .padding(.bottom, 96)
                }
            }
        }
        .animation(
            DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeInOut(duration: 0.2)),
            value: vm.recentAutoSkip?.id
        )
        .animation(
            DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeInOut(duration: 0.2)),
            value: vm.currentToastSegment?.id
        )
        .alert(item: $reportSegmentAlert) { item in
            Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("OK")))
        }
    }

    private func skipToast(_ segment: SponsorSegment) -> some View {
        HStack(spacing: 8) {
            reportSegmentButton(segment)
            Button {
                vm.skipToastSegment()
            } label: {
                Label("Skip \(segment.category.displayName)", systemImage: AppSymbol.forwardFill)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(minHeight: DesignTokens.Layout.minTapTarget)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
            .contentShape(Capsule())
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.Shorts.skipToast)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func undoAutoSkipToast(_ segment: SponsorSegment) -> some View {
        HStack(spacing: 8) {
            reportSegmentButton(segment)
            Button {
                vm.undoAutoSkip()
            } label: {
                Label(
                    "Skipped \(segment.category.displayName) — Undo",
                    systemImage: AppSymbol.arrowUturnBackward
                )
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .background(.ultraThinMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
            .contentShape(Capsule())
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.Shorts.undoAutoSkipToast)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// Flag button shared by both SponsorBlock toasts — mirrors TOS/PlayerView.
    private func reportSegmentButton(_ segment: SponsorSegment) -> some View {
        Button {
            reportSegment(segment)
        } label: {
            Image(systemName: AppSymbol.flag)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(
                    width: DesignTokens.Layout.minTapTarget,
                    height: DesignTokens.Layout.minTapTarget
                )
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Report Incorrect Segment", bundle: .module))
        .accessibilityIdentifier(AccessibilityID.Shorts.reportSegmentButton)
    }

    /// Submits a downvote for this segment and surfaces a brief confirmation —
    /// same feedback flow as TOSPlayerView/PlayerView's report button.
    private func reportSegment(_ segment: SponsorSegment) {
        Task {
            let ok = await vm.reportIncorrectSegment(segment)
            reportSegmentAlert = DownloadAlertItem(
                title: ok
                    ? String(localized: "Reported", bundle: .module)
                    : String(localized: "Could Not Report", bundle: .module),
                message: ok
                    ? String(
                        localized: "Thanks for the feedback — this segment has been reported to SponsorBlock.",
                        bundle: .module)
                    : String(localized: "The report couldn't be sent. Please try again later.", bundle: .module)
            )
        }
    }

    // Swipe navigation gesture applied to the overlay when playing (contentShape active).
    // tvOS has no DragGesture — handled via .onMoveCommand in ShortsPlayerView.
    #if !os(tvOS)
    private var overlaySwipeGesture: some Gesture {
        DragGesture(minimumDistance: 50, coordinateSpace: .global)
            // A new drag clears any dismiss latch left by the previous one
            // (the window-level top-zone observer clears it on iOS; this
            // covers the overlay-only path, e.g. macOS). Safe mid-drag:
            // dismiss latches are only set at lift-off, after the last
            // changed event of a drag.
            .onChanged { _ in topZoneDismissLatched = false }
            .onEnded { value in
                // While the comments sheet is open its scroll/dismiss drags
                // own the surface; paging must not fire underneath it.
                guard !isTransitioning, ShortsCommentsPresenter.allowsPaging(commentsPresented: showCommentsSheet)
                else { return }
                let dy = value.translation.height
                guard abs(dy) > abs(value.translation.width) else { return }
                if dy < 0 {
                    if let next = ShortsNavigation.targetIndex(
                        vertical: -100, horizontal: 0,
                        current: currentIndex, count: videos.count
                    ) {
                        performVerticalTransition(direction: -1) { goTo(next) }
                    } else {
                        DesignTokens.Motion.perform(
                            reduceMotion: reduceMotion,
                            animation: .spring(response: 0.3, dampingFraction: 0.7)
                        ) {
                            slideOffset = 0
                        }
                    }
                } else {
                    // W7 top-zone swipe-down: a downward drag starting in the
                    // top zone past the dismiss threshold dismisses (same
                    // back-button path) instead of paging to the previous
                    // Short or loading more at the start. The latched/armed
                    // check covers the window observer's velocity decision;
                    // the startLocation check covers this gesture on its own
                    // (and macOS, which has no window pan). Sub-threshold
                    // top-zone drags keep the legacy outcome below.
                    let containerHeight = shortsContainerHeight
                    let armedDismiss =
                        topZoneDismissLatched
                        || (topZoneStartY.map {
                            ShortsSwipeDownDismissPolicy.shouldDismiss(
                                startY: $0, translationY: dy,
                                translationX: value.translation.width,
                                velocityY: topZoneVelocityY, containerHeight: containerHeight)
                        } ?? false)
                    let startZoneDismiss = ShortsSwipeDownDismissPolicy.shouldDismiss(
                        startY: value.startLocation.y, translationY: dy,
                        translationX: value.translation.width, velocityY: 0,
                        containerHeight: containerHeight)
                    if armedDismiss || startZoneDismiss {
                        topZoneDismissLatched = true
                        dismissShortsPlayer()
                    } else if let prev = ShortsNavigation.targetIndex(
                        vertical: 100, horizontal: 0,
                        current: currentIndex, count: videos.count
                    ) {
                        performVerticalTransition(direction: 1) { goTo(prev) }
                    } else {
                        loadMoreAtStart()
                    }
                }
            }
    }
    #endif
}

// MARK: - Heart burst view (W15)
//
// Simple pop-and-fade at the double-tap location: solid pink heart (the
// comments "hearted" badge's treatment, PlayerView+AuxViews) when the
// toggle liked, dimmer white when it unliked. Only ever presented when
// Reduce Motion is off (the overlay gates on it), so the animation here is
// unconditional. No haptic: Shorts has no nearby GestureHaptics usage to
// follow (that helper is the watch-page seek/brightness one).
private struct ShortsLikeBurstView: View {
    let liked: Bool
    @State private var animate = false

    var body: some View {
        Image(systemName: AppSymbol.heart)
            .font(.system(size: 72))
            .foregroundStyle(liked ? Color.pink : Color.white.opacity(0.75))
            .shadow(color: .black.opacity(0.35), radius: 6)
            .scaleEffect(animate ? 1.2 : 0.45)
            .opacity(animate ? 0 : 1)
            .onAppear {
                withAnimation(.easeOut(duration: 0.55)) { animate = true }
            }
    }
}
