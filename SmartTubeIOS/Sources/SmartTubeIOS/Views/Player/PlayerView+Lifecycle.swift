import AVFoundation
import AVKit
import SmartTubeIOSCore
import SwiftUI
import os

#if canImport(UIKit)
import UIKit
#endif

private let swipeLog = CrashlyticsLogger(category: "Player")

#if os(macOS)
// MARK: - macOS playback command notifications (W11)
//
// AppEntry's macOS Playback menu posts these; the two macOS players
// (PlayerView below via applyPlatformLifecycleObservers, TOSPlayerView)
// receive them while mounted. The names live here — public in
// SmartTubeIOS — rather than in AppEntry (app target), which the package
// views cannot see; PlayerRemote cannot be reused either because it is
// iOS-only and the macOS scene branch never attaches the player stores
// it acts on. Posting while no player is mounted is a no-op: the
// receivers only exist inside the mounted player views.
public extension Notification.Name {
    static let macPlaybackToggle = Notification.Name("com.smarttube.macPlayback.togglePlayPause")
    static let macPlaybackSeekForward = Notification.Name("com.smarttube.macPlayback.seekForward")
    static let macPlaybackSeekBackward = Notification.Name("com.smarttube.macPlayback.seekBackward")
    static let macPlaybackNext = Notification.Name("com.smarttube.macPlayback.playNext")
    static let macPlaybackPrevious = Notification.Name("com.smarttube.macPlayback.playPrevious")
}

/// Single posting/interval definition shared by AppEntry's menu and both
/// player receivers. The center is injectable so tests can post to a
/// fresh NotificationCenter instead of `.default`.
public enum MacPlaybackCommands {
    /// Relative-seek step for the Seek Forward/Backward commands.
    public static let seekInterval: TimeInterval = 10

    public static func postToggle(center: NotificationCenter = .default) {
        center.post(name: .macPlaybackToggle, object: nil)
    }

    public static func postSeekForward(center: NotificationCenter = .default) {
        center.post(name: .macPlaybackSeekForward, object: nil)
    }

    public static func postSeekBackward(center: NotificationCenter = .default) {
        center.post(name: .macPlaybackSeekBackward, object: nil)
    }

    public static func postNext(center: NotificationCenter = .default) {
        center.post(name: .macPlaybackNext, object: nil)
    }

    public static func postPrevious(center: NotificationCenter = .default) {
        center.post(name: .macPlaybackPrevious, object: nil)
    }
}
#endif

#if !os(tvOS)
// MARK: - AVPlayer ambient backdrop gate (V5 Low Power Mode)

/// Renders the AVPlayer Fill ambient backdrop only when
/// `LowPowerPlaybackPolicy.shouldShowAmbientBackdrop` allows it: Fill mode,
/// a thumbnail, and Low Power Mode off. Observes
/// `NSProcessInfoPowerStateDidChange` (the `lowPowerModeDidChange`
/// notification) so toggling Low Power Mode hides/shows the backdrop live
/// without a reload. The decision itself is the pure policy in
/// `PlaybackViewModel+Quality.swift`.
private struct AVPlayerAmbientBackdropGate: View {
    let videoFitMode: AppSettings.VideoFitMode
    let thumbnailURL: URL?

