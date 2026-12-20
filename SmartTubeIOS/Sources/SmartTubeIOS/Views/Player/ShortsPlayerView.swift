import AVFoundation
import SmartTubeIOSCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - ShortsPlayerView
//
// Full-screen vertical-swipe player for YouTube Shorts.
// Swipe up advances to the next short; swipe down goes to the previous one.
//
// AVPlayerViewController intercepts all UIKit touches before SwiftUI sees them,
// so a plain SwiftUI DragGesture layered above VideoPlayer is never delivered.
// Instead, a UIViewRepresentable installs a UIPanGestureRecognizer directly
// into the window that is set to cancel the AVPlayer's own recognizers, giving
// SwiftUI-side navigation full priority.

public struct ShortsPlayerView: View {
    public let startIndex: Int
    @State var videos: [Video]
    #if os(iOS)
    @State var vm: ShortsEmbedPlayerViewModel
    #else
    @State var vm: PlaybackViewModel
    #endif
    @State var currentIndex: Int
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(SettingsStore.self) var store
    @Environment(AuthService.self) var authService
    @State var slideOffset: CGFloat = 0
    /// W7 top-zone swipe-down state: start Y (window coords) of the in-flight
    /// pan when it began in the top zone, its latest translation/velocity,
    /// and a latch set when any callback for the current touch decides to
    /// dismiss — the sibling paging callbacks check it before paging, so
    /// callback ordering between recognizers cannot flip the outcome.
    @State var topZoneStartY: CGFloat?
    @State var topZoneTranslationX: CGFloat = 0
    @State var topZoneTranslationY: CGFloat = 0
    @State var topZoneVelocityY: CGFloat = 0
    @State var topZoneDismissLatched = false
    @State var isTransitioning = false
    @State var isFetchingMore = false
    /// Feedback alert for "Report Incorrect Segment" (PL-07) on either SponsorBlock toast.
    @State var reportSegmentAlert: DownloadAlertItem?
    /// Drives the comments bottom sheet (V2), mirroring
    /// `TOSPlayerView.showCommentsSheet`. While presented, Shorts paging /
    /// tap callbacks gate on it (see `ShortsCommentsPresenter`).
    @State var showCommentsSheet = false
    /// Video id snapshotted when the comments button is tapped — the sheet
    /// always shows that Short's comments even if playback state moves on.
    @State var commentsSheetVideoId: String?
    /// W15 double-tap-like heart burst (see ShortsPlayerView+Overlay).
    /// Non-nil only briefly after a qualifying double-tap, and never set
    /// under Reduce Motion.
    @State var likeBurst: ShortsLikeBurst?
    /// True while the app is backgrounded — guards onDisappear from calling stop()
    /// when iOS fires it as a side-effect of backgrounding rather than navigation.
    @State var isInBackground = false
    let api: InnerTubeAPI