    @State private var isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        Group {
            if LowPowerPlaybackPolicy.shouldShowAmbientBackdrop(
                videoFitMode: videoFitMode,
                hasThumbnail: thumbnailURL != nil,
                isLowPowerModeEnabled: isLowPowerModeEnabled),
                let thumbnailURL
            {
                AmbientBackdropView(thumbnailURL: thumbnailURL, style: .letterboxFill)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
}
#endif

// MARK: - PlayerView Lifecycle
extension PlayerView {

    // MARK: - Title and back-button overlay
    //
    // Extracted from bodyWithLifecycleModifiers to keep the Swift type-checker from
    // timing out on the cumulative modifier chain in that var (compiler error:
    // "unable to type-check this expression in reasonable time").
    @ViewBuilder
    private var titleAndBackButtonOverlay: some View {
        HStack(spacing: 0) {
            Button {
                #if os(iOS)
                swipeLog.notice(
                    "[PlayerView] backButton tapped — miniPlayerEnabled=\(store.settings.miniPlayerEnabled) presentation=\(String(describing: playerState.presentation))"
                )
                // W15: mini/hidden always show scale 1 (same reset the
                // presentation onChange performs; done here too so the
                // identity lands before minimize/stop acts).
                resetAvPlayerPinchZoom()
                if store.settings.miniPlayerEnabled { playerState.minimize() } else { playerState.stop() }
                swipeLog.notice(
                    "[PlayerView] backButton — done, presentation=\(String(describing: playerState.presentation))")
                #else
                vm.stop()
                withAnimation(.none) { dismiss() }
                #if os(macOS)
                browseVM.deepLinkedVideo = nil
                #endif
                #endif
            } label: {
                Color.clear.frame(width: 60, height: 60)
            }
            .accessibilityIdentifier("player.backButton")
            #if os(tvOS)
            .buttonStyle(.plain)
            .focusable(false)
            #endif
            Text(vm.playerInfo?.video.title ?? video.title)
                .font(.caption)
                .opacity(0)  // visually invisible (including emoji), accessible
                .accessibilityIdentifier("player.titleLabel")
                .accessibilityLabel(vm.playerInfo?.video.title ?? video.title)
                // macOS AX prunes opacity-0 elements by default — force the element
                // into the accessibility tree so XCUITest can always read it.
                .accessibilityHidden(false)
                .allowsHitTesting(false)
            // Probe stream result — only present during single-method probe runs.
            // Exposes the stream type + max resolution so StreamMethodProbeUITests
            // can read it without needing to parse device logs.
            if let result = vm.probeStreamResult {
                Text(result)
                    .font(.caption)
                    .opacity(0)
                    .accessibilityIdentifier("player.probeStreamResult")
                    .accessibilityLabel(result)
                    .accessibilityHidden(false)
                    .allowsHitTesting(false)
            }
        }
        #if !os(tvOS)
        .padding(.top, 60)
        #endif
    }

    // MARK: - Player content base view
    //
    // Contains the GeometryReader / ZStack with AVLayer, controls, and iOS swipe gesture.
    // Extracted from bodyWithLifecycleModifiers so the Swift type-checker handles each
    // property in a separate inference scope (compiler error: "unable to type-check
    // this expression in reasonable time").
    private var playerContentView: some View {
        let policy = GesturePolicy(settings: store.settings)
        // W15 AVPlayer pinch-zoom: one shared state for the persistent
        // host layer (see `AVPlayerPinchZoomState` in
        // `PlayerView+AVLayer.swift`). Read here so zoom changes
        // re-render the overlay's pan gate below.
        #if os(iOS)
        let pinchZoom = AVPlayerPinchZoomState.shared
        #endif
        // W17 ambient Fill thumbnail source: the same already-owned
        // current-video thumbnail AVPlayer uses elsewhere in this surface
        // (audio-only overlay reads `vm.playerInfo?.video.thumbnailURL`;
        // TOS's `displayThumbnailURL` is that VM's DeArrow-aware twin and
        // has no AVPlayer counterpart — `vm.currentVideo` is set at
        // `load()` start and follows next/previous within a presentation,
        // so it leads the chain; `video` is the presented-video fallback,
        // mirroring the title overlay's `vm.playerInfo?.video ?? video`).
        // No new fetch: `AmbientBackdropView` loads via the shared W3
        // `CachedAsyncImage` pipeline like TOS.
        #if !os(tvOS)
        let avAmbientThumbnailURL =
            vm.currentVideo?.thumbnailURL ?? vm.playerInfo?.video.thumbnailURL ?? video.thumbnailURL
        #endif
        return GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                // W17: AVPlayer Fill ambient letterbox — blurred thumbnail
                // behind the player layer, replacing the black above in
                // Fill's letterbox/pillarbox area (Fit keeps black). Lives
                // only here in the fullscreen content, never on the
                // persistent host view, so mini-player transplant and PiP
                // are unaffected by construction; the host layer is made
                // transparent in Fill by the representables below (and the
                // `applyVideoFitGravity` onChange sync), live with no
                // reload. Audio-only: the thumbnail overlay further down
                // paints its own opaque black, covering this backdrop
                // entirely — its behaviour is unchanged.
                #if !os(tvOS)
                // V5: hidden in Low Power Mode (`AVPlayerAmbientBackdropGate`
                // observes power-state changes and re-evaluates live).
                AVPlayerAmbientBackdropGate(
                    videoFitMode: store.settings.videoFitMode,
                    thumbnailURL: avAmbientThumbnailURL
                )
                .ignoresSafeArea()
                #endif

                #if os(iOS)
                // FullScreenPlayerLayerView: wraps PersistentPlayerHostView so the AVPlayerLayer
                // survives PlayerView dismiss/re-present cycles (mini-player feature).
                FullScreenPlayerLayerView(
                    hostView: playerState.playerHostView,
                    videoGravity: store.settings.videoFitMode.avGravity,
                    videoFitMode: store.settings.videoFitMode
                )
                .ignoresSafeArea()
                .accessibilityHidden(true)
                // Audio-only mode: overlay the thumbnail over the (hidden) player layer.
                // The AVPlayerLayer stays in the hierarchy so PiP attachment is undisturbed.
                if vm.isAudioOnlyMode {
                    audioOnlyThumbnailOverlay
                }
                #elseif os(tvOS)
                // PlayerAVLayerView: bare AVPlayerLayer without AVPlayerViewController.
                // AVPlayerViewController (VideoPlayer) dominates the UIKit accessibility
                // tree, making all overlaid SwiftUI elements invisible to XCUITest.
                PlayerAVLayerView(player: vm.player, videoGravity: store.settings.videoFitMode.avGravity)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
                if vm.isAudioOnlyMode {
                    audioOnlyThumbnailOverlay
                }
                #elseif os(macOS)
                PlayerNSLayerView(
                    player: vm.player, videoGravity: store.settings.videoFitMode.avGravity,
                    videoFitMode: store.settings.videoFitMode
                )
                .ignoresSafeArea()
                .accessibilityHidden(true)
                if vm.isAudioOnlyMode {
                    audioOnlyThumbnailOverlay
                }
                #else
                Color.black.ignoresSafeArea()
                #endif

                #if os(iOS)
                // Horizontal swipe layer: left → next video, right → previous video.
                // Uses UIKit-level UIPanGestureRecognizer so it fires above AVPlayerLayer.
                PlayerSwipeGestureOverlay(
                    onSwipeLeft: {
                        swipeLog.debug(
                            "[swipe-overlay] onSwipeLeft — isTransitioning=\(isTransitioning) isScrubbing=\(vm.isScrubbing) controlsVisible=\(vm.controlsVisible) hasNext=\(vm.hasNext)"
                        )
                        // W15: a pinch (or a settled zoom) owns the surface;
                        // swipe navigation must never fire out of it.
                        guard !isTransitioning, !pinchZoom.isPinching, !pinchZoom.isZoomed else { return }
                        if vm.hasNext {
                            performHorizontalTransition(direction: -1, screenWidth: geo.size.width) { vm.playNext() }
                        } else {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { slideOffset = 0 }
                        }
                    },
                    onSwipeRight: {
                        swipeLog.debug(
                            "[swipe-overlay] onSwipeRight — isTransitioning=\(isTransitioning) isScrubbing=\(vm.isScrubbing) controlsVisible=\(vm.controlsVisible) hasPrevious=\(vm.hasPrevious)"
                        )
                        guard !isTransitioning, !pinchZoom.isPinching, !pinchZoom.isZoomed else { return }
                        if vm.hasPrevious {
                            performHorizontalTransition(direction: 1, screenWidth: geo.size.width) { vm.playPrevious() }
                        } else {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { slideOffset = 0 }
                        }
                    },
                    onTap: {
                        // Suppress toggle-controls when end cards are active — taps belong to the cards.
                        if !vm.hasVisibleEndCards { vm.toggleControls() }
                    },
                    onDoubleTap: { normalizedX in
                        // W15 §1 double-tap arbitration (explicit): while
                        // the surface is pinch-zoomed a double-tap RESETS
                        // the zoom (scale → resetScale, offset → .zero)
                        // instead of the seek/aspect actions below; at
                        // scale 1 the existing double-tap behaviour is
                        // completely unchanged.
                        if pinchZoom.isZoomed {
                            resetAvPlayerPinchZoom()
                            return
                        }
                        let action = policy.doubleTapAction(normalizedX: Double(normalizedX))
                        switch action {
                        case .seekBack:
                            let seconds = store.settings.seekBackSeconds
                            vm.seekRelative(seconds: -Double(seconds))
                            seekToastMessage = "← \(seconds)s"
                            showGestureHUD(.seek(label: "← \(seconds)s", forward: false))
                            GestureHaptics.impact(for: policy)
                        case .seekForward:
                            let seconds = store.settings.seekForwardSeconds
                            vm.seekRelative(seconds: Double(seconds))
                            seekToastMessage = "\(seconds)s →"
                            showGestureHUD(.seek(label: "\(seconds)s →", forward: true))
                            GestureHaptics.impact(for: policy)
                        case .toggleAspect:
                            let newMode: AppSettings.VideoFitMode =
                                store.settings.videoFitMode == .fit ? .fill : .fit
                            store.settings.videoFitMode = newMode
                            scaleToast = newMode == .fill ? "Fill" : "Fit"
                            seekToastMessage = newMode == .fill ? "Fill" : "Fit"  // diagnostic: also set seekToast
                        case .none:
                            break
                        }
                    },
                    onTwoFingerTap: { vm.toggleStatsForNerds() },
                    onPanChanged: { dx in
                        // W15: while zoomed, 1-finger drags pan the zoomed
                        // video (SwiftUI drag in `avPlayerPinchZoomPanGesture`);
                        // the slide-offset/navigation pan stands down.
                        guard !isTransitioning, !pinchZoom.isPinching, !pinchZoom.isZoomed else { return }
                        if (dx < 0 && vm.hasNext) || (dx > 0 && vm.hasPrevious) {
                            slideOffset = dx
                        } else {
                            slideOffset = dx * 0.15
                        }
                    },
                    onSwipeCancelled: {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { slideOffset = 0 }
                    },
                    onLongPressStart: {
                        // W15: while zoomed the 1-finger touch belongs to
                        // pan; hold-for-speed must not hijack it.
                        guard !pinchZoom.isZoomed else { return }
                        vm.beginHoldSpeed(rate: policy.clampedHoldRate)
                        if vm.isHoldingToSpeed { GestureHaptics.impact(for: policy) }
                    },
                    onLongPressEnd: { vm.endHoldSpeed() },
                    onPinchActiveChanged: { active in
                        // W15: the overlay's UIKit pinch recognizer fires
                        // from the first pinch frame; mirror it into the
                        // zoom state so the swipe-down/navigation gates
                        // above (and below) stand down immediately. The
                        // zoom value itself is driven by the SwiftUI
                        // `MagnificationGesture` attached under this overlay.
                        if active {
                            pinchZoom.beginPinch()
                        } else {
                            pinchZoom.endPinch()
                        }
                    },
                    // onSwipeDown intentionally nil: the interactive
                    // swipeDownToMini modifier (applySwipeDownToMini in
                    // bodyWithLifecycleModifiers) owns swipe-down now.
                    // Keeping this non-interactive path too would
                    // double-minimize on release; here a vertical end now
                    // only cancels any horizontal slide offset.
                    // Disabled during scrubbing so the Slider can claim touches uncontested.
                    // Also disabled when controls are visible so SwiftUI buttons (Menu, etc.)
                    // receive touches directly without UIKit gesture interference.
                    isEnabled: !vm.isScrubbing && !vm.controlsVisible,
                    // W15: the UIKit pan (swipe navigation) stands down
                    // while zoomed — 1-finger drags pan the zoom instead.
                    // Tap/double-tap/long-press recognizers are unaffected
                    // (`isEnabled` above still governs them), so double-tap
                    // can reset the zoom.
                    isPanEnabled: !pinchZoom.isZoomed,
                    doubleTapEnabled: policy.doubleTapSeekEnabled,
                    longPressEnabled: policy.holdForSpeedEnabled,
                    swipeThreshold: CGFloat(policy.swipeThreshold)
                )
                .ignoresSafeArea()
                .accessibilityHidden(true)
                // W15: pinch-to-zoom + pan-while-zoomed, attached to this
                // topmost full-surface overlay view so the touches reach
                // them ahead of the player layer below. Both modifiers are
                // simultaneous (with each other and with the view's own
                // gestures): they never block taps, buttons or the
                // scrubber; the pan closure itself stands down while
                // scrubbing/unzoomed.
                .simultaneousGesture(avPlayerPinchZoomMagnificationGesture(viewportSize: geo.size))
                .simultaneousGesture(avPlayerPinchZoomPanGesture(viewportSize: geo.size))
                #endif

                #if os(macOS)
                // Transparent click layer for macOS — toggles controls overlay on click.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { if !vm.hasVisibleEndCards { vm.toggleControls() } }
                    .ignoresSafeArea()
                #endif

                // Loading spinner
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
                    .allowsHitTesting(false)
                }

                // Hold-to-speed badge — shown while user long-presses to boost speed
                #if os(iOS) || os(tvOS)
                if vm.isHoldingToSpeed {
                    HoldSpeedBadge(rate: policy.clampedHoldRate)
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                        .animation(.easeOut(duration: 0.15), value: vm.isHoldingToSpeed)
                }
                #endif

                #if os(iOS)
                if let gestureHUD {
                    GestureAdjustmentHUD(info: gestureHUD, style: policy.hudStyle)
                        .transition(.opacity)
                }
                #endif

                // Custom overlay controls
                if vm.controlsVisible {
                    makeControlsOverlay(size: geo.size, safeAreaInsets: geo.safeAreaInsets)
                        .ignoresSafeArea()
                        .transition(.opacity)
                        .animation(.easeInOut(duration: 0.25), value: vm.controlsVisible)
                        #if os(iOS)
                    // Allow horizontal swipe navigation even when the controls overlay is
                    // on screen.  .simultaneousGesture fires alongside button taps so the
                    // controls remain fully interactive; only clear horizontal drags
                    // (abs(dx) > abs(dy), distance > 50 pt) trigger navigation.
                    // Vertical swipe-down is owned by the interactive
                    // swipeDownToMini modifier on the outer player (see
                    // applySwipeDownToMini), so this drag stays
                    // horizontal-only and cannot double-minimize.
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 50, coordinateSpace: .global)
                            .onEnded { value in
                                let dx = value.translation.width
                                let dy = value.translation.height
                                // W15: pinch navigation is gated like the
                                // overlay pan — never navigate out of a
                                // pinch or a settled zoom.
                                guard !isTransitioning, !vm.isScrubbing,
                                    !pinchZoom.isPinching, !pinchZoom.isZoomed
                                else { return }
                                guard abs(dx) > abs(dy) else { return }
                                if dx < 0, vm.hasNext {
                                    performHorizontalTransition(direction: -1, screenWidth: geo.size.width) {
                                        vm.playNext()
                                    }
                                } else if dx > 0, vm.hasPrevious {
                                    performHorizontalTransition(direction: 1, screenWidth: geo.size.width) {
                                        vm.playPrevious()
                                    }
                                }
                            }
                    )
                        #endif
                }