    public init(videos: [Video], startIndex: Int = 0, api: InnerTubeAPI) {
        self.startIndex = startIndex
        self.api = api
        self._videos = State(initialValue: videos)
        self._currentIndex = State(initialValue: startIndex)
        #if os(iOS)
        self._vm = State(initialValue: ShortsEmbedPlayerViewModel(api: api))
        #else
        self._vm = State(initialValue: PlaybackViewModel(api: api))
        #endif
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                #if os(iOS)
                // Size the embed to its natural 9:16 aspect ratio and center it in the
                // screen, so equal blank margins appear above and below the video. This
                // moves the native HTML5 controls away from the very bottom edge.
                GeometryReader { geo in
                    let videoH = min(geo.size.height, geo.size.width * 16.0 / 9.0)
                    ZStack {
                        // Color.clear fills the ZStack to the full screen so the inner
                        // views are centered; allowsHitTesting(false) keeps it passthrough.
                        Color.clear.allowsHitTesting(false)
                        ShortsTOSWebView(vm: vm)
                            .frame(width: geo.size.width, height: videoH)
                            .accessibilityHidden(true)
                        // Cover the video area (not the margins) while the new embed loads.
                        if !vm.isReady {
                            Color.black
                                .frame(width: geo.size.width, height: videoH)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                                .accessibilityIdentifier("shorts.loadingCover")
                        }
                    }
                }
                .ignoresSafeArea()
                #else
                if ProcessInfo.processInfo.arguments.contains("--uitesting") {
                    Color.black.ignoresSafeArea()
                } else {
                    #if os(tvOS)
                    // PlayerAVLayerView instead of VideoPlayer/AVPlayerViewController.
                    // Using AVPlayerViewController (VideoPlayer) causes it to dominate
                    // the entire UIKit accessibility tree, hiding all overlaid SwiftUI
                    // elements (index badge, controls). A bare AVPlayerLayer renders
                    // video without any UIKit accessibility interference.
                    PlayerAVLayerView(player: vm.player, videoGravity: .resizeAspectFill)
                        .ignoresSafeArea()
                        .accessibilityHidden(true)
                    #else
                    Color.black.ignoresSafeArea()
                    #endif
                }
                #endif

                // Gesture capture layer — a UIViewRepresentable that installs a
                // UIPanGestureRecognizer at the UIKit level so it fires even when
                // AVPlayerViewController is absorbing touches below.
                #if os(iOS)
                // W7 top-zone drag observer: records where a pan started and
                // its translation/velocity, so a strong downward drag from
                // the top zone can claim the release instead of paging (W11:
                // PiP pop-up first, W7 dismiss as fallback; see
                // ShortsSwipeDownDismissPolicy). Passthrough like the paging
                // overlay below and registered first, so its began/changed
                // callbacks arm the state before the paging recognizer acts,
                // and its ended callback can latch a dismiss decision.
                ShortsTopZonePanOverlay(
                    onBegan: { startY in
                        // Comments sheet open: its own drags own the surface,
                        // so don't arm top-zone state that could dismiss/page.
                        guard ShortsCommentsPresenter.allowsPaging(commentsPresented: showCommentsSheet) else {
                            topZoneStartY = nil
                            return
                        }
                        topZoneDismissLatched = false
                        topZoneTranslationX = 0
                        topZoneTranslationY = 0
                        topZoneVelocityY = 0
                        topZoneStartY =
                            ShortsSwipeDownDismissPolicy.isInTopZone(
                                startY: startY, containerHeight: UIScreen.main.bounds.height)
                            ? startY : nil
                    },
                    onChanged: { ty, tx, vy in
                        guard topZoneStartY != nil, !isTransitioning,
                            ShortsCommentsPresenter.allowsPaging(commentsPresented: showCommentsSheet)
                        else { return }
                        topZoneTranslationY = ty
                        topZoneTranslationX = tx
                        topZoneVelocityY = vy
                        slideOffset = ty
                    },
                    onEnded: { ty, tx, vy in
                        guard let startY = topZoneStartY, !isTransitioning,
                            ShortsCommentsPresenter.allowsPaging(commentsPresented: showCommentsSheet)
                        else { return }
                        if ShortsSwipeDownDismissPolicy.shouldDismiss(
                            startY: startY, translationY: ty, translationX: tx,
                            velocityY: vy, containerHeight: UIScreen.main.bounds.height)
                        {
                            // W11: PiP pop-up first, W7 dismiss as fallback.
                            handleTopZoneSwipeDownRelease()
                        }
                    },
                    onCancelled: {}
                )
                .ignoresSafeArea()
                .accessibilityHidden(true)

                SwipeGestureOverlay(
                    onSwipeUp: {
                        resetTopZoneDragState()
                        guard !isTransitioning,
                            ShortsCommentsPresenter.allowsPaging(commentsPresented: showCommentsSheet)
                        else { return }
                        if let next = ShortsNavigation.targetIndex(
                            vertical: -100, horizontal: 0, current: currentIndex, count: videos.count)
                        {
                            performVerticalTransition(direction: -1) { goTo(next) }
                        } else {
                            DesignTokens.Motion.perform(
                                reduceMotion: reduceMotion,
                                animation: .spring(response: 0.3, dampingFraction: 0.7)
                            ) {
                                slideOffset = 0
                            }
                        }
                    },
                    onSwipeDown: {
                        // W7/W11: a downward drag that started in the top zone
                        // and reached the threshold — or was latched by the
                        // top-zone observer at lift-off — claims the release
                        // instead of paging: PiP pop-up first, back-button
                        // dismiss as fallback. Everything
                        // else (including sub-threshold top-zone drags) falls
                        // through to legacy previous / load-more-at-start.
                        // The latch is kept (not cleared here) so the
                        // simultaneous overlay DragGesture ending for the
                        // same touch also sees the dismiss decision.
                        let latched = topZoneDismissLatched
                        let armedStartY = topZoneStartY
                        let armedTranslationY = topZoneTranslationY
                        let armedTranslationX = topZoneTranslationX
                        let armedVelocityY = topZoneVelocityY
                        resetTopZoneDragState(clearLatch: false)
                        guard !isTransitioning,
                            ShortsCommentsPresenter.allowsPaging(commentsPresented: showCommentsSheet)
                        else { return }
                        let topZoneShouldDismiss =
                            armedStartY.map {
                                ShortsSwipeDownDismissPolicy.shouldDismiss(
                                    startY: $0, translationY: armedTranslationY,
                                    translationX: armedTranslationX, velocityY: armedVelocityY,
                                    containerHeight: UIScreen.main.bounds.height)
                            } ?? false
                        if latched || topZoneShouldDismiss {
                            // W11: try the portrait PiP pop-up first; the
                            // existing dismiss runs only when PiP cannot
                            // start now (see handleTopZoneSwipeDownRelease).
                            handleTopZoneSwipeDownRelease()
                            return
                        }
                        if let prev = ShortsNavigation.targetIndex(
                            vertical: 100, horizontal: 0, current: currentIndex, count: videos.count)
                        {
                            performVerticalTransition(direction: 1) { goTo(prev) }
                        } else {
                            loadMoreAtStart()
                        }
                    },
                    onTap: { point in
                        // Comments sheet open (V2): taps belong to the sheet
                        // (scrim dismiss / close button), not play/pause.
                        guard ShortsCommentsPresenter.allowsPaging(commentsPresented: showCommentsSheet) else { return }
                        // Native controls occupy the bottom ~12% of the screen (the HTML5
                        // controls bar at the bottom of the 9:16 embed). Taps there are
                        // passed through to WKWebView when paused so native controls work.
                        // Taps anywhere above that: toggle play/pause regardless of state.
                        let screenH = UIScreen.main.bounds.height
                        let inNativeControlsArea =
                            point.y / screenH > ShortsDoubleTapLikePolicy.nativeControlsTopFraction
                        if vm.playerState == .paused && inNativeControlsArea { return }
                        vm.togglePlayPause()
                    },
                    // W15 double-tap-like: fires INSTEAD of play/pause because
                    // SwipeGestureOverlay's single tap requires this recognizer
                    // to fail first — the accepted cost is single-tap latency
                    // while UIKit waits for the double-tap to fail.
                    onDoubleTap: { handleShortsDoubleTap($0) },
                    onTwoFingerTap: {},
                    onPanChanged: { dy in
                        guard !isTransitioning,
                            ShortsCommentsPresenter.allowsPaging(commentsPresented: showCommentsSheet)
                        else { return }
                        // Top-zone drag in flight: follow the finger 1:1 for
                        // the dismiss interaction. If the drag ends below the
                        // dismiss threshold this same offset is the paging
                        // follow the transition then continues from.
                        if topZoneStartY != nil {
                            slideOffset = dy
                            return
                        }
                        let canGoUp =
                            ShortsNavigation.targetIndex(
                                vertical: -100, horizontal: 0, current: currentIndex, count: videos.count) != nil
                        let canGoDown =
                            ShortsNavigation.targetIndex(
                                vertical: 100, horizontal: 0, current: currentIndex, count: videos.count) != nil
                        if (dy < 0 && canGoUp) || (dy > 0 && canGoDown) {
                            slideOffset = dy
                        } else {
                            slideOffset = dy * 0.15  // rubber-band resistance at boundaries
                        }
                    },
                    onSwipeCancelled: {
                        // Cancelled drag (incl. below the paging threshold):
                        // clear the top-zone state and spring back with no
                        // paging or dismiss state change.
                        resetTopZoneDragState()
                        DesignTokens.Motion.perform(
                            reduceMotion: reduceMotion,
                            animation: .spring(response: 0.3, dampingFraction: 0.7)
                        ) {
                            slideOffset = 0
                        }
                    }
                )
                .ignoresSafeArea()
                .accessibilityHidden(true)
                #endif

                #if !os(iOS)
                if vm.isLoading {
                    VStack(spacing: 12) {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(.white)
                            .scaleEffect(1.5)
                        if let msg = vm.retryStatusMessage {
                            Text(msg)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.75))
                                .transition(.opacity)
                                .animation(.easeInOut(duration: 0.3), value: vm.retryStatusMessage)
                        }
                    }
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.2), value: vm.isLoading)
                }

                // Stats for Nerds overlay (toggled by two-finger tap)
                if vm.statsForNerdsVisible {
                    StatsForNerdsOverlay(snapshot: vm.statsSnapshot)
                        .transition(.opacity)
                        .animation(.easeInOut(duration: 0.2), value: vm.statsForNerdsVisible)
                }
                #endif
            }
            // Single-tap always toggles play/pause via the UIKit window-level tap
            // recognizer inside SwipeGestureOverlay (onTap above); W15 adds a
            // window-level double-tap recognizer there for like (onDoubleTap
            // above), with the single tap requiring it to fail first. WKWebView
            // absorbs UIKit touches before this SwiftUI view sees them, so
            // .onTapGesture here would never fire — the window-level path is
            // the only reliable one.
            .offset(y: slideOffset)
            // Subtle shrink while a top-zone drag follows the finger;
            // 1 (no scale) when idle or under Reduce Motion.
            .scaleEffect(shortsTopZoneDismissScale)
            .background(Color.black.ignoresSafeArea())
            #if os(tvOS)
            // Siri Remote D-pad: up/down navigate prev/next short.
            .onMoveCommand { direction in
                guard !isTransitioning else { return }
                switch direction {
                case .up:
                    if let next = ShortsNavigation.targetIndex(
                        vertical: -100, horizontal: 0, current: currentIndex, count: videos.count)
                    {
                        performVerticalTransition(direction: -1) { goTo(next) }
                    }
                case .down:
                    if let prev = ShortsNavigation.targetIndex(
                        vertical: 100, horizontal: 0, current: currentIndex, count: videos.count)
                    {
                        performVerticalTransition(direction: 1) { goTo(prev) }
                    }
                default:
                    vm.toggleControls()
                }
            }
            #endif
            // indexBadge, controls overlay, and error banner are placed OUTSIDE the
            // ZStack as overlays so UIViewRepresentable elements (SwipeGestureOverlay)
            // inside the ZStack cannot absorb them from the accessibility tree.
            .overlay(alignment: .topTrailing) {
                indexBadge
            }
            .overlay {
                if shouldShowControlsOverlay {
                    shortsOverlay
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("shorts.controlsOverlay")
                        .transition(.opacity)
                        .animation(
                            DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeInOut(duration: 0.2)),
                            value: shouldShowControlsOverlay
                        )
                }
            }
            .overlay {
                sponsorToastOverlay
            }
            // W15 heart burst for double-tap-like (Reduce-Motion-gated inside).
            .overlay { likeBurstOverlay }
            #if !os(tvOS)
            // Comments bottom sheet (V2) — presented exactly like
            // TOSPlayerView's comments overlay: conditional in-hierarchy
            // overlay, move-from-bottom + opacity (opacity only under
            // Reduce Motion), above the controls overlay. The paging
            // callbacks above gate on `showCommentsSheet` while open
            // because Shorts' window-level recognizers would otherwise
            // recognize simultaneously with the sheet's own touches.
            .overlay {
                if showCommentsSheet, let commentsSheetVideoId {
                    ShortsCommentsSheet(videoId: commentsSheetVideoId, api: api) {
                        dismissShortsComments()
                    }
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .animation(
                        DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeOut(duration: 0.2)),
                        value: showCommentsSheet)
                }
            }
            #endif
            .overlay {
                #if os(iOS)
                if let msg = vm.errorMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(12)
                        .background(.black.opacity(0.6))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .accessibilityIdentifier("shorts.errorBanner")
                }
                #else
                if let err = vm.error {
                    Text(err.localizedDescription)
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(12)
                        .background(.black.opacity(0.6))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .accessibilityIdentifier("shorts.errorBanner")
                }
                #endif
            }
            .overlay(alignment: .bottomTrailing) {
                if isFetchingMore {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                        .padding(12)
                        .background(.black.opacity(0.4))
                        .clipShape(Circle())
                        .padding(.bottom, 60)
                        .padding(.trailing, 20)
                        .transition(.opacity)
                }
            }
            #if os(iOS)
            .navigationBarHidden(true)
            .statusBarHidden(true)
            .toolbar(.hidden, for: .tabBar)
            #endif
            .ignoresSafeArea()
            .onAppear {
                if vm.currentVideoId == videos[currentIndex].id {
                    if vm.wasPlayingBeforeSuspend { vm.resume() }
                } else {
                    loadVideo(at: currentIndex)
                }
                if ProcessInfo.processInfo.arguments.contains("--uitesting-show-controls") {
                    vm.showControls()
                    vm.cancelControlsHide()
                }
            }
            .onDisappear {
                guard !isInBackground else { return }
                vm.stop()
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .background:
                    isInBackground = true
                    #if os(iOS)
                    // W11: a live PiP pop-up owns playback while backgrounded;
                    // the background pause must not freeze the floating window.
                    // (handleForeground then no-ops: wasPlayingBeforeSuspend
                    // was never set.)
                    if !vm.isShortsPiPActiveOrStarting {
                        vm.handleBackground()
                    }
                    #else
                    vm.handleBackground()
                    #endif
                case .active:
                    isInBackground = false
                    vm.handleForeground()
                default:
                    break
                }
            }
            // Keep Shorts playback policy and SponsorBlock decisions in sync with
            // live Settings changes instead of the settings snapshot from onAppear.
            .onChange(of: store.settings.loopEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.autoplayEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.shuffleEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.queueRepeatMode) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.queueShuffleEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.sponsorBlockEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.sponsorBlockActions) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.sponsorBlockMinSegmentDuration) { _, _ in
                vm.updateSettings(store.settings)
            }
            .onChange(of: store.settings.sponsorBlockExcludedChannels) { _, _ in
                vm.updateSettings(store.settings)
            }
            .onChange(of: store.settings.playbackSpeed) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.preferredQuality) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.incognitoModeEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.historyState) { _, _ in vm.updateSettings(store.settings) }
            #if os(iOS)
            .onChange(of: vm.playerState) { _, newState in
                // While comments are open (V2) the current Short must not
                // advance/replay underneath the sheet.
                if newState == .ended
                    && ShortsCommentsPresenter.allowsPaging(commentsPresented: showCommentsSheet)
                {
                    handleShortEnded()
                } else if newState == .playing {
                    // Restart auto-hide timer so controls fade out 3s after playback resumes.
                    vm.showControls()
                }
            }
            .onChange(of: vm.playerError) { _, newError in
                if newError != nil
                    && ShortsCommentsPresenter.allowsPaging(commentsPresented: showCommentsSheet)
                {
                    advanceAfterError()
                }
            }
            #endif
        }  // NavigationStack
    }

    private var shouldShowControlsOverlay: Bool {
        vm.controlsVisible
    }
}