                // Error banner
                if let err = vm.error {
                    errorBanner(err)
                }

                // SponsorBlock skip toast
                sponsorSkipToast

                // Caption cue overlay — shown when a track is selected and a cue is active
                if let cue = vm.currentCaptionCue {
                    VStack(spacing: 0) {
                        Spacer()
                        CaptionCueView(text: cue.text, style: store.settings.captionStyle)
                            // When controls are visible the scrub bar + bottom controls
                            // occupy ~130pt. Push captions above that area. When controls
                            // are hidden, a small margin from the safe-area bottom is enough.
                            .padding(.bottom, vm.controlsVisible ? 130 : 24)
                            .animation(.easeInOut(duration: 0.2), value: vm.controlsVisible)
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }

                // End cards — shown in the final seconds of a video.
                // Displayed regardless of controls visibility, matching official YouTube behaviour.
                #if !os(tvOS)
                if !vm.endCards.isEmpty {
                    EndCardOverlay(
                        cards: vm.endCards,
                        currentTime: vm.currentTime,
                        onSelect: { card in
                            guard let videoId = card.videoId else { return }
                            let video = Video(
                                id: videoId,
                                title: card.title,
                                channelTitle: "",
                                thumbnailURL: card.thumbnailURL
                            )
                            CrashlyticsLogger.setIntendedVideo(id: videoId, title: card.title)
                            vm.load(video: video)
                        }
                    )
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.25), value: vm.controlsVisible)
                }
                #endif

                // Stats for Nerds now renders via PlayerStatsOverlay in
                // PlayerView+Overlays (W11, same toggle flag) — the legacy
                // overlay remains only for Shorts (ShortsPlayerView).

                // Picker / sheet overlays — see PlayerView+Overlays.swift
                overlayStack

                // V3-sb-submit: Submit Segment sheet (row in
                // PlayerView+Overlays.swift). Not on tvOS (no remote focus
                // wiring for the sheet's touch controls).
                #if !os(tvOS)
                if showSubmitSegmentSheet {
                    submitSegmentOverlay
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        .animation(
                            DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeOut(duration: 0.2)),
                            value: showSubmitSegmentSheet)
                }
                #endif
            }
            .offset(x: slideOffset)
        }
        .background(Color.black.ignoresSafeArea())
        #if os(iOS)
        .toast(message: $scaleToast)
        .toast(message: $seekToastMessage)
        .toast(message: $qualityToastMessage)
        .toast(message: Binding(get: { vm.toastMessage }, set: { vm.toastMessage = $0 }))
        #endif
    }

    // V3-sb-submit: SubmitSegmentSheet wired to the AVPlayer view model.
    // Providers read `vm` live, so Set Start/Set End capture the playhead
    // at tap time even though the sheet is created once per presentation.
    var submitSegmentOverlay: some View {
        SubmitSegmentSheet(
            videoID: (vm.playerInfo?.video ?? video).id,
            durationProvider: { vm.duration },
            currentTimeProvider: { vm.currentTime },
            minSegmentDuration: store.settings.sponsorBlockMinSegmentDuration,
            onDismiss: { showSubmitSegmentSheet = false })
    }

    // MARK: - Full player body with lifecycle modifiers
    //
    // Extracted from body so the compiled symbol for `body` shrinks from ~16 KB to ~100 bytes.
    // All lifecycle wiring (onAppear, onChange, tvOS focus, navigation, alerts) lives here
    // as its own compiled function, keeping the type tree out of PlayerView.body.
    #if os(tvOS)
    // Extracted from bodyWithLifecycleModifiers to prevent Swift type-checker timeout
    // (error: "unable to type-check this expression in reasonable time").
    // Each property is a separate type-inference scope so the cumulative generic depth
    // of the modifier chain stays within the compiler threshold.
    private var tvosPlayerGestureModifiers: some View {
        playerContentView
            // When no overlay is open, the outer view is the exclusive focus target and
            // handles all remote input via onMoveCommand / onTapGesture.
            // When an overlay (more menu, quality, speed, sleep timer) is visible, focus is
            // yielded so the overlay's buttons are reachable by the Siri Remote.
            // `.focusScope` + `.prefersDefaultFocus` ensure the ZStack actively claims
            // default focus when pushed via NavigationStack, rather than waiting for the
            // focus engine to pick a child element or leaving focus on the previous screen.
            .focusScope(playerBodyNamespace)
            .prefersDefaultFocus(in: playerBodyNamespace)
            .focusable(!isAnyOverlayVisible && !isSkipToastActive)
            .focused($playerFocused)
            .modifier(
                ConditionalMoveCommand(enabled: !isAnyOverlayVisible && !isSkipToastActive) { direction in
                    swipeLog.debug(
                        "[tv] onMoveCommand dir=\(String(describing: direction)) isTransitioning=\(isTransitioning) highlighted=\(String(describing: highlightedControl))"
                    )
                    guard !isTransitioning else { return }
                    if let current = highlightedControl {
                        // Controls-nav mode: move the highlight between buttons.
                        highlightedControl = tvNextControl(from: current, direction: direction)
                        vm.showControls()
                    } else if vm.controlsVisible {
                        // Controls visible but nav not started yet.
                        // Left/right seeks directly (Siri Remote gen 1 edge-tap and D-pad seek UX);
                        // up/down enters control-navigation mode so the user can reach other buttons.
                        switch direction {
                        case .left: vm.seekRelative(seconds: -Double(store.settings.seekBackSeconds))
                        case .right: vm.seekRelative(seconds: Double(store.settings.seekForwardSeconds))
                        default:
                            highlightedControl = .playPause
                            vm.showControls()
                        }
                    } else {
                        // Controls hidden: left/right seek, up/down shows controls.
                        switch direction {
                        case .left: vm.seekRelative(seconds: -10)
                        case .right: vm.seekRelative(seconds: 10)
                        default:
                            vm.showControls()
                            highlightedControl = .playPause
                        }
                    }
                }
            )
            .onTapGesture {
                swipeLog.notice(
                    "[tv] onTapGesture (select) — isAnyOverlayVisible=\(isAnyOverlayVisible) highlighted=\(String(describing: highlightedControl)) controlsVisible=\(vm.controlsVisible)"
                )
                guard !isAnyOverlayVisible && !isSkipToastActive else { return }
                if let current = highlightedControl {
                    tvActivateControl(current)
                } else if vm.controlsVisible {
                    highlightedControl = .playPause
                    vm.showControls()
                } else {
                    vm.showControls()
                    highlightedControl = .playPause
                }
            }
            .onPlayPauseCommand { vm.togglePlayPause() }
            .onExitCommand {
                swipeLog.notice(
                    "[tv] onExitCommand — showMoreMenu=\(showMoreMenu) showQuality=\(showQualityPicker) showSpeed=\(showSpeedPicker) showSleep=\(showSleepTimerPicker) showCaption=\(showCaptionPicker) showAudio=\(showAudioTrackPicker) showDesc=\(showDescriptionSheet) showComments=\(showCommentsSheet) highlighted=\(String(describing: highlightedControl)) controlsVisible=\(vm.controlsVisible)"
                )
                // Dismiss any open overlay first — Menu/Back is the tvOS dismiss convention.
                if showMoreMenu {
                    showMoreMenu = false
                    return
                }
                if showQualityPicker {
                    showQualityPicker = false
                    return
                }
                if showSpeedPicker {
                    showSpeedPicker = false
                    return
                }
                if showSleepTimerPicker {
                    showSleepTimerPicker = false
                    return
                }
                if showCaptionPicker {
                    showCaptionPicker = false
                    return
                }
                if showAudioTrackPicker {
                    showAudioTrackPicker = false
                    return
                }
                if showDescriptionSheet {
                    showDescriptionSheet = false
                    return
                }
                if showCommentsSheet {
                    showCommentsSheet = false
                    return
                }
                if highlightedControl != nil {
                    // Esc/Menu from nav mode → exit nav mode, controls stay until timer.
                    highlightedControl = nil
                } else if vm.controlsVisible {
                    vm.toggleControls()
                } else {
                    vm.stop()
                    dismiss()
                }
            }
            .onChange(of: playerFocused) { _, focused in
                swipeLog.notice("[tv] playerFocused changed → \(focused) isAnyOverlayVisible=\(isAnyOverlayVisible)")
            }
    }

    // Second half of the tvOS modifier chain — split from tvosPlayerInputModifiers to
    // keep each property's generic depth under the Swift type-checker threshold.
    private var tvosPlayerOverlayModifiers: some View {
        tvosPlayerGestureModifiers
            .onChange(of: showMoreMenu) { _, visible in
                swipeLog.notice(
                    "[tv] showMoreMenu changed → \(visible) isAnyOverlayVisible=\(isAnyOverlayVisible) playerFocused=\(playerFocused)"
                )
                if visible {
                    // prefersDefaultFocus is consulted only when focus ENTERS a scope naturally.
                    // Since the overlay opens programmatically, we must explicitly route focus to
                    // the speed row so the Siri Remote Select button works immediately.
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 50_000_000)  // one render cycle (~50 ms)
                        moreMenuFocusedRow = .speed
                        swipeLog.notice("[tv] moreMenuFocusedRow set → .speed")
                    }
                } else {
                    moreMenuFocusedRow = nil
                }
            }
            .onChange(of: showSpeedPicker) { _, visible in
                swipeLog.notice("[tv] showSpeedPicker changed → \(visible)")
                if visible {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 50_000_000)
                        speedPickerFocused = true
                        swipeLog.notice("[tv] speedPickerFocused set → true")
                    }
                }
            }
            .onChange(of: showQualityPicker) { _, visible in
                swipeLog.notice("[tv] showQualityPicker changed → \(visible)")
                if visible {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 50_000_000)
                        qualityPickerFocused = true
                        swipeLog.notice("[tv] qualityPickerFocused set → true")
                    }
                }
            }
            .onChange(of: showSleepTimerPicker) { _, visible in
                swipeLog.notice("[tv] showSleepTimerPicker changed → \(visible)")
                if visible {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 50_000_000)
                        sleepTimerPickerFocused = true
                        swipeLog.notice("[tv] sleepTimerPickerFocused set → true")
                    }
                }
            }
            .onChange(of: showCaptionPicker) { _, visible in
                swipeLog.notice("[tv] showCaptionPicker changed → \(visible)")
                if visible {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 50_000_000)
                        captionPickerFocused = true
                        swipeLog.notice("[tv] captionPickerFocused set → true")
                    }
                } else {
                    captionPickerFocused = false
                }
            }
    }

    // Third split of the tvOS modifier chain.
    private var tvosPlayerChangeModifiers: some View {
        tvosPlayerOverlayModifiers
            .onChange(of: showAudioTrackPicker) { _, visible in
                swipeLog.notice("[tv] showAudioTrackPicker changed → \(visible)")
                if visible {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 50_000_000)
                        audioTrackPickerFocused = true
                        swipeLog.notice("[tv] audioTrackPickerFocused set → true")
                    }
                } else {
                    audioTrackPickerFocused = false
                }
            }
            .onChange(of: vm.currentToastSegment) { _, segment in
                swipeLog.notice(
                    "[tv] currentToastSegment changed → \(segment == nil ? "nil" : segment!.category.rawValue)")
                if segment != nil {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 50_000_000)
                        skipToastButtonFocused = true
                        swipeLog.notice("[tv] skipToastButtonFocused set → true")
                    }
                } else {
                    skipToastButtonFocused = false
                    if !isAnyOverlayVisible {
                        playerFocused = true
                    }
                }
            }
            .onChange(of: vm.controlsVisible) { _, visible in
                swipeLog.debug(
                    "[tv] controlsVisible changed → \(visible) highlighted=\(String(describing: highlightedControl)) isAnyOverlayVisible=\(isAnyOverlayVisible)"
                )
                if !visible {
                    highlightedControl = nil
                    // Only reclaim player focus when no overlay is open.
                    // focusScope(moreMenuNamespace) keeps focus inside the menu when
                    // controls hide, so no re-assertion is needed (and re-asserting
                    // would steal focus back from whichever row the user navigated to).
                    if !isAnyOverlayVisible {
                        playerFocused = true
                    }
                }
            }
            .onChange(of: isAnyOverlayVisible) { _, overlayVisible in
                swipeLog.notice(
                    "[tv] isAnyOverlayVisible changed → \(overlayVisible) — moreMenu=\(showMoreMenu) quality=\(showQualityPicker) speed=\(showSpeedPicker) sleep=\(showSleepTimerPicker)"
                )
                if overlayVisible {
                    // Pause the controls auto-hide timer so transport controls stay
                    // visible behind the overlay while it is open.
                    vm.cancelControlsHide()
                } else {
                    // Overlay dismissed — reclaim focus and clear nav state.
                    highlightedControl = nil
                    playerFocused = true
                }
            }
    }
    #endif

    var bodyWithLifecycleModifiers: some View {
        applyPinchZoomPresentationResets(
            to: applyOpenURLHandler(
                to: applyNavigationAndDownloads(
                    to: applyPlatformLifecycleObservers(
                        to: applySettingsObservers(
                            to: applyAppearAndDisappearModifiers(
                                to: applySwipeDownToMini(
                                    to: lifecycleBaseContent
                                )
                            )
                        )
                    )
                )
            )
        )
    }

    // W15: presentation-driven zoom resets, kept out of
    // `applyPlatformLifecycleObservers` (its own extraction was done to
    // stay under the function-length lint limit). iOS only: mini-player
    // presentation and PiP exist only there; off iOS this is the identity.
    //
    // - Entering mini-player (or hidden) returns the persistent host
    //   layer to identity — the zoom never transplants into the mini
    //   bar, and re-expanding starts unzoomed (the swipe-down release
    //   and back-button paths reset even earlier, before minimize acts).
    // - PiP always shows scale 1: reset as soon as PiP starts. This
    //   covers the manual PiP-button and background auto-starts, which
    //   bypass the swipe-down release reset.
    private func applyPinchZoomPresentationResets<Content: View>(to view: Content) -> some View {
        #if os(iOS)
        return
            view
            .onChange(of: playerState.presentation) { _, presentation in
                guard presentation != .fullScreen else { return }
                resetAvPlayerPinchZoom()
            }
            .onChange(of: isPiPActive) { _, isActive in
                if isActive { resetAvPlayerPinchZoom() }
            }
        #else
        return view
        #endif
    }

    // MARK: - Interactive swipe-down: PiP pop-up primary, mini-player fallback (W7/W8)
    //
    // Attached around `lifecycleBaseContent` (still inside every lifecycle
    // modifier) so the whole player — video layer, controls overlay and the
    // always-visible title/back overlay — follows the finger as one surface.
    // The modifier uses `.simultaneousGesture`, so it never claims touches
    // from the scrubber's highPriority drag, double-tap seek, button taps,
    // or the horizontal swipe-navigation gestures; its vertical-intent
    // guard locks horizontal/upward drags out (including scrub drags,
    // which are also excluded via `vm.isScrubbing` below). iOS only:
    // `playerState` exists only there, and tvOS has no swipe surface.
    #if os(iOS)
    /// True while a picker/menu/sheet overlay is open above the player —
    /// mirrors the tvOS-only `isAnyOverlayVisible` (PlayerView+tvOS.swift,
    /// unavailable on iOS) so swipe-down never fires out from under an
    /// overlay whose own drags/scrolls own the touch.
    private var hasOpenPlayerOverlay: Bool {
        showMoreMenu || showQualityPicker || showSpeedPicker || showSleepTimerPicker
            || showCaptionPicker || showAudioTrackPicker || showDescriptionSheet || showCommentsSheet
            || showSubmitSegmentSheet
    }

    private var swipeDownToMiniEnabled: Bool {
        playerState.presentation == .fullScreen
            && store.settings.miniPlayerEnabled
            && !vm.isScrubbing
            && !isTransitioning
            && !hasOpenPlayerOverlay
            // W15: while pinching, or while zoomed (1-finger drags pan the
            // zoom), swipe-down-to-mini is off — a pan must never feel
            // like a dismiss. Double-tap resets the zoom first.
            && !AVPlayerPinchZoomState.shared.isPinching
            && !AVPlayerPinchZoomState.shared.isZoomed
    }

    /// W9 §1: navigate Home after a successful swipe-down pop-up/mini via
    /// the shared deduped `PopupHomeNavigator` (posts the existing
    /// `.smartTubeOpenSection` route; RootView selects the Home tab and
    /// HomeView picks its own section). Called from exactly one switch
    /// branch per eligible release, after `minimize()`.
    private func goHomeAfterSwipeDownPopup() {
        PopupHomeNavigator.shared.goHome(source: .avPlayer)
    }
    #endif

    private func applySwipeDownToMini<Content: View>(to view: Content) -> some View {
        #if os(iOS)
        return view.swipeDownToMini(enabled: swipeDownToMiniEnabled) {
            // Re-check at release: scrub/transition state may have changed
            // while the drag was in flight. Minimizing reuses the existing
            // PlayerStateStore.minimize() path (playback continues into
            // the mini-player); it never stops playback. Spring-back /
            // no-intent releases never reach this closure (the modifier
            // only calls it past threshold), and a failed re-check here
            // is likewise a silent no-op: no PiP attempt, no minimize,
            // no navigation, no log.
            let eligibleRelease =
                playerState.presentation == .fullScreen && !vm.isScrubbing
                && !isTransitioning && !vm.isHoldingToSpeed
                // W15: re-check at release like the modifier enable above —
                // a pinch that started mid-drag owns the touch now.
                && !AVPlayerPinchZoomState.shared.isPinching
                && !AVPlayerPinchZoomState.shared.isZoomed
            guard eligibleRelease else { return }
            // W15: mini/PiP always show scale 1 — return the persistent
            // layer to identity BEFORE the PiP pop-up starts (PiP binds
            // the same layer tree) and before minimize transplants it.
            resetAvPlayerPinchZoom()
            // Hide controls via the existing toggle so the pop-up/mini-player
            // (and a later re-expand) starts clean; the auto-hide timer
            // is cancelled by toggleControls() when hiding.
            if vm.controlsVisible { vm.toggleControls() }
            // W8 §1 + W9 §1: try the PiP pop-up first, while the fullscreen
            // player layer is still attached; then, in both outcomes,
            // minimize() and navigate Home exactly once:
            // 1. start the pop-up (or learn why it is unavailable),
            // 2. minimize() — dismisses the fullscreen cover so the tab
            //    bar (pop-up case) / mini-player (fallback case) underneath
            //    is revealed while playback continues,
            // 3. post Home — RootView's `.smartTubeOpenSection` receiver
            //    selects the Home tab now that the cover is going away.
            // Posting Home before minimize would switch tabs under the
            // still-presented fullscreen player for no benefit.
            let decision = AVPlayerSwipeDownHomeDecision.decide(
                eligibleRelease: eligibleRelease,
                popup: startPiPPopupOrReportUnavailable()
            )
            switch decision {
            case .openPopupMinimizeAndGoHome:
                playerState.minimize()
                goHomeAfterSwipeDownPopup()
            case .fallBackToMiniAndGoHome(let reason):
                swipeLog.notice(
                    "[PlayerView] swipe-down: PiP pop-up unavailable (\(reason.rawValue)) — falling back to mini-player and going Home"
                )
                playerState.minimize()
                goHomeAfterSwipeDownPopup()
            case .noAction:
                break
            }
        }
        #else
        return view
        #endif
    }

    // MARK: - Lifecycle helpers

    /// Base player content + always-visible title/back-button overlay.
    private var lifecycleBaseContent: some View {
        Group {
            #if os(tvOS)
            tvosPlayerChangeModifiers
                .toolbar(.hidden, for: .tabBar)
            #elseif os(iOS)
            playerContentView
                .navigationBarHidden(true)
                .statusBarHidden(true)
                .toolbar(.hidden, for: .tabBar)
            #else
            playerContentView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            #endif
        }
        // Always-visible title badge so XCUITest can read the current video title
        // without waiting for the controls overlay to be shown.
        // Also provides an always-accessible back button for UI automation.
        .overlay(alignment: .topLeading) {
            titleAndBackButtonOverlay
        }
    }

    private func applyAppearAndDisappearModifiers<Content: View>(to view: Content) -> some View {
        view
            .onAppear {
                // W15: every fresh fullscreen appearance starts unzoomed.
                // The zoom state is keyed to the persistent host layer,
                // so without this a previous presentation's zoom would
                // leak into a new one whose onChange handlers were not
                // attached yet when it loaded.
                resetAvPlayerPinchZoom()
                handleOnAppear()
            }
            .onDisappear {
                handleOnDisappear()
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .background:
                    isInBackground = true
                    if isVisible { vm.handleBackground() }
                case .active:
                    isInBackground = false
                    if isVisible { vm.handleForeground() }
                default:
                    break
                }
            }
    }

    private func handleOnAppear() {
        swipeLog.notice("[PlayerView] onAppear id=\(video.id)")
        isVisible = true
        #if os(tvOS)
        playerFocused = true
        #endif
        #if os(iOS)
        // fix12: Post UIAccessibility.screenChanged so XCTest's accessibility engine
        // immediately re-checks the hierarchy after this view appears. Without this,
        // XCTest polls at ~0.25s intervals and may take 1.0-1.5s to find player.titleLabel
        // even when it is already in the tree. With this notification, XCTest wakes and
        // finds the element in the next snapshot (~0.1-0.2s). Harmless in production.
        UIAccessibility.post(notification: .screenChanged, argument: nil)
        swipeLog.notice("[orientation] onAppear — calling beginGeneratingDeviceOrientationNotifications")
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        let rawOrientation = UIDevice.current.orientation
        let physicallyLandscape: Bool
        if rawOrientation.isLandscape || rawOrientation.isPortrait {
            // OS has delivered a definitive device orientation.
            physicallyLandscape = rawOrientation.isLandscape
        } else {
            // rawOrientation is .unknown, .faceUp, or .faceDown — OS has not yet
            // delivered the first orientation notification. Fall back to the window
            // scene's interface orientation, which is always valid (it reflects the
            // status-bar orientation rather than the physical device sensor).
            let windowScene = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first
            physicallyLandscape = windowScene?.interfaceOrientation.isLandscape ?? false
            swipeLog.notice(
                "[orientation] onAppear — rawOrientation=\(rawOrientation.rawValue) is ambiguous; using windowScene interfaceOrientation=\(windowScene?.interfaceOrientation.rawValue ?? -1)"
            )
        }
        let alwaysPlayOnAppear = store.settings.landscapeAlwaysPlay
        let isLandscapeOnAppear = alwaysPlayOnAppear || physicallyLandscape
        vm.isLandscape = isLandscapeOnAppear
        swipeLog.notice(
            "[orientation] onAppear — rawOrientation=\(rawOrientation.rawValue) physicallyLandscape=\(physicallyLandscape) landscapeAlwaysPlay=\(alwaysPlayOnAppear) → isLandscape=\(isLandscapeOnAppear)"
        )
        if alwaysPlayOnAppear {
            swipeLog.notice("[orientation] onAppear — landscapeAlwaysPlay=true, setting playerIsActive=true")
            OrientationManager.shared.playerIsActive = true
        } else {
            swipeLog.notice("[orientation] onAppear — landscapeAlwaysPlay=false, playerIsActive remains false")
        }
        #endif
        #if os(iOS)
        // On iOS, PlayerStateStore.play(video:) already called vm.load() before
        // presenting. Only sync current user preferences; the video is already loading.
        vm.updateSettings(store.settings)
        vm.setPlaybackSpeed(vm.settings.playbackSpeed)
        vm.updateAuthToken(authService.accessToken)
        vm.updateSAPISID(authService.sapisid)
        if ProcessInfo.processInfo.arguments.contains("--uitesting-open-more-menu") {
            swipeLog.notice(
                "[PlayerView] --uitesting-open-more-menu launch arg detected — scheduling showMoreMenu=true")
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 600_000_000)
                swipeLog.notice("[PlayerView] --uitesting-open-more-menu: setting showMoreMenu=true")
                showMoreMenu = true
            }
        }
        // UI testing only: force-show controls and cancel the auto-hide timer so
        // the controls overlay stays on screen for the duration of the test.
        // Works correctly because vm.load() was already called from PlayerStateStore.play()
        // before this view appears, so controlsVisible was reset to false by load()
        // and we can unconditionally restore it here.
        if ProcessInfo.processInfo.arguments.contains("--uitesting-show-controls") {
            swipeLog.notice("[PlayerView] --uitesting-show-controls launch arg detected — showing controls")
            vm.showControls()
            vm.cancelControlsHide()
        }
        #else
        if vm.currentVideoId == video.id {
            // Spurious appear (e.g. a sheet temporarily covered us) — only resume
            // if playback was active before the view disappeared, so an intentional
            // user pause is not overridden (e.g. pause → background → foreground).
            if vm.wasPlayingBeforeSuspend {
                vm.resume()
            }
        } else {
            vm.load(video: video)
        }
        vm.updateSettings(store.settings)
        vm.setPlaybackSpeed(vm.settings.playbackSpeed)
        vm.updateAuthToken(authService.accessToken)
        // UI testing only: force-show controls so the test can find player.nextBtn.
        if ProcessInfo.processInfo.arguments.contains("--uitesting-show-controls") {
            swipeLog.notice("[PlayerView] --uitesting-show-controls (non-iOS) — showing controls")
            vm.showControls()
            vm.cancelControlsHide()
        }
        // UI testing only: force-show controls and/or the more menu so tests can
        // verify focus routing without relying on gesture delivery, which is
        // unreliable on the tvOS simulator.
        // Called AFTER load() so it runs after controlsVisible is reset to false.
        // cancelControlsHide() keeps the overlay permanently on screen for tests
        // that need to interact with controls elements.
        if ProcessInfo.processInfo.arguments.contains("--uitesting-show-controls") {
            swipeLog.notice("[tv] --uitesting-show-controls launch arg detected — calling showControls()")
            vm.showControls()
            vm.cancelControlsHide()
        }
        if ProcessInfo.processInfo.arguments.contains("--uitesting-open-more-menu") {
            swipeLog.notice(
                "[tv] --uitesting-open-more-menu launch arg detected — scheduling showMoreMenu=true after focus settles"
            )
            Task { @MainActor in
                // Brief delay lets the player body establish focus (via .prefersDefaultFocus)
                // before the overlay opens, so moreMenuNamespace can attract focus correctly.
                try? await Task.sleep(nanoseconds: 600_000_000)
                swipeLog.notice("[tv] --uitesting-open-more-menu: setting showMoreMenu=true")
                showMoreMenu = true
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--uitesting-open-sleep-timer-picker") {
            swipeLog.notice(
                "[tv] --uitesting-open-sleep-timer-picker launch arg detected — scheduling showSleepTimerPicker=true"
            )
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 600_000_000)
                swipeLog.notice("[tv] --uitesting-open-sleep-timer-picker: setting showSleepTimerPicker=true")
                showSleepTimerPicker = true
            }
        }
        #endif
    }

    private func handleOnDisappear() {
        swipeLog.notice("[PlayerView] onDisappear id=\(video.id) isInBackground=\(isInBackground)")
        isVisible = false
        guard !isInBackground else { return }
        #if os(iOS)
        let rawOrientationOnDisappear = UIDevice.current.orientation
        swipeLog.notice(
            "[orientation] onDisappear — rawOrientation=\(rawOrientationOnDisappear.rawValue) isLandscape was \(vm.isLandscape), playerIsActive was \(OrientationManager.shared.playerIsActive)"
        )
        OrientationManager.shared.playerIsActive = false
        vm.isLandscape = false
        swipeLog.notice(
            "[orientation] onDisappear — playerIsActive=false isLandscape=false, calling endGeneratingDeviceOrientationNotifications"
        )
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        // Skip suspend when minimizing to mini-player — playback should continue.
        guard playerState.presentation != .miniPlayer else { return }
        // Player view is being fully dismissed — release PiP controller so the
        // next play session creates a fresh one bound to the current playerLayer.
        pipController = nil
        pipDelegate = nil
        vm.suspend()
        #else
        vm.suspend()
        #endif
    }

    /// W13: apply a Video Fit change to the live player layer immediately,
    /// without reloading the item. iOS owns the persistent host view, so set
    /// its gravity directly; tvOS/macOS have no persistent host — their
    /// layer representables receive the new gravity when SwiftUI re-renders
    /// `playerContentView` from the same setting. PiP needs no special case:
    /// its controller is bound to this same layer (see the PiP creation in
    /// `applyPlatformLifecycleObservers`), so it inherits the current video
    /// gravity. The mini-player likewise transplants this host view; its
    /// backdrop keeps its existing fill logic (W13 roadmap §1), and
    /// re-expanding to full screen re-applies this setting via
    /// `FullScreenPlayerLayerView.updateUIView`.
    ///
    /// W17: alongside gravity, Fill clears the persistent host layer's
    /// black `backgroundColor` (Fit restores it) so the `.letterboxFill`
    /// ambient backdrop in `playerContentView` shows through; the
    /// representable's container background is synced in its
    /// `updateUIView` from the same setting. Both fire live from the
    /// settings `onChange` below — no reload, no representable recreation.
    /// A cleared layer left behind by a Fill→minimize is harmless: the
    /// mini container paints black and PiP's window is system-backed.
    private func applyVideoFitGravity(_ mode: AppSettings.VideoFitMode) {
        #if os(iOS)
        playerState.playerHostView.videoGravity = mode.avGravity
        playerState.playerHostView.playerLayer.backgroundColor =
            mode == .fill ? nil : UIColor.black.cgColor
        #endif
        swipeLog.notice("[PlayerView] videoFitMode changed → \(mode) gravity=\(mode.avGravity.rawValue)")
    }

    // MARK: - Screenshot (V3, iOS)
    //
    // More-menu row + handler live here; the row is referenced by the
    // one-line `moreMenuScreenshotRow` insertion in `moreMenuItems`
    // (PlayerView+Overlays.swift, where the AVPlayer more-menu list is
    // actually assembled — Video Fit's row lives in TOSPlayerView, its
    // AVPlayer-side *handling* above). iOS only: `PhotoSaver`'s Photos
    // write is iOS-only (mirrors downloads); literal accessibility ID
    // pending centralization in AccessibilityID.swift.
    @ViewBuilder var moreMenuScreenshotRow: some View {
        #if os(iOS)
        Button {
            saveScreenshotToPhotos()
        } label: {
            Label("Screenshot", systemImage: "camera")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        // swiftlint:disable:next raw_accessibility_identifier
        .accessibilityIdentifier(AccessibilityID.Player.screenshotRow)
        Divider()
        #endif
    }

    /// Grabs the current video frame with `AVAssetImageGenerator` at the
    /// player's current time (zero tolerance) and saves it to Photos via
    /// `PhotoSaver`. Semantics: video-only pixels — no player chrome, no
    /// letterbox, and the Video Fit Fill crop is *not* applied to the
    /// saved frame. No-item / transitioning / not-ready states fail with
    /// honest alert feedback (reusing `sponsorReportAlertItem`, the
    /// Lifecycle alert precedent) instead of crashing or saving black.
    private func saveScreenshotToPhotos() {
        showMoreMenu = false
        #if os(iOS)
        swipeLog.notice("[screenshot] requested")
        Task { @MainActor in
            guard !isTransitioning, let item = vm.player.currentItem, item.status == .readyToPlay else {
                swipeLog.error("[screenshot] ❌ no ready frame to capture")
                showScreenshotFeedback(
                    title: String(localized: "Screenshot Failed", bundle: .module),
                    message: String(
                        localized: "Couldn't take a screenshot right now. Please try again once the video is playing.",
                        bundle: .module))
                return
            }
            let asset = item.asset
            let time = vm.player.currentTime()
            // copyCGImage decodes synchronously — keep it off the main actor.
            let data = await Task.detached(priority: .userInitiated) { () -> Data? in
                let generator = AVAssetImageGenerator(asset: asset)
                generator.requestedTimeToleranceBefore = .zero
                generator.requestedTimeToleranceAfter = .zero
                generator.appliesPreferredTrackTransform = true
                guard let cgImage = try? generator.copyCGImage(at: time, actualTime: nil) else {
                    return nil
                }
                return UIImage(cgImage: cgImage).pngData()
            }.value
            guard let data, !data.isEmpty else {
                swipeLog.error("[screenshot] ❌ frame grab produced no image data")
                showScreenshotFeedback(
                    title: String(localized: "Screenshot Failed", bundle: .module),
                    message: String(
                        localized: "Couldn't take a screenshot right now. Please try again once the video is playing.",
                        bundle: .module))
                return
            }
            do {
                try await PhotoSaver().save(imageData: data)
                let title = vm.playerInfo?.video.title ?? video.title
                showScreenshotFeedback(
                    title: String(localized: "Saved to Gallery", bundle: .module),
                    message: String(
                        localized: "\"\(title)\" has been saved to your Photos library.", bundle: .module))
            } catch PhotoSaverError.accessDenied {
                showScreenshotFeedback(
                    title: String(localized: "Screenshot Failed", bundle: .module),
                    message: String(
                        localized:
                            "Could not save to Photos. Please check Settings → Privacy & Security → Photos and allow SmartTube to add photos.",
                        bundle: .module))
            } catch {
                swipeLog.error("[screenshot] ❌ save failed: \(error.localizedDescription)")
                showScreenshotFeedback(
                    title: String(localized: "Screenshot Failed", bundle: .module),
                    message: String(
                        localized: "Couldn't take a screenshot right now. Please try again once the video is playing.",
                        bundle: .module))
            }
        }
        #endif
    }

    #if os(iOS)
    private func showScreenshotFeedback(title: String, message: String) {
        sponsorReportAlertItem = DownloadAlertItem(title: title, message: message)
    }
    #endif

    // MARK: - W15 AVPlayer pinch-zoom (iOS surface)
    //
    // Depends-on: `PinchZoomPolicy` (SmartTubeIOSCore `GesturePolicy.swift`,
    // `clampScale`/`clampOffset`/`maxScale`/`resetScale`) is defined by the
    // parallel pinch-tos W15 change and cherry-picked first by the
    // integrator; this file intentionally contains no stub for it. All
    // policy calls are funnelled through `AVPlayerPinchZoomState`
    // (`PlayerView+AVLayer.swift`).
    //
    // Layer choice: the transform goes on `playerHostView.layer` — the
    // PersistentPlayerHostView's OWN layer — with render scale about its
    // centre anchor point. That exact layer object survives every
    // `FullScreenPlayerLayerView` representable update (updateUIView only
    // writes `videoGravity`) and the mini-player transplant (only the
    // view is reparented), so zoom applies live with no reload and PiP
    // attachment is undisturbed. It is deliberately NOT `playerLayer`
    // (the AVPlayerLayer sublayer AVKit binds PiP to and whose frame the
    // host resets on every layout) and NOT the view's `transform`/frame
    // (layout/constraints own those; `layer.transform` leaves layout
    // untouched). Mini/PiP always show scale 1 because the resets below
    // (presentation change, PiP start, swipe-down release, back button)
    // return this same layer to identity before/at entry.
    //
    // Gesture arbitration (explicit, roadmap §1): double-tap resets zoom
    // while zoomed and keeps seek/aspect at scale 1 (see `onDoubleTap`
    // above); 1-finger pan moves the zoom only while zoomed and never
    // also slides/navigates; swipe-down-to-mini is disabled while
    // pinching or zoomed (`swipeDownToMiniEnabled` + release re-check);
    // hold-for-speed does not start while zoomed. Nothing here animates:
    // application disables implicit layer actions (Reduce Motion safe).

    /// Reset zoom state and return the visible layer to identity. Safe on
    /// every platform (state-only off iOS); idempotent.
    private func resetAvPlayerPinchZoom() {
        AVPlayerPinchZoomState.shared.reset()
        #if os(iOS)
        AVPlayerPinchZoomState.shared.apply(to: playerState.playerHostView.layer)
        #endif
    }

    #if os(iOS)
    /// Push the shared zoom state's transform onto the persistent host
    /// layer. Called after every pinch/pan mutation; live, no reload.
    private func applyAvPlayerPinchZoomTransform() {
        AVPlayerPinchZoomState.shared.apply(to: playerState.playerHostView.layer)
    }

    /// Pinch-to-zoom: `MagnificationGesture` accumulation captured per
    /// physical pinch by the state. Attached via its own
    /// `.simultaneousGesture` view modifier at the call site (handler-
    /// wrapped gestures cannot be composed with `simultaneousGesture`).
    /// `viewportSize` is the player surface size, the policy's viewport.
    private func avPlayerPinchZoomMagnificationGesture(viewportSize: CGSize) -> some Gesture {
        let zoom = AVPlayerPinchZoomState.shared
        return MagnificationGesture()
            .onChanged { value in
                zoom.updatePinch(magnification: value, viewportSize: viewportSize)
                applyAvPlayerPinchZoomTransform()
            }
            .onEnded { _ in zoom.endPinch() }
    }

    /// 1-finger pan, active only while zoomed (the state no-ops at scale
    /// 1). Attached via its own `.simultaneousGesture` view modifier.
    private func avPlayerPinchZoomPanGesture(viewportSize: CGSize) -> some Gesture {
        let zoom = AVPlayerPinchZoomState.shared
        return DragGesture(minimumDistance: 0)
            .onChanged { value in
                // While scrubbing, the slider owns the touch outright;
                // unzoomed, there is nothing to pan.
                guard !vm.isScrubbing, zoom.isZoomed else { return }
                zoom.pan(
                    translation: CGPoint(x: value.translation.width, y: value.translation.height),
                    viewportSize: viewportSize)
                applyAvPlayerPinchZoomTransform()
            }
            .onEnded { _ in zoom.endPan() }
    }
    #endif

    private func applySettingsObservers<Content: View>(to view: Content) -> some View {
        view
            // VX-06 / PL-04: propagate live settings changes into the view model.
            .onChange(of: store.settings.audioOnlyMode) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.preferredAudioLanguage) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.preferredCaptionLanguage) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.captionStyle) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.playbackSpeed) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.channelPlaybackSpeeds) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.customPlaybackSpeeds) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.rememberQualityPerChannel) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.channelPreferredQualities) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.sleepTimerFadeOutEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.holdForSpeedRate) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.backgroundPlaybackEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.incognitoModeEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.historyState) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.sponsorBlockEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.sponsorBlockActions) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.sponsorBlockMinSegmentDuration) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.sponsorBlockExcludedChannels) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.loopEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.autoplayEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.shuffleEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.queueShuffleEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.queueRepeatMode) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.preferredQuality) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.deArrowEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.pipEnabled) { _, _ in vm.updateSettings(store.settings) }
            // W13: Video Fit applies to the live layer immediately (no reload).
            .onChange(of: store.settings.videoFitMode) { _, mode in applyVideoFitGravity(mode) }
            // W15: zoom resets on video change — both the presented video
            // identity and the actually-loaded video (next/previous within
            // one presentation only changes the latter).
            .onChange(of: video.id) { _, _ in resetAvPlayerPinchZoom() }
            .onChange(of: vm.currentVideoId) { _, _ in resetAvPlayerPinchZoom() }
            // W15: zoom resets on rotation / layout-kind flip
            // (portrait↔landscape changes `vm.isLandscape`).
            .onChange(of: vm.isLandscape) { _, _ in resetAvPlayerPinchZoom() }
            .alert(item: $sponsorReportAlertItem) { item in
                Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("OK")))
            }
    }

    private func applyPlatformLifecycleObservers<Content: View>(to view: Content) -> some View {
        #if os(iOS)
        // Create the PiP controller the first time the player actually starts
        // playing — AVPlayer must have a ready item for isPictureInPicturePossible
        // to ever become true. Creating it at view-appear time (before any item
        // is loaded) means it stays permanently inert.
        return
            view
            .onChange(of: vm.isPlaying) { _, playing in
                let pipUITestingOverride = ProcessInfo.processInfo.arguments.contains("--uitesting-enable-pip")
                guard playing, pipController == nil,
                    playerLayer.player != nil,
                    store.settings.pipEnabled,
                    pipUITestingOverride || AVPictureInPictureController.isPictureInPictureSupported()
                else { return }
                let pip = AVPictureInPictureController(playerLayer: playerLayer)
                pip?.canStartPictureInPictureAutomaticallyFromInline = true
                let delegate = PiPDelegate(
                    onActiveChange: { active in isPiPActive = active },
                    onDidStart: { vm.updateNowPlayingInfo() },
                    onRestore: { playerState.expand() }
                )
                pip?.delegate = delegate
                pipDelegate = delegate
                pipController = pip
            }
            // When PiP ends (user returns to app), release the stale controller so the
            // next background exit creates a fresh one attached to the current playerLayer.
            .onChange(of: isPiPActive) { wasActive, isActive in
                guard wasActive, !isActive else { return }
                pipController = nil
                pipDelegate = nil
            }
            // Update isLandscape when the device physically rotates.
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
                let orientation = UIDevice.current.orientation
                swipeLog.notice(
                    "[orientation] orientationDidChange — rawValue=\(orientation.rawValue) isValidInterfaceOrientation=\(orientation.isValidInterfaceOrientation) isLandscape=\(orientation.isLandscape) isPortrait=\(orientation.isPortrait)"
                )
                guard orientation.isValidInterfaceOrientation else {
                    swipeLog.notice(
                        "[orientation] orientationDidChange — skipped (not a valid interface orientation, e.g. face-up/face-down/unknown)"
                    )
                    return
                }
                let alwaysLandscape = store.settings.landscapeAlwaysPlay
                let physicalLandscape = orientation.isLandscape
                let newIsLandscape = isLandscapeLocked || alwaysLandscape || physicalLandscape
                let prevIsLandscape = vm.isLandscape
                let prevPlayerIsActive = OrientationManager.shared.playerIsActive
                vm.isLandscape = newIsLandscape
                OrientationManager.shared.playerIsActive = newIsLandscape
                swipeLog.notice(
                    "[orientation] orientationDidChange — landscapeLocked=\(isLandscapeLocked) landscapeAlwaysPlay=\(alwaysLandscape) physicalLandscape=\(physicalLandscape) isLandscape: \(prevIsLandscape) → \(newIsLandscape) playerIsActive: \(prevPlayerIsActive) → \(newIsLandscape)"
                )
            }
            // Keep isLandscape in sync when the user toggles "Landscape Always Play" while
            // the player is on screen.
            .onChange(of: store.settings.landscapeAlwaysPlay) { oldValue, alwaysLandscape in
                let rawOrientation = UIDevice.current.orientation
                let physicallyLandscape = rawOrientation.isLandscape
                let newIsLandscape = isLandscapeLocked || alwaysLandscape || physicallyLandscape
                let prevIsLandscape = vm.isLandscape
                let prevPlayerIsActive = OrientationManager.shared.playerIsActive
                vm.isLandscape = newIsLandscape
                OrientationManager.shared.playerIsActive = isLandscapeLocked || alwaysLandscape
                swipeLog.notice(
                    "[orientation] landscapeAlwaysPlay: \(oldValue) → \(alwaysLandscape) landscapeLocked=\(isLandscapeLocked) rawOrientation=\(rawOrientation.rawValue) physicallyLandscape=\(physicallyLandscape) isLandscape: \(prevIsLandscape) → \(newIsLandscape) playerIsActive: \(prevPlayerIsActive) → \(isLandscapeLocked || alwaysLandscape)"
                )
            }
            // Apply orientation immediately when the lock button is tapped.
            .onChange(of: isLandscapeLocked) { oldValue, isLocked in
                let rawOrientation = UIDevice.current.orientation
                let physicallyLandscape = rawOrientation.isLandscape
                let alwaysLandscape = store.settings.landscapeAlwaysPlay
                let newIsLandscape = isLocked || alwaysLandscape || physicallyLandscape
                let prevIsLandscape = vm.isLandscape
                let prevPlayerIsActive = OrientationManager.shared.playerIsActive
                vm.isLandscape = newIsLandscape
                OrientationManager.shared.playerIsActive = isLocked || alwaysLandscape
                swipeLog.notice(
                    "[orientation] landscapeLocked: \(oldValue) → \(isLocked) alwaysLandscape=\(alwaysLandscape) physicallyLandscape=\(physicallyLandscape) isLandscape: \(prevIsLandscape) → \(newIsLandscape) playerIsActive: \(prevPlayerIsActive) → \(isLocked || alwaysLandscape)"
                )
            }
        #elseif os(macOS)
        return applyMacPlaybackCommandObservers(to: view)
        #else
        return view
        #endif
    }

    #if os(macOS)
    // W11: AppEntry's Playback menu/keyboard commands (MacPlaybackCommands)
    // reach this AVPlayer only while the view is mounted — with no
    // player on screen the posts are no-ops, which is why the menu
    // items stay always-enabled. Seek/next/previous reuse the same
    // view-model APIs (and guards) as the swipe overlay above:
    // seekRelative clamps to >= 0 via seek(to:), playNext/playPrevious
    // no-op when their queue/history/suggestion source is empty.
    // Extracted from applyPlatformLifecycleObservers so the new branch
    // does not push that function's body past the lint limit.
    private func applyMacPlaybackCommandObservers<Content: View>(to view: Content) -> some View {
        view
            .onReceive(NotificationCenter.default.publisher(for: .macPlaybackToggle)) { _ in
                swipeLog.notice("[macOS-commands] togglePlayPause")
                vm.togglePlayPause()
            }
            .onReceive(NotificationCenter.default.publisher(for: .macPlaybackSeekForward)) { _ in
                swipeLog.notice("[macOS-commands] seekForward +\(MacPlaybackCommands.seekInterval)s")
                vm.seekRelative(seconds: MacPlaybackCommands.seekInterval)
            }
            .onReceive(NotificationCenter.default.publisher(for: .macPlaybackSeekBackward)) { _ in
                swipeLog.notice("[macOS-commands] seekBackward -\(MacPlaybackCommands.seekInterval)s")
                vm.seekRelative(seconds: -MacPlaybackCommands.seekInterval)
            }
            .onReceive(NotificationCenter.default.publisher(for: .macPlaybackNext)) { _ in
                swipeLog.notice("[macOS-commands] playNext hasNext=\(vm.hasNext)")
                if vm.hasNext { vm.playNext() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .macPlaybackPrevious)) { _ in
                swipeLog.notice("[macOS-commands] playPrevious hasPrevious=\(vm.hasPrevious)")
                if vm.hasPrevious { vm.playPrevious() }
            }
    }
    #endif

    private func applyNavigationAndDownloads<Content: View>(to view: Content) -> some View {
        let withNavigation = view.navigationDestination(item: $channelDestination) { dest in
            ChannelView(channelId: dest.channelId)
        }
        #if !os(tvOS) && ENABLE_DOWNLOADS
        return
            withNavigation
            .onChange(of: downloadService.state) { _, newState in
                switch newState {
                case .done:
                    let title = vm.playerInfo?.video.title ?? video.title
                    downloadAlertItem = DownloadAlertItem(
                        title: String(localized: "Saved to Gallery", bundle: .module),
                        message: String(
                            localized: "\"\(title)\" has been saved to your Photos library.", bundle: .module)
                    )
                    downloadService.reset()
                case .failed(let reason):
                    downloadAlertItem = DownloadAlertItem(
                        title: String(localized: "Download Failed", bundle: .module),
                        message: reason
                    )
                    downloadService.reset()
                default:
                    break
                }
            }
            .alert(item: $downloadAlertItem) { item in
                Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("OK")))
            }
            // W17 integrator wiring: "Download…" format picker (card menu has
            // the same sheet; the service is the player-owned instance here).
            .sheet(isPresented: $showDownloadFormatPicker) {
                DownloadFormatPickerView(
                    video: vm.playerInfo?.video ?? video,
                    downloadService: downloadService)
            }
        #else
        return withNavigation
        #endif
    }

    private func applyOpenURLHandler<Content: View>(to view: Content) -> some View {
        // Intercept smarttube://seek/<seconds> links emitted by timestamp spans in
        // descriptions and comments, and forward them to the player seek function.
        view.environment(
            \.openURL,
            OpenURLAction { url in
                if url.scheme == "smarttube", url.host == "seek",
                    let seconds = TimeInterval(url.lastPathComponent)
                {
                    vm.seek(to: seconds)
                    return .handled
                }
                return .systemAction
            })
    }

    // MARK: - Controls overlay

    /// Constructs the platform-appropriate `PlayerControlsOverlay` for this view.
    @ViewBuilder
    private func makeControlsOverlay(size: CGSize, safeAreaInsets: EdgeInsets) -> some View {
        #if os(iOS)
        PlayerControlsOverlay(
            size: size,
            safeAreaInsets: safeAreaInsets,
            video: video,
            controlScale: controlScale,
            showMoreMenu: $showMoreMenu,
            channelDestination: $channelDestination,
            pipController: $pipController,
            isPiPActive: $isPiPActive,
            isLandscapeLocked: $isLandscapeLocked,
            showQualityPicker: $showQualityPicker,
            showSpeedPicker: $showSpeedPicker,
            showAudioTrackPicker: $showAudioTrackPicker,
            showSleepTimerPicker: $showSleepTimerPicker
        )
        #elseif os(tvOS)
        PlayerControlsOverlay(
            size: size,
            safeAreaInsets: safeAreaInsets,
            video: video,
            controlScale: controlScale,
            showMoreMenu: $showMoreMenu,
            channelDestination: $channelDestination,
            vm: vm,
            highlightedControl: $highlightedControl
        )
        #else
        PlayerControlsOverlay(
            size: size,
            safeAreaInsets: safeAreaInsets,
            video: video,
            controlScale: controlScale,
            showMoreMenu: $showMoreMenu,
            channelDestination: $channelDestination,
            vm: vm,
            showQualityPicker: $showQualityPicker,
            showSpeedPicker: $showSpeedPicker,
            showAudioTrackPicker: $showAudioTrackPicker,
            showSleepTimerPicker: $showSleepTimerPicker
        )
        #endif
    }

    #if os(iOS)
    /// Shows the style-aware gesture HUD briefly (seek feedback on double-tap).
    func showGestureHUD(_ info: GestureAdjustmentInfo) {
        gestureHUD = info
        gestureHUDDismissTask?.cancel()
        gestureHUDDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { gestureHUD = nil }
        }
    }
    #endif

    // MARK: - Audio-only thumbnail overlay

    /// Shown in place of the video layer when `vm.isAudioOnlyMode == true`.
    /// The AVPlayerLayer is kept in the hierarchy (for PiP continuity) but covered by this view.
    @ViewBuilder
    var audioOnlyThumbnailOverlay: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let thumb = vm.playerInfo?.video.thumbnailURL {
                AsyncImage(url: thumb) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 280)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    case .failure:
                        Image(systemName: "music.note")
                            .font(.system(size: 48))
                            .foregroundStyle(.white.opacity(0.6))
                    default:
                        ProgressView()
                            .tint(.white)
                    }
                }
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 48))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .ignoresSafeArea()
        .accessibilityLabel("Audio only — thumbnail")
        .accessibilityIdentifier("player.audioOnlyOverlay")
    }
}