// MARK: - ShortsTopZonePanOverlay (W7)

#if os(iOS)
/// Passthrough window-level pan observer that reports where a pan started
/// (window coordinates) plus its translation/velocity, so `ShortsPlayerView`
/// can apply `ShortsSwipeDownDismissPolicy` without disturbing the existing
/// paging recognizer in `SwipeGestureOverlay`, which reports only
/// translation direction. Reuses `PassthroughGestureView` (hit-test nil,
/// recognizers re-homed onto the window) and recognises simultaneously with
/// every other recognizer, so taps, the back/loop/mute buttons, native embed
/// controls, and the paging pan are unaffected — only the callbacks'
/// dismissal decision changes.
struct ShortsTopZonePanOverlay: UIViewRepresentable {
    /// Start Y of the pan in window coordinates (touch-down Y).
    var onBegan: (CGFloat) -> Void
    var onChanged: (_ translationY: CGFloat, _ translationX: CGFloat, _ velocityY: CGFloat) -> Void
    var onEnded: (_ translationY: CGFloat, _ translationX: CGFloat, _ velocityY: CGFloat) -> Void
    var onCancelled: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PassthroughGestureView {
        let view = PassthroughGestureView()
        view.backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.cancelsTouchesInView = false
        pan.delegate = context.coordinator
        view.managedGestureRecognizers = [pan]
        return view
    }

    func updateUIView(_ uiView: PassthroughGestureView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: ShortsTopZonePanOverlay

        init(_ parent: ShortsTopZonePanOverlay) { self.parent = parent }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool { true }

        @MainActor @objc func handlePan(_ gr: UIPanGestureRecognizer) {
            guard let view = gr.view else {
                parent.onCancelled()
                return
            }
            let t = gr.translation(in: view)
            switch gr.state {
            case .began:
                // Back out the small translation already accrued so callers
                // get the touch's starting Y, not its Y at recognition.
                parent.onBegan(gr.location(in: nil).y - t.y)
            case .changed:
                parent.onChanged(t.y, t.x, gr.velocity(in: view).y)
            case .ended:
                parent.onEnded(t.y, t.x, gr.velocity(in: view).y)
            case .cancelled, .failed:
                parent.onCancelled()
            default:
                break
            }
        }
    }
}
#endif
