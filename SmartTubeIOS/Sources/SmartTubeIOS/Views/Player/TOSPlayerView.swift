#if !os(tvOS)
import SwiftUI
import WebKit
import SmartTubeIOSCore
import os
#if os(iOS)
import UIKit
import AVFoundation
#endif

private let tosViewLog = Logger(subsystem: appSubsystem, category: "TOSPlayer")

// MARK: - Player sizing (watch page vs. immersive landscape)

private extension View {
    /// In portrait (watch page) the player is a 16:9 strip at the top; in
    /// landscape it fills the entire GeometryReader. NEVER use
    /// `.aspectRatio(nil, contentMode: .fit)` here: with a nil ratio SwiftUI
    /// constrains the view to its *ideal* size, which shrinks the video to a
    /// small floating frame on rotation. Follows PlayerView+Lifecycle's
    /// full-bleed GeometryReader/ZStack pattern instead.
    @ViewBuilder
    func playerSizing(watchPage: Bool, watchPageWidth: CGFloat) -> some View {
        if watchPage {
            self
                .frame(width: watchPageWidth, height: watchPageWidth * 9.0 / 16.0)
        } else {
            self
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// W14: expand the TOS player's root GeometryReader to the full physical
    /// screen on iOS (including the notch/Dynamic Island side insets and the
    /// home-indicator bottom inset). Before this the safe-area-sized
    /// GeometryReader clipped the fullscreen WKWebView at the bottom safe-area
    /// boundary, cutting off the bottom ~20pt of the video (subtitles) and
    /// leaving black safe-area strips around the player. The watch-page layout
    /// re-applies safe-area padding explicitly so portrait/non-immersive
    /// layouts keep their existing placement; controls get explicit safe-area
    /// offsets in immersive fullscreen. macOS is unchanged (its GeometryReader
    /// safe-area top inset drives titlebar-chrome clearance).
    @ViewBuilder
    func tosRootGeometry() -> some View {
        #if os(iOS)
        self.ignoresSafeArea()
        #else
        self
        #endif
    }
}

// MARK: - TOSPlayerView
//
// YouTube IFrame embed player (macOS + iOS). Renders YouTube's own player
// chrome (controls:1) with a SponsorBlock skip toast overlaid on top.
//
// Dismissal:
//   macOS — Esc key (.onExitCommand). No on-screen button: every placement
//            attempt collided with macOS's OS-level titlebar chrome (traffic
//            lights, sidebar-toggle) which floats above the content view's
//            z-order — SwiftUI layout cannot steer clear of it from inside.
//   iOS   — Back button (top-left). Safe on iOS: full-screen modal has no
//            OS chrome above it. Back → TOSPlayerStateStore.minimize() so
//            audio continues in TOSMiniPlayerView.
//
// Entry path (macOS):
//   MainSidebarView (RootView.swift)
//     └─ store.settings.useTOSPlayerOnMac == true
//          └─ TOSPlayerView(video:api:)
//
// Entry path (iOS):
//   PlayerRouter.open(video:api:)
//     └─ store.useTOSPlayerOnIOS == true (always, by default — no user setting)
//          └─ TOSPlayerStateStore.play(video:api:) → .landscapePlayerCover
//               └─ TOSPlayerView(video:api:)
//
// When the IFrame player returns error 101/150 (embedding disabled) or 100
// (not found), `playerError.isFatal` is true and this view calls `onFallback`
// so the caller can show the standard PlayerView instead.

public struct TOSPlayerView: View {
    public let video: Video
    /// Called when the IFrame player hits a fatal error and we must fall back
    /// to the standard AVPlayer-based PlayerView.
    public var onFallback: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @Environment(SettingsStore.self) private var store
    @Environment(AuthService.self) private var authService
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @Environment(BrowseViewModel.self) private var browseVM
    /// On macOS, the view owns the view model directly (no store — the player
    /// is a full-window overlay that is released when dismissed).
    @State private var vm: TOSPlayerViewModel
    #else
    /// On iOS, the view model is owned by TOSPlayerStateStore so it survives
    /// dismissal to mini-player. The view reads it from the environment.
    /// `tosState.vm` is optional — `stop()` sets it to nil while this view
    /// may still be mounted during a dismiss animation. `body` guards on it
    /// below and passes the unwrapped vm to all helper view-builders, so
    /// there is no force-unwrap anywhere in this file.
    @Environment(TOSPlayerStateStore.self) private var tosState
    /// Drives `watchPageLayout` (watch page below the player in portrait / regular
    /// width split or landscape) and is only compiled on iOS.
    @Environment(\.verticalSizeClass) var verticalSizeClass
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    #endif

    /// Current video for share/watch-page actions: on iOS the vm can be replaced
    /// by swipe navigation while this view stays mounted, so prefer the store's
    /// current video over the initially presented `video`.
    private var currentVideo: Video {
        #if os(iOS)
        tosState.currentVideo ?? video
        #else
        video
        #endif
    }

    /// Drives `commentsOverlay` (see moreButton's Comments row). Plain view state —
    /// mirrors PlayerView.showCommentsSheet, but doesn't need to survive
    /// minimize-to-mini-player like the vm-owned properties above.
    @State private var showCommentsSheet = false
    /// Drives `chaptersOverlay` (see moreButton's Chapters row) — same rationale as
    /// showCommentsSheet above (#10).
    @State private var showChaptersSheet = false
    /// Drives the custom playback-speed editor overlay opened from the speed Menu.
    @State private var showSpeedEditor = false
    /// Drives `TOSStatsOverlay` (S4) — session-only view state, default off,
    /// intentionally not persisted like the surrounding overlays above.
    @State private var showPlaybackStats = false
    /// Drives `SubmitSegmentSheet` (V3-sb-submit, opened from moreButton's
    /// Submit Segment row) — same session-only view-state rationale.
    @State private var showSubmitSegmentSheet = false
    /// Feedback alert for "Report Incorrect Segment" (#67) on either SponsorBlock toast.
    @State private var reportSegmentAlert: DownloadAlertItem?

    /// Dynamic Type-adaptive glyph size for the top-bar icon buttons (UX-06).
    /// Equals 15pt at the default (Large) content size; the pill/circle
    /// backgrounds keep their size via the 44pt transparent hit frames.
    @ScaledMetric(relativeTo: .body) private var topBarGlyphSize: CGFloat =
        DesignTokens.Typography.topBarGlyphBasePointSize

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    #if os(iOS)
    // MARK: - Brightness/volume drag gesture state (#19)
    /// Screen brightness (left half) captured once at the start of a vertical drag,
    /// so the drag adjusts *relative* to where it began rather than jumping to an
    /// absolute value on the first touch. Reset to nil when the drag ends.
    @State private var brightnessDragStart: Float?
    /// Same idea for volume (right half) — captured from AVAudioSession.outputVolume.
    @State private var volumeDragStart: Float?
    /// One-shot request consumed by SystemVolumeControl's hidden MPVolumeView slider.
    @State private var pendingVolume: Float?
    /// Drives GestureAdjustmentHUD — nil hides it. Cleared shortly after the drag ends
    /// rather than immediately, so the final value is visible for a moment.
    @State private var gestureHUD: GestureAdjustmentInfo?
    @State private var hudDismissTask: Task<Void, Never>?
    /// Previous effective rate captured while a hold-for-speed gesture is active.
    @State private var holdSpeedPreviousRate: Double?

    // MARK: - W15 pinch-to-zoom state (iOS)
    //
    // `zoomScale`/`zoomOffset` are the committed zoom applied to the embed
    // via `setVideoZoomJS` (see `pushVideoZoom`). Default 1.0/.zero is the
    // exact W14 state: the JS clears the container transform at scale
    // ≤ `PinchZoomPolicy.zoomThreshold`, so nothing is cropped until the
    // user pinches. All scales/offsets pass through the shared Core
    // `PinchZoomPolicy` (also used by AVPlayer): scale clamped 1...4, pan
    // offset clamped so zoomed edges never pass the viewport edges.
    // Updates are direct state writes with no animation anywhere on this
    // path (pinch, pan and reset alike), so Reduce Motion has nothing to
    // collapse or slow — it is irrelevant to zoom by construction.
    @State private var zoomScale: Double = PinchZoomPolicy.resetScale
    @State private var zoomOffset: CGPoint = .zero
    /// Committed scale captured at pinch start (MagnificationGesture values
    /// are relative to gesture start, so the live scale is base × value).
    @GestureState private var pinchGestureBaseScale: Double?
    /// Committed offset captured at pan start (DragGesture translations are
    /// relative to gesture start, so the live offset is base + translation).
    @GestureState private var pinchGestureBaseOffset: CGPoint?
    #endif

    #if os(iOS)
    /// Controls (back button, speed, more) are hidden on initial load and auto-hide
    /// after `controlsHideDelay` seconds when shown. Video-surface taps toggle
    /// them together with the embedded player controls without changing playback.
    @State private var controlsVisible = false
    @State private var controlsHideTask: Task<Void, Never>? = nil
    private let controlsHideDelay: Double = 4
    /// User-forced landscape, independent of the device's physical rotation lock.
    /// See `tosPlayer.landscapeLockButton`'s doc comment.
    @State private var isLandscapeLocked = false

    // MARK: - Cast state (V5-tos-cast-resolve, iOS)
    //
    // Mirrors PlayerView+TopBar.swift's CastButtonView: the shared
    // controller, gating on `castController.isAvailable`. TOS stores no
    // stream URL, so a tap resolves one on demand (see
    // `resolveCastURL`) and only then presents the device picker — the
    // resolved signed URL is held only until the pick happens.
    @State private var castController = CastController.shared
    @State private var isResolvingCastURL = false
    @State private var resolvedCastMedia: CastPendingMedia?
    @State private var showCastDevices = false

    private func showControls() {
        controlsHideTask?.cancel()
        DesignTokens.Motion.perform(reduceMotion: reduceMotion, animation: .easeInOut(duration: 0.2)) {
            controlsVisible = true
        }
        controlsHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(controlsHideDelay))
            guard !Task.isCancelled else { return }
            DesignTokens.Motion.perform(reduceMotion: reduceMotion, animation: .easeInOut(duration: 0.3)) {
                controlsVisible = false
            }
        }
    }

    // MARK: - Brightness/volume gesture (#19)
    //
    // Left half of the screen adjusts brightness (UIScreen.main.brightness — a
    // direct, app-settable property, no special API needed); right half adjusts
    // system volume (via SystemVolumeControl's hidden MPVolumeView, the only
    // sanctioned mechanism). Both are relative to a value captured once per
    // gesture (brightnessDragStart/volumeDragStart) so a drag adjusts from
    // wherever the value currently is, rather than snapping to an absolute
    // position derived from touch coordinates.
    private func handleVerticalDrag(isLeftHalf: Bool, translationY: CGFloat, viewHeight: CGFloat) {
        let policy = GesturePolicy(settings: store.settings)
        if isLeftHalf {
            let start = brightnessDragStart ?? Float(UIScreen.main.brightness)
            if brightnessDragStart == nil { brightnessDragStart = start }
            let newValue = GestureAdjustmentInfo.adjustedValue(
                start: start, translationY: translationY, viewHeight: viewHeight,
                sensitivityMultiplier: policy.sensitivityMultiplier)
            UIScreen.main.brightness = CGFloat(newValue)
            gestureHUD = GestureAdjustmentInfo(kind: .brightness, value: newValue)
        } else {
            let start = volumeDragStart ?? AVAudioSession.sharedInstance().outputVolume
            if volumeDragStart == nil { volumeDragStart = start }
            let newValue = GestureAdjustmentInfo.adjustedValue(
                start: start, translationY: translationY, viewHeight: viewHeight,
                sensitivityMultiplier: policy.sensitivityMultiplier)
            pendingVolume = newValue
            gestureHUD = GestureAdjustmentInfo(kind: .volume, value: newValue)
        }
        hudDismissTask?.cancel()
    }

    // MARK: - VX-05 double-tap seek & hold-for-speed

    // MARK: - W15 pinch-to-zoom helpers
    //
    // Pushes the committed zoom into the embed page (`setVideoZoomJS` →
    // `window.__tufeinVideoZoom` → `applyVideoFit`). Instant, unanimated.
    private func pushVideoZoom(vm: TOSPlayerViewModel) {
        vm.eval(
            "setVideoZoom(\(zoomScale))",
            TOSPlayerStateDetectionJS.setVideoZoomJS(
                scale: zoomScale, x: Double(zoomOffset.x), y: Double(zoomOffset.y)))
    }

    /// Instant reset to the W14 whole-frame state (scale 1, offset zero).
    /// No-op push when already reset, so video/layout changes at scale 1
    /// stay eval-silent.
    private func resetPinchZoom(vm: TOSPlayerViewModel) {
        let wasZoomed = PinchZoomPolicy.isZoomed(zoomScale) || zoomOffset != .zero
        zoomScale = PinchZoomPolicy.resetScale
        zoomOffset = .zero
        if wasZoomed { pushVideoZoom(vm: vm) }
    }

    /// Pan clamp for a candidate offset at `scale` over a viewport of
    /// `viewportSize` (the geo-derived player frame): zoomed size is the
    /// viewport times the scale, per the shared policy.
    private func clampedPinchOffset(
        _ offset: CGPoint, scale: Double, viewportSize: CGSize
    ) -> CGPoint {
        PinchZoomPolicy.clampOffset(
            offset,
            zoomedSize: CGSize(
                width: viewportSize.width * scale, height: viewportSize.height * scale),
            viewportSize: viewportSize)
    }

    /// Two-finger pinch: live magnification is relative to the scale at
    /// gesture start (captured via GestureState), clamped by the policy on
    /// every sample and pushed to the page immediately (no animation).
    /// Pinching back to ≤ threshold lands on scale 1 with a zero offset —
    /// the JS then clears the transform (exact W14 state).
    private func pinchMagnificationGesture(vm: TOSPlayerViewModel, viewportSize: CGSize) -> some Gesture {
        MagnificationGesture()
            .updating($pinchGestureBaseScale) { _, state, _ in
                if state == nil { state = zoomScale }
            }
            .onChanged { magnification in
                let base = pinchGestureBaseScale ?? zoomScale
                zoomScale = PinchZoomPolicy.clampScale(base * Double(magnification))
                zoomOffset = clampedPinchOffset(zoomOffset, scale: zoomScale, viewportSize: viewportSize)
                pushVideoZoom(vm: vm)
            }
    }

    /// One-finger pan, active only while zoomed (scale > threshold): the
    /// candidate offset is the offset at drag start plus the drag
    /// translation, clamped by the policy. While unzoomed this observes
    /// touches simultaneously and does nothing — YouTube's own controls,
    /// swipe navigation and brightness/volume keep the surface exactly as
    /// before. Attached with `simultaneousGesture` for the same reason.
    private func pinchPanGesture(vm: TOSPlayerViewModel, viewportSize: CGSize) -> some Gesture {
        DragGesture()
            .updating($pinchGestureBaseOffset) { _, state, _ in
                if state == nil { state = zoomOffset }
            }
            .onChanged { value in
                guard PinchZoomPolicy.isZoomed(zoomScale) else { return }
                let base = pinchGestureBaseOffset ?? zoomOffset
                let candidate = CGPoint(
                    x: base.x + value.translation.width,
                    y: base.y + value.translation.height)
                zoomOffset = clampedPinchOffset(candidate, scale: zoomScale, viewportSize: viewportSize)
                pushVideoZoom(vm: vm)
            }
    }

    private func handleDoubleTap(normalizedX: CGFloat, policy: GesturePolicy, vm: TOSPlayerViewModel) {
        // W15 double-tap arbitration: while zoomed, double-tap resets the
        // zoom instead of seeking — the overlay recognizer stays the single
        // double-tap source (no second recognizer races it), and seek is
        // untouched whenever unzoomed. `doubleTapEnabled` at the overlay
        // call site is widened to also fire while zoomed, so the reset works
        // even when double-tap seek is disabled in settings; unzoomed with
        // seek disabled still yields `.none` below (no seek, no reset).
        if PinchZoomPolicy.isZoomed(zoomScale) {
            resetPinchZoom(vm: vm)
            return
        }
        switch policy.doubleTapAction(normalizedX: Double(normalizedX)) {
        case .seekBack:
            let seconds = store.settings.seekBackSeconds
            vm.seekRelative(-Double(seconds))
            showSeekHUD(label: "\u{2190} \(seconds)s", forward: false)
            GestureHaptics.impact(for: policy)
        case .seekForward:
            let seconds = store.settings.seekForwardSeconds
            vm.seekRelative(Double(seconds))
            showSeekHUD(label: "\(seconds)s \u{2192}", forward: true)
            GestureHaptics.impact(for: policy)
        case .toggleAspect, .none:
            break
        }
    }

    private func showSeekHUD(label: String, forward: Bool) {
        gestureHUD = GestureAdjustmentInfo.seek(label: label, forward: forward)
        hudDismissTask?.cancel()
        hudDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            DesignTokens.Motion.perform(reduceMotion: reduceMotion, animation: .easeOut(duration: 0.2)) {
                gestureHUD = nil
            }
        }
    }

    private func handleHoldSpeedStart(policy: GesturePolicy, vm: TOSPlayerViewModel) {
        guard policy.holdForSpeedEnabled, holdSpeedPreviousRate == nil else { return }
        guard vm.playerState == .playing || vm.playerState == .buffering else { return }
        let rate = policy.clampedHoldRate
        holdSpeedPreviousRate = vm.settings.playbackSpeed
        vm.setPlaybackRate(rate)
        gestureHUD = GestureAdjustmentInfo.speed(rate: rate)
        hudDismissTask?.cancel()
        GestureHaptics.impact(for: policy)
        tosViewLog.notice("[gesture] hold-for-speed began rate=\(rate, format: .fixed(precision: 2))×")
    }

    private func handleHoldSpeedEnd(vm: TOSPlayerViewModel) {
        guard let previous = holdSpeedPreviousRate else { return }
        holdSpeedPreviousRate = nil
        vm.setPlaybackRate(previous)
        if gestureHUD?.kind == .speed { gestureHUD = nil }
        tosViewLog.notice("[gesture] hold-for-speed ended — restored rate=\(previous, format: .fixed(precision: 2))×")
    }

    private func endVerticalDrag() {
        brightnessDragStart = nil
        volumeDragStart = nil
        hudDismissTask?.cancel()
        hudDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.6))
            guard !Task.isCancelled else { return }
            DesignTokens.Motion.perform(reduceMotion: reduceMotion, animation: .easeOut(duration: 0.2)) {
                gestureHUD = nil
            }
        }
    }
    #endif

    public init(video: Video, api: InnerTubeAPI, onFallback: @escaping () -> Void = {}) {
        self.video = video
        self.onFallback = onFallback
        #if os(macOS)
        // startTime defaults to 0; saved position is restored asynchronously
        // in .task once the view has appeared (see body below).
        // `api` is threaded through so TOSPlayerViewModel can drive a WatchtimeTracker
        // (history/position-checkpoint parity with the standard PlayerView — see
        // TOSPlayerViewModel.saveProgress()).
        _vm = State(
            initialValue: TOSPlayerViewModel(
                videoId: video.id, title: video.title, channelId: video.channelId, channelTitle: video.channelTitle,
                thumbnailURL: video.thumbnailURL, startTime: 0,
                viewCount: video.viewCount, publishedTimeText: video.publishedTimeText,
                publishedAt: video.publishedAt, videoDescription: video.description, api: api,
                isLiveHint: video.isLive))
        #if os(iOS)
        vm.isLive = video.isLive
        #endif
        #endif
        // On iOS, TOSPlayerStateStore.play(video:api:) already created the vm
        // before presenting this view. Nothing to do here.
    }

    /// W14 layout metrics computed once per GeometryReader pass so the body
    /// expression stays small enough for the SwiftUI type-checker.
    private struct TOSLayoutMetrics {
        let contentPadding: EdgeInsets
        let overlayInsets: EdgeInsets
        let watchPageWidth: CGFloat
        let watchPageActivationHeight: CGFloat?
    }

    #if os(iOS)
    /// Real device safe-area insets from the key window. The root
    /// GeometryReader ignores safe areas (full-bleed video) so its own
    /// `safeAreaInsets` are zero; the window is the single source for
    /// watch-page padding and immersive control/toast placement.
    private var windowSafeInsets: EdgeInsets {
        let insets =
            UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .keyWindow?
            .safeAreaInsets ?? .zero
        return EdgeInsets(
            top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right)
    }
    #endif

    private func makeLayoutMetrics(geo: GeometryProxy, watchPageLayout: Bool) -> TOSLayoutMetrics {
        #if os(iOS)
        let safeInsets = windowSafeInsets
        let contentPadding: EdgeInsets = watchPageLayout ? safeInsets : EdgeInsets()
        let overlayInsets: EdgeInsets = watchPageLayout ? EdgeInsets() : safeInsets
        let watchPageWidth = geo.size.width - safeInsets.leading - safeInsets.trailing
        let activation: CGFloat? =
            watchPageLayout ? safeInsets.top + watchPageWidth * 9.0 / 16.0 : nil
        #else
        let safeInsets = geo.safeAreaInsets
        let contentPadding = EdgeInsets()
        let overlayInsets = EdgeInsets()
        let watchPageWidth = geo.size.width
        let activation: CGFloat? = nil
        #endif
        let metrics = TOSLayoutMetrics(
            contentPadding: contentPadding, overlayInsets: overlayInsets,
            watchPageWidth: watchPageWidth, watchPageActivationHeight: activation)
        return metrics
    }

    public var body: some View {
        // W14: on iOS the root GeometryReader now ignores safe areas (via
        // `tosRootGeometry()`) so the full-screen TOS player/WKWebView covers
        // the entire physical screen — including the notch side insets and the
        // home-indicator bottom inset that previously clipped the bottom of the
        // video (subtitles) and left black safe-area strips. Real safe-area
        // insets are read from the key window in `makeLayoutMetrics`: watch-page
        // layout re-pads the column explicitly, and immersive fullscreen offsets
        // controls/toasts/stats by those insets. macOS keeps its GeometryReader
        // safe-area top inset for titlebar-chrome clearance.
        //
        // Why this matters here specifically: TOSPlayerView is presented as a
        // full-window ZStack overlay *inside* RootView's content view (see
        // RootView.body — `if let video = browseVM.deepLinkedVideo { TOSPlayerView(...) }`),
        // sitting alongside (not replacing) the NavigationSplitView. macOS draws the
        // window's titlebar/toolbar (traffic lights, sidebar toggle, back chevron,
        // "SmartTube" title) as OS-level chrome ABOVE the content view's z-order —
        // no amount of SwiftUI overlay/zIndex/.ignoresSafeArea() can cover it, because
        // it isn't part of the content view's layer at all. `safeAreaInsets.top` is
        // exactly the height SwiftUI reserves to avoid drawing under that chrome, so
        // anchoring topRightControls below it (instead of a flat offset that lands
        // those controls under/behind the sidebar-toggle and back-chevron controls)
        // keeps them clear of it.
        //
        // On iOS, `tosState.vm` can become nil (TOSPlayerStateStore.stop()) while
        // this view is still mounted during a dismiss-animation. Guard here and
        // render a black placeholder in that case — avoids a force-unwrap crash
        // (Crashlytics #259) in the AX-label overlay and everywhere else below.
        //
        // NOTE: there is intentionally NO on-screen back/close button here anymore —
        // every attempt at one (an "X" close button, then a back-chevron button)
        // ended up rendered in/near the OS-level titlebar chrome (traffic lights,
        // sidebar toggle) — the "strange position" complaint that kept resurfacing
        // no matter how the anchoring math was tuned, because that chrome floats
        // above the content view's z-order and isn't something SwiftUI layout can
        // reliably steer clear of from inside this view. Esc (.onExitCommand below)
        // is the dismissal path now — see its doc comment.
        #if os(iOS)
        guard let vm = tosState.vm else {
            return AnyView(DesignTokens.Overlay.mediaScrim(opacity: 1).ignoresSafeArea())
        }
        #endif
        return AnyView(
            GeometryReader { geo in
                let watchPageLayout: Bool = {
                    #if os(iOS)
                    // Portrait on iPhone/iPad, plus regular-width iPad landscape/split
                    // where the watch page uses its two-column layout. iPhone landscape
                    // (verticalSizeClass == .compact) keeps the immersive full-screen player.
                    guard verticalSizeClass != .compact else { return false }
                    return geo.size.width <= geo.size.height || horizontalSizeClass == .regular
                    #else
                    false
                    #endif
                }()
                let gesturePolicy = GesturePolicy(settings: store.settings)
                let metrics = makeLayoutMetrics(geo: geo, watchPageLayout: watchPageLayout)
                let contentPadding = metrics.contentPadding
                let overlayInsets = metrics.overlayInsets
                let watchPageActivationHeight = metrics.watchPageActivationHeight
                #if os(iOS)
                // W15 pinch viewport: the geo-derived player frame (full geo
                // size in immersive fullscreen; the 16:9 strip above the
                // watch page in portrait). Pan clamping multiplies this by
                // the live scale (see `clampedPinchOffset`).
                let playerViewportSize: CGSize =
                    watchPageLayout
                    ? CGSize(
                        width: metrics.watchPageWidth,
                        height: metrics.watchPageWidth * 9.0 / 16.0)
                    : geo.size
                #endif
                VStack(spacing: 0) {
                    ZStack(alignment: .topLeading) {
                        // Full-bleed black background. `.ignoresSafeArea()` is applied to
                        // this layer (and to the WKWebView layer below) individually —
                        // NOT to the GeometryReader itself — so `geo.safeAreaInsets`
                        // continues to report the real device insets (status bar /
                        // Dynamic Island / home indicator), and non-ignoring children
                        // below (topRightControls, backButton, sponsorToast) are laid
                        // out with their origin already past that inset. topRightControls
                        // additionally adds `geo.safeAreaInsets.top` to clear macOS's
                        // titlebar chrome (see backButton's doc comment for why iOS must
                        // NOT do the same). (Mirrors the working pattern in
                        // PlayerView+Lifecycle.swift's playerContentView.)
                        DesignTokens.Overlay.mediaScrim(opacity: 1).ignoresSafeArea()

                        // MARK: Ambient backdrop (V2)
                        // Blurred, oversaturated static thumbnail glow behind the
                        // WKWebView, above the black page background. Rendered only
                        // when the current video has a thumbnail (vm.displayThumbnailURL
                        // follows swipe-owned vm replacement on iOS). Layout-neutral
                        // by construction — see AmbientBackdropView: overlay content
                        // only, no GeometryReader / ignoresSafeArea, so
                        // geo.safeAreaInsets, playerSizing, and the W6/W7 swipe-down
                        // activation metrics above are untouched — and it never
                        // intercepts touches or appears in Accessibility.
                        if let ambientThumbnailURL = vm.displayThumbnailURL {
                            AmbientBackdropView(thumbnailURL: ambientThumbnailURL)
                        }

                        // MARK: WKWebView layer
                        // Defer the IFrame load until the WKWebView is actually in a visible
                        // window. The cover-present animation that brings the TOS player onto
                        // screen (triggered by the --uitesting-deeplink-video arg) sets the
                        // WKWebView's document.hidden=true while it animates in. YouTube's
                        // player-config check has a 5s server-side timeout; if the page is
                        // still hidden when the check runs, it times out → error 153 every
                        // time. Waiting for the window-ready callback ensures the IFrame loads
                        // against a visible page.
                        #if os(iOS)
                        YouTubeWebPlayerView(
                            webView: vm.webView,
                            isPictureInPictureActive: { vm.isPictureInPictureActive },
                            onWindowReady: { [weak vm = vm] in
                                vm?.startIfNeededWhenWindowReady()
                            }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        #else
                        YouTubeWebPlayerView(
                            webView: vm.webView,
                            onWindowReady: { [weak vm = vm] in
                                vm?.startIfNeededWhenWindowReady()
                            }
                        )
                        .ignoresSafeArea()
                        #endif

                        #if os(iOS)
                        // Keep WebKit visible for YouTube's player checks, but cover its
                        // white startup paints with a video-appropriate background.
                        if !vm.isReady {
                            DesignTokens.Overlay.mediaScrim(opacity: 1)
                                .ignoresSafeArea()
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                        #endif

                        #if os(macOS)
                        // MARK: Top-right control cluster — more menu (like/dislike, sleep
                        // timer, share) + playback speed picker. See topRightControls for why
                        // these are native Menus rather than ports of the standard player's
                        // custom overlay views. On iOS both live in the back-button row
                        // instead (see backButton()) — there's no on-screen back button here
                        // to anchor them to on macOS.
                        if InterfaceClutterPolicy.showsPlayerTopControls(settings: store.settings) {
                            topRightControls(topInset: geo.safeAreaInsets.top, vm: vm)
                        }
                        #endif

                        #if os(iOS)
                        // MARK: Swipe-left/right navigation overlay (iOS only)
                        // Mirrors PlayerSwipeGestureOverlay's left/right behaviour for the
                        // AVPlayer pipeline. Restricted to the top portion of the screen so
                        // YouTube's own bottom scrubber/control-bar drags are unaffected.
                        TOSSwipeNavigationOverlay(
                            onSwipeLeft: { vm.playNext() },
                            onSwipeRight: { vm.playPrevious() },
                            onVerticalDragChanged: { isLeftHalf, translationY, viewHeight in
                                handleVerticalDrag(
                                    isLeftHalf: isLeftHalf, translationY: translationY, viewHeight: viewHeight)
                            },
                            onVerticalDragEnded: {
                                endVerticalDrag()
                            },
                            onEdgeSwipeExit: {
                                // #328: distinct from the back button's minimize() — this
                                // matches the mini-player's ✕ (tosState.stop()), fully
                                // ending playback rather than continuing it in the background.
                                tosState.stop()
                            },
                            onDoubleTap: { normalizedX in
                                handleDoubleTap(normalizedX: normalizedX, policy: gesturePolicy, vm: vm)
                            },
                            onLongPressStart: {
                                handleHoldSpeedStart(policy: gesturePolicy, vm: vm)
                            },
                            onLongPressEnd: {
                                handleHoldSpeedEnd(vm: vm)
                            },
                            // W15: also fire while zoomed so double-tap can
                            // reset the zoom even when double-tap seek is
                            // disabled (arbitration in `handleDoubleTap`).
                            doubleTapEnabled: gesturePolicy.doubleTapSeekEnabled
                                || PinchZoomPolicy.isZoomed(zoomScale),
                            longPressEnabled: gesturePolicy.holdForSpeedEnabled,
                            edgeZoneFraction: CGFloat(gesturePolicy.clampedEdgeZoneFraction),
                            swipeThreshold: CGFloat(gesturePolicy.swipeThreshold),
                            verticalActivationHeight: watchPageActivationHeight
                        )
                        .ignoresSafeArea()
                        .accessibilityHidden(true)

                        // MARK: Brightness/volume/seek/speed gesture HUD (#19, VX-05)
                        if let gestureHUD {
                            GestureAdjustmentHUD(info: gestureHUD, style: store.settings.gestureHUDStyle)
                                .transition(.opacity)
                        }

                        // MARK: Hidden system-volume control (#19) — see SystemVolumeControl's
                        // doc comment for why this indirection through a real MPVolumeView is
                        // the only way to change the device's volume from an app.
                        SystemVolumeControl(pendingVolume: $pendingVolume)
                            .frame(width: 0, height: 0)
                            .accessibilityHidden(true)

                        // MARK: Back button (iOS only)
                        // Safe here — full-screen modal has no OS chrome above it. Tapping
                        // minimizes to the mini-player so audio continues (unlike macOS where
                        // Esc fully dismisses). A small fixed padding is enough to clear the
                        // status bar — see backButton's doc comment for why `topInset` must
                        // NOT be added here too.
                        if InterfaceClutterPolicy.showsPlayerTopControls(settings: store.settings) {
                            backButton(vm: vm)
                                .padding(.top, overlayInsets.top)
                                .padding(.leading, overlayInsets.leading)
                                .padding(.trailing, overlayInsets.trailing)
                                .opacity(controlsVisible ? 1 : 0)
                                .allowsHitTesting(controlsVisible)
                        }
                        #endif

                        // MARK: SponsorBlock skip toast (bottom-left)
                        if InterfaceClutterPolicy.showsSponsorToasts(settings: store.settings),
                            let seg = vm.currentToastSegment
                        {
                            sponsorToast(for: seg, vm: vm)
                                .padding(.leading, overlayInsets.leading)
                                .padding(.bottom, overlayInsets.bottom)
                        }

                        // MARK: SponsorBlock undo-auto-skip toast (#20)
                        if InterfaceClutterPolicy.showsSponsorToasts(settings: store.settings),
                            let seg = vm.recentAutoSkip
                        {
                            undoAutoSkipToast(for: seg, vm: vm)
                                .padding(.leading, overlayInsets.leading)
                                .padding(.bottom, overlayInsets.bottom)
                        }

                        // MARK: End-screen cards (YT-04) — dismissible native overlay
                        // near the end of VOD playback. Gated to contexts with a
                        // next-video callback (iOS via TOSPlayerStateStore).
                        if vm.onPlayNext != nil {
                            TOSEndCardOverlay(vm: vm) { card in
                                vm.playEndCard(card)
                            }
                        }

                        // MARK: Comments overlay (triggered from moreButton)
                        if showCommentsSheet {
                            commentsOverlay(vm: vm)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                                .animation(
                                    DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeOut(duration: 0.2)),
                                    value: showCommentsSheet)
                        }

                        // MARK: Chapters overlay (triggered from moreButton)
                        if showChaptersSheet {
                            chaptersOverlay(vm: vm)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                                .animation(
                                    DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeOut(duration: 0.2)),
                                    value: showChaptersSheet)
                        }

                        // MARK: Custom speed editor (VX-06, opened from speed menu)
                        if showSpeedEditor {
                            TOSSpeedEditorOverlay(vm: vm) { showSpeedEditor = false }
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                                .animation(
                                    DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeOut(duration: 0.2)),
                                    value: showSpeedEditor)
                        }

                        // MARK: Playback stats overlay (S4, toggled from more menu)
                        if showPlaybackStats {
                            TOSStatsOverlay(vm: vm)
                                .padding(.leading, overlayInsets.leading)
                                .padding(.top, overlayInsets.top)
                                .transition(.opacity)
                                .animation(
                                    DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeOut(duration: 0.2)),
                                    value: showPlaybackStats)
                        }

                        // MARK: Submit SponsorBlock segment sheet (V3-sb-submit, from more menu)
                        if showSubmitSegmentSheet {
                            SubmitSegmentSheet(
                                videoID: vm.videoId,
                                durationProvider: { vm.duration },
                                currentTimeProvider: { vm.currentTime },
                                minSegmentDuration: store.settings.sponsorBlockMinSegmentDuration,
                                onDismiss: { showSubmitSegmentSheet = false }
                            )
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                            .animation(
                                DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeOut(duration: 0.2)),
                                value: showSubmitSegmentSheet)
                        }

                        // MARK: Fatal error banner (local surface; RootView owns fallback routing)
                        if let error = vm.playerError, let message = error.fatalMessage {
                            fatalErrorBanner(message: message)
                        }
                    }
                    #if os(iOS)
                    // W15 pinch/pan on the player surface only (this ZStack,
                    // not the watch-page column below it). Simultaneous, so
                    // touches are never stolen from the WKWebView: the pan
                    // is inert while unzoomed, and the pinch is two-finger.
                    // Instant updates, no animation (see the zoom state
                    // comment) — Reduce Motion is irrelevant here.
                    // W16 regression fix: the gestures attach INSIDE
                    // `playerSizing`/`.id(watchPageLayout)` (innermost), not after
                    // them. Attached after `.id(...)` (W15), SwiftUI kept the
                    // representable host at the portrait 402x226 size after rotating
                    // to landscape — the video shrank into the top-left corner with
                    // black bars (user report IMG_0564, reproduced in simulator;
                    // verified fixed with gestures innermost, pinch still active).
                    .simultaneousGesture(pinchMagnificationGesture(vm: vm, viewportSize: playerViewportSize))
                    .simultaneousGesture(pinchPanGesture(vm: vm, viewportSize: playerViewportSize))
                    #endif
                    .playerSizing(watchPage: watchPageLayout, watchPageWidth: metrics.watchPageWidth)
                    // W14: the root GeometryReader ignores safe areas; without an
                    // identity change on rotation SwiftUI keeps the UIKit representable
                    // host laid out at the old portrait/safe-area size (observed on
                    // simulator: 402x226 host inside an 874x402 window). Keying the
                    // player subtree to the layout kind forces a fresh full-bleed host
                    // on portrait ↔ landscape transitions; the WKWebView itself is
                    // owned by the view model and is re-attached by updateUIView.
                    .id(watchPageLayout)
                    #if os(iOS)
                    if watchPageLayout {
                        TOSWatchPageView(video: currentVideo)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(.opacity)
                    }
                    #endif
                }
                .padding(contentPadding)
                .animation(
                    DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeInOut(duration: 0.28)),
                    value: watchPageLayout
                )
                #if os(iOS)
                // W15: rotation/layout-kind change drops any pinch zoom back
                // to the W14 whole-frame state (the clamped offset/scale were
                // computed for the old viewport). Attached to this stable
                // column (the player ZStack's `.id(watchPageLayout)` remount
                // would swallow an onChange placed on the ZStack itself).
                .onChange(of: watchPageLayout) { _, _ in
                    resetPinchZoom(vm: vm)
                }
                // W7 swipe-down → mini-player: attached to the whole column (player +
                // watch page) so both layouts follow one transform. The modifier is
                // simultaneous and claims only clear downward drags starting in the
                // middle band above the player bottom (activationHeight = player frame
                // on the watch page; nil = bottom 25% excluded fullscreen), so the
                // WKWebView scrubber (bottom), brightness/volume (outer edges), swipe-nav
                // (horizontal) and watch-page scrolling (below the player) keep priority.
                // Sheets opened over the player keep their own drags. Release past
                // threshold tries the PiP pop-up first (W8,
                // vm.startPictureInPicturePopup()); W9 then minimizes (same
                // minimize() as the back button, audio continues) and navigates
                // Home exactly once on BOTH the popup and fallback paths, with
                // one [pip] outcome log line naming the path taken.
                .swipeDownToMini(
                    // W15: swipe-down is disabled while zoomed (scale >
                    // `PinchZoomPolicy.zoomThreshold`, i.e. zoomScale > 1.001)
                    // so a pan drag can never feel like a dismiss.
                    enabled: tosState.presentation == .fullScreen
                        && !showCommentsSheet && !showChaptersSheet && !showSpeedEditor && !showPlaybackStats
                        && !showSubmitSegmentSheet
                        && !PinchZoomPolicy.isZoomed(zoomScale),
                    activationHeight: watchPageActivationHeight,
                    edgeZoneFraction: CGFloat(gesturePolicy.clampedEdgeZoneFraction),
                    onMinimize: {
                        // W9 (order pinned by TOSPopupHomeReducer): this closure
                        // only fires on a granted release (the modifier springs
                        // back under threshold without calling it), so dismiss
                        // intent is true by construction. 1) Try the pop-up.
                        // 2) Minimize so the underlying tabs are reachable (the
                        // mini layer already refuses to steal the web view back
                        // while PiP owns it). 3) Navigate Home exactly once via
                        // the existing section route — the exact payload
                        // AppEntry.handleOpenURL `.section` posts ("section":
                        // SectionType raw value; RootView selects the Home tab,
                        // HomeView picks its own section). Direct post for now;
                        // the shared PopupHomeNavigator dedupe is a follow-up.
                        // Async failedToStart after a synchronous popup success
                        // does NOT navigate again: the AVKit delegate restores
                        // the web view inline and clears PiP state, leaving this
                        // minimize+Home landing (the fallback outcome) in place.
                        let popupStarted = tosState.vm?.startPictureInPicturePopup() ?? false
                        let outcome = TOSPopupHomeReducer.outcome(
                            hasDismissIntent: true, popupStarted: popupStarted)
                        if let path = outcome.path {
                            tosViewLog.notice(
                                "[pip] swipe-down path=\(path.logLabel, privacy: .public) — minimize to mini-player, navigating Home"
                            )
                        }
                        for action in outcome.actions {
                            switch action {
                            case .minimize:
                                tosState.minimize()
                            case .goHome:
                                // Shared deduped helper (W9-popup-nav-helper):
                                // posts the identical section route at most
                                // once per release window across both players.
                                PopupHomeNavigator.shared.goHome(source: .tos)
                            }
                        }
                    }
                )
                #endif
            }
            .tosRootGeometry()
            // Invisible AX label exposing player state for UI tests.
            // Mirrors player.titleLabel / player.probeStreamResult on PlayerView.
            // foregroundColor(.clear) keeps the text in the AX tree with a readable
            // label while being visually transparent. opacity(0/0.001) and frame(1,1)
            // both cause macOS 26 AX to return an empty label.
            .overlay(alignment: .topTrailing) {
                Text(
                    vm.playerState == .playing || vm.playerState == .buffering
                        ? "playing"
                        : vm.playerState == .paused
                            ? "paused"
                            : vm.playerState == .ended ? "ended" : "unstarted"
                )
                .foregroundColor(.clear)  // visually invisible; AX still reads text
                .font(DesignTokens.Typography.caption2)
                .allowsHitTesting(false)
                .accessibilityIdentifier(AccessibilityID.TOSPlayer.stateLabel)
                .accessibilityHidden(false)
            }
            .onAppear {
                vm.updateSettings(store.settings)
                applyVideoFit(vm: vm)
                // #51/#78: without this, WatchtimeTracker's pings carry no auth
                // header even for signed-in users, so playback through the TOS
                // player (the iOS default since 4.6) never registers in YouTube's
                // watch history — same root cause already fixed for PlaybackViewModel
                // in PlayerView+Lifecycle.swift, never ported to TOS.
                let accessToken = authService.accessToken
                let sapisid = authService.sapisid
                Task { @MainActor in
                    await vm.prepareAuthentication(token: accessToken, sapisid: sapisid)
                    vm.startIfNeeded()
                }
                // The IFrame load is deferred to YouTubeWebPlayerView's window-ready
                // callback (see UIViewRepresentable Coordinator in this file), which
                // fires once the WKWebView is in a key window after the cover-present
                // animation has finished. Calling startIfNeededWhenWindowReady from
                // a Task @MainActor here was unreliable — the Task was being
                // cancelled by SwiftUI's re-render cycle before the sleep
                // completed. The window callback uses DispatchQueue.main.asyncAfter
                // inside the view model, which isn't subject to view-lifecycle
                // cancellation. startIfNeeded() (without "WhenWindowReady") is a
                // no-op fallback kept for safety in case the callback is missed.
                #if os(iOS)
                // Show controls briefly on first appear so the back button is tappable
                // without the user having to tap the player area first. The 4s auto-hide
                // in showControls() then fades them out. Subsequent reveals happen via
                // the embedded player's surface-tap message or on videoId change.
                showControls()
                UIDevice.current.beginGeneratingDeviceOrientationNotifications()
                let physicallyLandscape = UIDevice.current.orientation.isLandscape
                OrientationManager.shared.playerIsActive =
                    isLandscapeLocked || store.settings.landscapeAlwaysPlay || physicallyLandscape
                #endif
            }
            // VX-06 / PL-04 / W2: propagate live settings changes into the TOS view
            // model without re-opening the player. The embedded IFrame controls
            // quality, audio tracks and captions itself, so audio/caption/caption-style
            // hooks only keep vm.settings current (they are intentionally not claimed
            // as playback features for TOS). Speed, DeArrow display, SponsorBlock
            // decisions, loop/queue/autoplay policy, PiP/background flags and history
            // policy are honored by the TOS pipeline.
            .onChange(of: store.settings.audioOnlyMode) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.preferredAudioLanguage) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.preferredCaptionLanguage) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.captionStyle) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.playbackSpeed) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.channelPlaybackSpeeds) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.customPlaybackSpeeds) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.sleepTimerFadeOutEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.incognitoModeEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.historyState) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.hidePlayerTopControls) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.hideSponsorToasts) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.pipEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.backgroundPlaybackEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.loopEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.autoplayEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.shuffleEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.queueShuffleEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.queueRepeatMode) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.sponsorBlockEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.sponsorBlockActions) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.sponsorBlockMinSegmentDuration) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.sponsorBlockExcludedChannels) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.preferredQuality) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.rememberQualityPerChannel) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.channelPreferredQualities) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.deArrowEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.keepScreenOnEnabled) { _, _ in vm.updateSettings(store.settings) }
            .onChange(of: store.settings.videoFitMode) { _, _ in
                vm.updateSettings(store.settings)
                applyVideoFit(vm: vm)
            }
            // Pause the embedded <video> element when this view leaves the hierarchy.
            //
            // On macOS: fires on Esc or fallback — always pause + checkpoint.
            //
            // On iOS: fires both on minimize (→ mini-player, audio SHOULD continue)
            // and on full stop (TOSPlayerStateStore.stop() was called). We only pause
            // when the store says we're fully stopped (.hidden); TOSPlayerStateStore
            // .minimize() intentionally does NOT pause so audio keeps playing.
            // TOSPlayerStateStore.stop() calls vm.pause() itself before releasing the vm.
            //
            // saveProgress() mirrors the standard PlayerView's vm.suspend()/vm.stop() —
            // both of which checkpoint the watch position from the same onDisappear hook
            // (see PlayerView+Lifecycle.swift). Without it, closing a TOS-played video
            // silently lost the watch position (resume-from-last-position and "continue
            // watching"/history never worked for TOS sessions — see WatchtimeTracker).
            .onDisappear {
                #if os(iOS)
                controlsHideTask?.cancel()
                UIDevice.current.endGeneratingDeviceOrientationNotifications()
                OrientationManager.shared.playerIsActive = false
                // On iOS, only pause when fully stopped — not when minimizing to mini-player.
                // TOSPlayerStateStore.stop() already calls vm.pause() + vm.saveProgress()
                // before releasing the vm, so we only log here in that case.
                guard tosState.presentation == .hidden else {
                    tosViewLog.notice(
                        "[TOSPlayerView] onDisappear — minimizing to mini-player, audio continues (videoId=\(self.video.id, privacy: .public))"
                    )
                    return
                }
                vm.cancel()
                tosViewLog.notice(
                    "[TOSPlayerView] onDisappear — fully stopped (videoId=\(self.video.id, privacy: .public)) — stop() already paused & checkpointed"
                )
                #else
                tosViewLog.notice(
                    "[TOSPlayerView] onDisappear — videoId=\(self.video.id, privacy: .public) playerState=\(String(describing: vm.playerState), privacy: .public) currentTime=\(vm.currentTime, format: .fixed(precision: 1))s — pausing & checkpointing"
                )
                vm.pause()
                vm.saveProgress()
                #endif
            }
            #if os(macOS)
            // W11 integrator wiring: the macOS-owned VM (created directly by
            // MainSidebarView, not via TOSPlayerStateStore) gets its
            // onPlayNext here so ⌥⌘↓ Next (and queue/suggestion advance)
            // routes through browseVM.deepLinkedVideo. RootView recreates
            // this view per video via `.id(video.id)`, so wiring on appear
            // covers every VM. Previous stays limited: hasPrevious is only
            // set by the iOS state store's history, so it no-ops on macOS.
            .onAppear {
                let currentBrowseVM = browseVM
                vm.onPlayNext = { next in
                    currentBrowseVM.deepLinkedVideo = next
                }
            }
            // Esc key closes the player. This is the ONLY dismissal path on macOS — every
            // on-screen back/close button tried so far ("X", then a back-chevron)
            // ended up rendered on/near the OS-level titlebar chrome (traffic lights,
            // sidebar toggle, native back chevron) no matter how its position was
            // anchored, because that chrome floats above the content view's z-order —
            // SwiftUI layout from inside this view simply can't steer reliably clear
            // of it. TOSPlayerView is presented as a conditional full-window overlay
            // (RootView: `if let video = browseVM.deepLinkedVideo`), not pushed onto a
            // NavigationStack, so the window's own titlebar "Back" chevron belongs to
            // the browse content underneath and does not affect this overlay at all —
            // Esc is genuinely the only way in.
            .onExitCommand {
                browseVM.deepLinkedVideo = nil
                dismiss()
            }
            // W11: AppEntry's Playback menu/keyboard commands
            // (MacPlaybackCommands) reach this player only while it is
            // mounted; with no player on screen the posts are no-ops,
            // which is why the menu items stay always-enabled. Toggle
            // mirrors PlayerRemote's TOS branch (playing → pause, else
            // play); seek goes through seekRelative(_:), whose
            // LiveSeekPolicy clamp is the same one the double-tap seek
            // uses. Play/pause and seek fully work here.
            //
            // Next/previous limitation (documented follow-up): playNext()/
            // playPrevious() forward the resolved video through
            // vm.onPlayNext/onPlayPrevious, which only
            // TOSPlayerStateStore wires (iOS). On macOS MainSidebarView
            // creates this view directly and never sets either callback,
            // so next/previous currently no-op here (except the queue
            // replay-current branch inside playNext). Missing seam: wire
            // vm.onPlayNext = { browseVM.deepLinkedVideo = $0 } (and a
            // previous-history equivalent) for the macOS-owned vm, plus a
            // view-identity reset (`.id(video.id)` at the RootView call
            // site) so @State vm is recreated for the new video instead
            // of keeping the old one — then these receivers work as-is.
            .onReceive(NotificationCenter.default.publisher(for: .macPlaybackToggle)) { _ in
                tosViewLog.notice("[macOS-commands] togglePlayPause playerState=\(String(describing: vm.playerState))")
                if vm.playerState == .playing {
                    vm.pause()
                } else {
                    vm.play()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .macPlaybackSeekForward)) { _ in
                tosViewLog.notice("[macOS-commands] seekForward +\(MacPlaybackCommands.seekInterval)s")
                vm.seekRelative(MacPlaybackCommands.seekInterval)
            }
            .onReceive(NotificationCenter.default.publisher(for: .macPlaybackSeekBackward)) { _ in
                tosViewLog.notice("[macOS-commands] seekBackward -\(MacPlaybackCommands.seekInterval)s")
                vm.seekRelative(-MacPlaybackCommands.seekInterval)
            }
            .onReceive(NotificationCenter.default.publisher(for: .macPlaybackNext)) { _ in
                tosViewLog.notice("[macOS-commands] playNext hasNext=\(vm.hasNext) onPlayNext=\(vm.onPlayNext != nil)")
                if vm.hasNext { vm.playNext() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .macPlaybackPrevious)) { _ in
                tosViewLog.notice(
                    "[macOS-commands] playPrevious hasPrevious=\(vm.hasPrevious) onPlayPrevious=\(vm.onPlayPrevious != nil)"
                )
                vm.playPrevious()
            }
            #endif
            // Restore saved watch position asynchronously.
            // We seek once the player reports .playing or .paused (i.e. after onReady fires)
            // so the IFrame API is ready to accept seekTo() calls.
            .task(id: vm.videoId) { await restoreSavedPosition(vm: vm) }
            // Watch for fatal IFrame errors → fall back to standard player.
            // Do NOT clear deepLinkedVideo here — RootView uses tosPlayerFallbackVideoId
            // (set by onFallback()) to switch from TOSPlayerView to PlayerView while
            // keeping deepLinkedVideo set so the standard player can open the same video.
            // W13: "ready" is the first moment vm.eval targets the embed
            // iframe (WebBridge captures embedFrameInfo before setting
            // isReady), so (re)push the persisted Video Fit mode then — this
            // also covers a fresh vm after swipe navigation. Pre-ready
            // pushes (onAppear/toggle) harmlessly no-op in the wrapper
            // frame and are corrected here.
            .onChange(of: vm.isReady) { _, ready in
                guard ready else { return }
                applyVideoFit(vm: vm)
                // W15: a pinch that landed before the embed was ready pushed
                // its zoom into the wrapper frame; re-push it into the real
                // embed now that `vm.eval` targets it. Unzoomed needs
                // nothing (undefined zoom global = W14 scale 1).
                #if os(iOS)
                if PinchZoomPolicy.isZoomed(zoomScale) { pushVideoZoom(vm: vm) }
                #endif
            }
            .onChange(of: vm.playerError) { _, error in
                guard let error else { return }
                tosViewLog.notice("[TOSPlayerView] playerError=\(String(describing: error)) isFatal=\(error.isFatal)")
                guard error.isFatal else { return }
                tosViewLog.notice("[TOSPlayerView] ⚠️ fatal error — triggering fallback to standard player")
                onFallback()
            }
            #if os(iOS)
            .onChange(of: vm.surfaceTapRevision) { _, _ in
                if vm.surfaceTapControlsVisible {
                    showControls()
                } else {
                    controlsHideTask?.cancel()
                    DesignTokens.Motion.perform(reduceMotion: reduceMotion, animation: .easeInOut(duration: 0.2)) {
                        controlsVisible = false
                    }
                }
            }
            // Show controls briefly whenever a new video loads via swipe navigation
            // (tosState.vm is replaced by TOSPlayerStateStore.play). Without this the
            // controls stay hidden if the user swiped while they were already hidden.
            // W15: a new video also resets any pinch zoom to the W14 state.
            .onChange(of: vm.videoId) { _, _ in
                showControls()
                resetPinchZoom(vm: vm)
            }
            // Keep landscape advertised to UIKit in sync with physical rotation, the
            // shared "Landscape Always Play" setting, and the lock button — mirrors
            // PlayerView+Lifecycle.swift's identical orientation-sync modifiers.
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
                let orientation = UIDevice.current.orientation
                guard orientation.isValidInterfaceOrientation else { return }
                OrientationManager.shared.playerIsActive =
                    isLandscapeLocked || store.settings.landscapeAlwaysPlay || orientation.isLandscape
            }
            .onChange(of: store.settings.landscapeAlwaysPlay) { _, alwaysLandscape in
                OrientationManager.shared.playerIsActive = isLandscapeLocked || alwaysLandscape
            }
            .onChange(of: isLandscapeLocked) { _, isLocked in
                OrientationManager.shared.playerIsActive = isLocked || store.settings.landscapeAlwaysPlay
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                vm.handleForeground()
            }
            #endif
            .alert(item: $reportSegmentAlert) { item in
                Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("OK")))
            }
        )
    }

    #if os(iOS)
    // MARK: - Back button (iOS only)
    //
    // Calls tosState.minimize() so audio continues in TOSMiniPlayerView —
    // unlike macOS's Esc which fully stops.
    //
    // Positioning: this view is placed inside the GeometryReader/ZStack in
    // `body`, which does NOT call `.ignoresSafeArea()` on itself — only the
    // full-bleed background and WKWebView layers opt out individually. That
    // means SwiftUI already constrains this view's layout to the safe area:
    // its origin (0,0) starts AT the safe-area boundary (i.e. just below the
    // status bar / Dynamic Island), with the inset amount reported separately
    // via `geo.safeAreaInsets`. A plain `.padding(.top, 8)` therefore lands
    // 8pt below the status bar — adding `geo.safeAreaInsets.top` on top of
    // that (as a previous version of this code did) double-counts the inset
    // and pushes the button ~60pt further down than intended, into the row
    // where the IFrame player's own channel-info overlay sits — which is the
    // "back button is too low and doesn't work" regression reported on-device.
    private func backButton(vm: TOSPlayerViewModel) -> some View {
        VStack {
            // Back stays top-left; speed/more/lock sit together on the right after a
            // Spacer so they clear YouTube's own top-left title and stay compact
            // enough not to crowd the IFrame's native top-right icons.
            HStack(spacing: 8) {
                Button {
                    tosState.minimize()
                } label: {
                    Image(systemName: AppSymbol.chevronLeft)
                        .font(DesignTokens.Typography.glyph(size: topBarGlyphSize, weight: .semibold))
                        .foregroundStyle(DesignTokens.Overlay.onMediaText)
                        .padding(8)
                        .background(.ultraThinMaterial, in: Circle())
                        .frame(
                            width: DesignTokens.Layout.minTapTarget,
                            height: DesignTokens.Layout.minTapTarget
                        )
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier(AccessibilityID.TOSPlayer.backButton)
                .accessibilityLabel("Back")

                Spacer()

                // Playback speed pill + more menu — placed here (rather than top-right)
                // so they don't overlap the IFrame's own video-title/channel row, which
                // sits just below the top-right corner.
                speedButton(vm: vm)
                moreButton(vm: vm)

                // Picture-in-Picture toggle — enters/exits the system PiP window.
                // Auto-PiP also starts when leaving the app (TOSPlayerStateStore);
                // this button makes PiP reachable without backgrounding first.
                if store.settings.pipEnabled {
                    Button {
                        vm.togglePictureInPicture()
                    } label: {
                        Image(systemName: vm.isPictureInPictureActive ? AppSymbol.pipExit : AppSymbol.pipEnter)
                            .font(DesignTokens.Typography.glyph(size: topBarGlyphSize, weight: .semibold))
                            .foregroundStyle(DesignTokens.Overlay.onMediaText)
                            .padding(8)
                            .background(.ultraThinMaterial, in: Circle())
                            .frame(
                                width: DesignTokens.Layout.minTapTarget,
                                height: DesignTokens.Layout.minTapTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier(AccessibilityID.TOSPlayer.pipButton)
                    .accessibilityLabel(
                        vm.isPictureInPictureActive ? Text("Exit Picture in Picture") : Text("Picture in Picture")
                    )
                    .accessibilityValue(
                        vm.isPictureInPictureActive ? Text("Active") : Text("Inactive"))
                }

                // AirPlay route picker (ECO-04) — reuses the shared AVRoutePickerView
                // wrapper with a TOS-specific accessibility identifier so it cannot
                // collide with the AVPlayer button's `player.airPlayButton` id.
                AirPlayRoutePickerView(accessibilityIdentifier: AccessibilityID.TOSPlayer.airPlayButton)
                    .frame(
                        width: DesignTokens.Layout.minTapTarget,
                        height: DesignTokens.Layout.minTapTarget
                    )
                    .accessibilityLabel("AirPlay")

                // V5-tos-cast-resolve: Chromecast button beside AirPlay.
                // The V4 re-audit (2026-12-20) deliberately had no cast
                // button here: TOS playback is the embed page plus a
                // blob:/MSE <video>, NextInfo carries no stream URL and
                // CachedVideoData.playerInfo is normally nil on iOS, so
                // no receiver-fetchable https URL is stored to cast.
                // V5 resolves one on demand at tap time instead
                // (`resolveCastURL` → `vm.resolveCastSelection()`, the
                // same Web/Android /player fetches
                // VideoDownloadService.fetchDownloadFormatOptions uses;
                // that API's result carries no URLs and the service is
                // not propagated into this cover — see the VM helper's
                // doc comment). Signed URLs expire, so the picker is
                // presented immediately after resolution and the
                // receiver fetches promptly at load. Gating mirrors
                // PlayerView+TopBar.swift exactly: the button renders
                // only while `castController.isAvailable`, and a failed
                // resolution shows an honest alert, never fake state.
                if castController.isAvailable {
                    Button {
                        resolveCastURL(vm: vm)
                    } label: {
                        Group {
                            if isResolvingCastURL {
                                ProgressView()
                                    .tint(DesignTokens.Overlay.onMediaText)
                            } else {
                                Image(
                                    systemName: castController.state.isActiveSession
                                        ? "airplayvideo.circle.fill" : "airplayvideo"
                                )
                                .font(
                                    DesignTokens.Typography.glyph(
                                        size: topBarGlyphSize, weight: .semibold)
                                )
                                .foregroundStyle(DesignTokens.Overlay.onMediaText)
                            }
                        }
                        .padding(8)
                        .background(.ultraThinMaterial, in: Circle())
                        .frame(
                            width: DesignTokens.Layout.minTapTarget,
                            height: DesignTokens.Layout.minTapTarget
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isResolvingCastURL)
                    .accessibilityLabel("Cast")
                    .accessibilityValue(
                        castController.isCasting ? Text("Casting") : Text("Not casting")
                    )
                    // Literal ID pending centralization in AccessibilityID.swift
                    // by the integrator — TOS needs its own (`Player.castButton`
                    // is the AVPlayer pipeline's).
                    // swiftlint:disable:next raw_accessibility_identifier
                    .accessibilityIdentifier(AccessibilityID.TOSPlayer.castButton)
                    .sheet(isPresented: $showCastDevices) {
                        TOSCastDevicePickerView(
                            controller: castController,
                            mediaProvider: { resolvedCastMedia })
                    }
                }

                // Landscape lock — lets the user force landscape playback without
                // disabling their device's portrait orientation lock. Ported from
                // PlayerView+ControlElements.swift (the old AVPlayer pipeline) —
                // this was never carried over when TOS became the iOS default,
                // which is why it disappeared for users who had it before.
                Button {
                    isLandscapeLocked.toggle()
                } label: {
                    Image(systemName: isLandscapeLocked ? "lock.rotation" : "lock.rotation.open")
                        .font(DesignTokens.Typography.glyph(size: topBarGlyphSize, weight: .semibold))
                        .foregroundStyle(DesignTokens.Overlay.onMediaText)
                        .padding(8)
                        .background(.ultraThinMaterial, in: Circle())
                        .frame(
                            width: DesignTokens.Layout.minTapTarget,
                            height: DesignTokens.Layout.minTapTarget
                        )
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier(AccessibilityID.TOSPlayer.landscapeLockButton)
                .accessibilityLabel(isLandscapeLocked ? Text("Unlock landscape") : Text("Lock landscape"))
                .accessibilityValue(isLandscapeLocked ? Text("Locked") : Text("Unlocked"))
            }
            .padding(.top, 8)
            .padding(.horizontal, 16)

            Spacer()
        }
    }

    // MARK: - Cast URL resolution (V5-tos-cast-resolve)
    //
    // Tap-time resolution for the cast button in `backButton`: TOS
    // stores no stream URL, so the VM resolves one on demand (muxed
    // MP4 first, then HLS master, both through
    // `CastMediaURLPolicy.castableURL` — see
    // `TOSPlayerViewModel.castSelection`). Signed URLs are
    // time-limited, so on success the device picker is presented
    // immediately and the receiver fetches the fresh URL at load;
    // the URL itself is never logged (outcome kind only). On failure
    // an honest alert is shown via the existing `reportSegmentAlert`
    // surface (the saveScreenshot precedent) and no picker/state is
    // faked. New localized title key flagged for integrator i18n; the
    // message reuses CastController's existing localized string.
    private func resolveCastURL(vm: TOSPlayerViewModel) {
        // Already casting: reopen the picker for session controls,
        // mirroring the AVPlayer CastButtonView (no re-resolution).
        if castController.isCasting {
            showCastDevices = true
            return
        }
        guard !isResolvingCastURL else { return }
        isResolvingCastURL = true
        tosViewLog.notice("[cast] TOS cast tapped — resolving stream URL on demand")
        Task { @MainActor in
            defer { isResolvingCastURL = false }
            switch await vm.resolveCastSelection() {
            case .muxed(let url):
                presentCastPicker(vm: vm, url: url, kind: "muxed")
            case .hls(let url):
                presentCastPicker(vm: vm, url: url, kind: "hls")
            case .none:
                tosViewLog.notice(
                    "[cast] TOS cast resolution found no castable URL — honest error shown")
                resolvedCastMedia = nil
                reportSegmentAlert = DownloadAlertItem(
                    title: String(localized: "Couldn't Cast This Video", bundle: .module),
                    message: String(
                        localized:
                            "This video can't be cast — no playable stream URL is available.",
                        bundle: .module))
            }
        }
    }

    /// Builds the pending media exactly like TopBar's
    /// `castPendingMedia` (title/subtitle/thumbnail/current playhead)
    /// from the just-resolved URL and presents the device picker
    /// promptly — see the TTL note on `resolveCastURL`.
    private func presentCastPicker(vm: TOSPlayerViewModel, url: URL, kind: String) {
        tosViewLog.notice(
            "[cast] TOS cast resolution succeeded kind=\(kind, privacy: .public) — presenting device picker")
        let title = vm.videoTitle.isEmpty ? currentVideo.title : vm.videoTitle
        resolvedCastMedia = CastPendingMedia(
            url: url,
            title: title,
            subtitle: vm.channelTitle,
            thumbnailURL: vm.thumbnailURL,
            startPosition: vm.currentTime)
        showCastDevices = true
    }
    #endif

    // MARK: - Top-right control cluster (speed + more)
    //
    // Both rendered as native macOS `Menu`s rather than the standard player's custom
    // overlay+backdrop pickers / more-menu sheet: controls:1 leaves no "more menu"
    // affordance to anchor a picker sheet from, and a Menu needs no new
    // dismissal/animation/focus state of its own — it's the idiomatic macOS control
    // for "pick one of a short list", and a `Menu`-of-`Menu`s is itself a minimal,
    // zero-new-state stand-in for the "more menu" the architecture analysis flagged
    // as a prerequisite for richer transfers (queue, captions, description, etc.) —
    // this is the lightest possible version of that affordance, available today
    // without waiting on the controls:0 fork.
    #if os(macOS)
    private func topRightControls(topInset: CGFloat, vm: TOSPlayerViewModel) -> some View {
        HStack(spacing: 8) {
            Spacer()
            moreButton(vm: vm)
            speedButton(vm: vm)
        }
        .padding(.top, max(topInset, 16))
        .padding(.trailing, 16)
    }
    #endif

    // MARK: - Video Fit (W13/W14, never crops)
    //
    // Pushes the persisted mode into the embed page (`setVideoFitJS`). W14:
    // both modes keep the entire video frame visible at its intrinsic aspect
    // ratio (no CSS scaling/cropping). Fit keeps the player's black
    // letterbox; Fill injects a full-bleed blurred thumbnail backdrop inside
    // the embed page and makes the player containers transparent so that
    // backdrop fills the letterbox area instead of black bars. Re-push
    // triggers: onAppear, menu toggle, setting change, and `isReady` (the
    // first moment `vm.eval` targets the embed iframe). Instant switch, no
    // animation — Reduce Motion does not apply.
    private func applyVideoFit(vm: TOSPlayerViewModel) {
        let mode = store.settings.videoFitMode
        let backdropURL =
            (vm.displayThumbnailURL
            ?? URL(string: "https://i.ytimg.com/vi/\(vm.videoId)/hqdefault.jpg"))?.absoluteString ?? ""
        vm.eval(
            "setVideoFit(\(mode.rawValue))",
            TOSPlayerStateDetectionJS.setVideoFitJS(mode, backdropURL: backdropURL))
    }

    // MARK: - Restore saved watch position

    /// Restores the saved watch position for `vm`'s current video, seeking once
    /// the embed can accept `seekTo()` calls.
    ///
    /// Behavior-preserving extraction of the former inline `.task(id: vm.videoId)` closure:
    /// the chained expression inside the player's already-huge modifier body
    /// exceeded the release runner's type-check budget
    /// (`TOSPlayerView.swift:1114: compiler is unable to type-check this
    /// expression in reasonable time`, v5.0.0 release run 50702997763) while
    /// local Xcode 27.3 builds passed. A named helper gives the type checker one
    /// concrete signature instead of inferring the whole async closure inline.
    /// It stays view-private rather than moving to `TOSPlayerViewModel` because
    /// W18 file ownership for this fix is limited to this file; behavior is
    /// unchanged: VideoStateStore lookup, >1 s guard, 20 × 250 ms readiness
    /// poll, then `seekTo`.
    @MainActor private func restoreSavedPosition(vm: TOSPlayerViewModel) async {
        guard let saved = await VideoStateStore.shared.state(for: vm.videoId)?.position, saved > 1 else { return }
        // Poll briefly for player readiness before seeking.
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard vm.isReady else { continue }
            vm.seekTo(saved)
            return
        }
    }

    /// Transferred from PlayerView+PickerOverlays.speedPickerOverlay — same source of
    /// truth (`AppSettings.availableSpeeds` / `store.settings.playbackSpeed`) and the
    /// same JS-bridge call (`vm.setPlaybackRate`). The displayed speed is
    /// `store.settings.playbackSpeed` (the user's selection) — `stateDetectionJS` has
    /// no `ratechange` listener, so there is no live rate to read back from the player.
    private func speedButton(vm: TOSPlayerViewModel) -> some View {
        Menu {
            ForEach(store.settings.allAvailableSpeeds, id: \.self) { speed in
                Button {
                    store.settings.setPlaybackSpeed(speed, forChannelId: vm.channelId)
                    vm.applyPlaybackSpeed(speed)
                    vm.updateSettings(store.settings)
                } label: {
                    if abs(vm.settings.playbackSpeed - speed) < 0.01 {
                        Label(speedLabel(for: speed), systemImage: AppSymbol.checkmark)
                    } else {
                        Text(speedLabel(for: speed))
                    }
                }
            }
            Divider()
            Button {
                showSpeedEditor = true
            } label: {
                Label("Custom Speed…", systemImage: AppSymbol.sliderHorizontal)
            }
            .accessibilityIdentifier(AccessibilityID.TOSPlayer.speedMenuCustomRow)
        } label: {
            Text(speedLabel(for: vm.settings.playbackSpeed))
                .font(DesignTokens.Typography.glyph(size: topBarGlyphSize, weight: .semibold))
                .foregroundStyle(DesignTokens.Overlay.onMediaText)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .frame(
                    minWidth: DesignTokens.Layout.minTapTarget,
                    minHeight: DesignTokens.Layout.minTapTarget
                )
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityIdentifier(AccessibilityID.TOSPlayer.speedButton)
        .accessibilityLabel("Playback speed")
        .accessibilityValue(Text(speedLabel(for: vm.settings.playbackSpeed)))
    }

    private func speedLabel(for speed: Double) -> String {
        PlaybackSpeedFormatter.label(for: speed)
    }

    /// Local fatal-error surface for the TOS player. Routing/fallback remains owned
    /// by RootView; this only makes the failure legible when TOS stays on screen.
    private func fatalErrorBanner(message: String) -> some View {
        ZStack {
            DesignTokens.Overlay.mediaScrim(opacity: 0.78)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: AppSymbol.warning)
                    .font(DesignTokens.Typography.title2)
                    // On-media warning yellow over the dark scrim below, not the
                    // app-surface `AppTheme.warning` (a dark brown in light theme).
                    .foregroundStyle(DesignTokens.Overlay.warningOnMedia)
                Text(message)
                    .font(DesignTokens.Typography.callout)
                    .foregroundStyle(DesignTokens.Overlay.onMediaText)
                    .multilineTextAlignment(.center)
                Button("Close") {
                    #if os(iOS)
                    tosState.stop()
                    #else
                    onFallback()
                    #endif
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier(AccessibilityID.TOSPlayer.fatalErrorCloseButton)
            }
            .padding(24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.TOSPlayer.fatalErrorBanner)
    }

    // MARK: - More menu (Like/Dislike, Sleep Timer, Share, Comments)
    //
    // Transfer of self-contained, AVPlayer-independent standard-player features
    // that previously had zero presence in TOS:
    //   • Like/Dislike  — PlaybackViewModel+LikeDislike.swift: pure InnerTubeAPI calls
    //                     with optimistic update + rollback. Gated on sign-in, mirroring
    //                     moreMenuLikeDislikeRow's `if authService.isSignedIn` guard.
    //   • Sleep Timer   — PlaybackViewModel+SleepTimer.swift: schedules a Task that
    //                     calls player.pause(); TOS only needed vm.pause() to slot in.
    //   • Share         — pure metadata (no player dependency at all).
    //   • Comments      — PlayerView+Overlays.swift's commentsOverlay/loadComments:
    //                     pure InnerTubeAPI fetch, rendered via the shared
    //                     CommentRowView (PlayerView+AuxViews.swift).
    private func moreButton(vm: TOSPlayerViewModel) -> some View {
        Menu {
            if authService.isSignedIn {
                Button {
                    vm.like()
                } label: {
                    Label(
                        vm.likeStatus == .like ? "Liked" : "Like",
                        systemImage: vm.likeStatus == .like ? "hand.thumbsup.fill" : "hand.thumbsup")
                }
                .accessibilityValue(vm.likeStatus == .like ? "Liked" : "Not liked")
                .accessibilityIdentifier(AccessibilityID.TOSPlayer.moreMenuLikeRow)

                Button {
                    vm.dislike()
                } label: {
                    Label(
                        vm.likeStatus == .dislike ? "Disliked" : "Dislike",
                        systemImage: vm.likeStatus == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                }
                .accessibilityValue(vm.likeStatus == .dislike ? "Disliked" : "Not disliked")
                .accessibilityIdentifier(AccessibilityID.TOSPlayer.moreMenuDislikeRow)

                Divider()
            }

            Menu {
                Button {
                    vm.setSleepTimer(mode: nil)
                } label: {
                    if vm.sleepTimerMode == nil {
                        Label("Off", systemImage: "checkmark")
                    } else {
                        Text("Off")
                    }
                }
                Button {
                    vm.setSleepTimer(mode: .endOfVideo)
                } label: {
                    if vm.sleepTimerMode == .endOfVideo {
                        Label("End of Video", systemImage: "checkmark")
                    } else {
                        Text("End of Video")
                    }
                }
                ForEach(PlaybackViewModel.sleepTimerOptions, id: \.self) { mins in
                    Button {
                        vm.setSleepTimer(mode: .minutes(mins))
                    } label: {
                        if vm.sleepTimerMode == .minutes(mins) {
                            Label("\(mins) minutes", systemImage: "checkmark")
                        } else {
                            Text("\(mins) minutes")
                        }
                    }
                }
            } label: {
                Label(sleepTimerLabel(vm: vm), systemImage: "moon.zzz")
            }
            .accessibilityValue(Text(sleepTimerLabel(vm: vm)))
            .accessibilityIdentifier(AccessibilityID.TOSPlayer.moreMenuSleepTimerRow)

            // PL-04: TOS embed cannot switch to an audio-only stream; keep the
            // limitation explicit rather than offering a dead toggle.
            Button {
            } label: {
                Label("Audio-Only unavailable in embedded player", systemImage: AppSymbol.audioOnly)
            }
            .disabled(true)

            if let url = currentVideo.shareURL {
                ShareLink(item: url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier(AccessibilityID.TOSPlayer.moreMenuShareRow)
            }

            Button {
                showCommentsSheet = true
                vm.loadComments()
            } label: {
                Label("Comments", systemImage: "bubble.left.and.bubble.right")
            }
            .accessibilityIdentifier(AccessibilityID.TOSPlayer.moreMenuCommentsRow)

            if !vm.chapters.isEmpty {
                Button {
                    showChaptersSheet = true
                } label: {
                    Label("Chapters", systemImage: "list.bullet.rectangle")
                }
                .accessibilityIdentifier(AccessibilityID.TOSPlayer.moreMenuChaptersRow)
            }

            Button {
                store.settings.loopEnabled.toggle()
            } label: {
                if store.settings.loopEnabled {
                    Label("Loop", systemImage: "checkmark")
                } else {
                    Text("Loop")
                }
            }
            .accessibilityValue(store.settings.loopEnabled ? "On" : "Off")
            .accessibilityIdentifier(AccessibilityID.TOSPlayer.moreMenuLoopRow)

            // W13: Video Fit toggle — writes the persisted setting immediately
            // (SettingsStore saves on didSet) and applies it to the embed now;
            // the label shows the current mode. Literal ID pending
            // centralization in AccessibilityID.swift by fill-stats-a11y.
            Button {
                store.settings.videoFitMode = store.settings.videoFitMode.toggled
                vm.updateSettings(store.settings)
                applyVideoFit(vm: vm)
            } label: {
                Label("Video Fit: \(store.settings.videoFitMode.fillFitLabel)", systemImage: "aspectratio")
            }
            .accessibilityValue(store.settings.videoFitMode.fillFitLabel)
            .accessibilityIdentifier(AccessibilityID.TOSPlayer.videoFitRow)

            // V3 Screenshot: saves the current frame (whole WKWebView
            // surface — see `captureScreenshotPNGData`) to Photos. iOS only:
            // PhotoSaver's Photos write is iOS-only (mirrors downloads).
            // Literal ID pending centralization in AccessibilityID.swift.
            #if os(iOS)
            Button {
                saveScreenshot(vm: vm)
            } label: {
                Label("Screenshot", systemImage: "camera")
            }
            // swiftlint:disable:next raw_accessibility_identifier
            .accessibilityIdentifier(AccessibilityID.TOSPlayer.screenshotRow)
            #endif

            Button {
                showPlaybackStats.toggle()
            } label: {
                if showPlaybackStats {
                    Label("Playback Stats", systemImage: AppSymbol.checkmark)
                } else {
                    Text("Playback Stats")
                }
            }
            .accessibilityValue(showPlaybackStats ? "On" : "Off")
            .accessibilityIdentifier(AccessibilityID.TOSPlayer.moreMenuPlaybackStatsRow)

            // V3-sb-submit: SponsorBlock submission is accountless, so —
            // unlike Like/Dislike above — this row is intentionally NOT
            // gated on sign-in. Literal ID pending centralization in
            // AccessibilityID.swift by the integrator.
            Button {
                showSubmitSegmentSheet = true
            } label: {
                Label("Submit Segment", systemImage: AppSymbol.flag)
            }
            .accessibilityIdentifier(AccessibilityID.TOSPlayer.submitSegmentRow)
        } label: {
            Image(systemName: "ellipsis")
                .font(DesignTokens.Typography.glyph(size: topBarGlyphSize, weight: .semibold))
                .foregroundStyle(DesignTokens.Overlay.onMediaText)
                .padding(8)
                .background(.ultraThinMaterial, in: Circle())
                .frame(
                    width: DesignTokens.Layout.minTapTarget,
                    height: DesignTokens.Layout.minTapTarget
                )
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityIdentifier(AccessibilityID.TOSPlayer.moreButton)
        .accessibilityLabel("More")
    }

    private func sleepTimerLabel(vm: TOSPlayerViewModel) -> String {
        guard let countdown = vm.sleepTimerCountdownLabel else { return "Sleep Timer" }
        if vm.sleepTimerMode == .endOfVideo { return "Sleep Timer (End of Video)" }
        return "Sleep Timer (\(countdown))"
    }

    // MARK: - Comments overlay
    //
    // Transferred from PlayerView+Overlays.commentsOverlay — same dim-backdrop +
    // bottom-sheet layout and the same shared CommentRowView. tvOS-only bits
    // (focusScope/.onExitCommand) are dropped: TOSPlayerView is `!os(tvOS)`.
    private func commentsOverlay(vm: TOSPlayerViewModel) -> some View {
        CommentsOverlayView(
            comments: vm.comments.comments,
            isLoading: vm.comments.isLoading,
            onDismiss: { showCommentsSheet = false },
            accessibilityId: AccessibilityID.TOSPlayer.commentsOverlay,
            commentsController: vm.comments,
            videoId: vm.videoId
        )
    }

    // MARK: - Chapters overlay
    //
    // #10 (closes #68, #105): the TOS player embeds YouTube's own IFrame page
    // directly rather than the IFrame JS API, so SmartTube has no control over —
    // and can't add markers to — the embed's own scrub bar. This overlay is the
    // native equivalent: a tap-to-jump list, seeking via vm.seekTo (a plain
    // `video.currentTime = X` JS assignment, not a user-activation-gated API).
    private func chaptersOverlay(vm: TOSPlayerViewModel) -> some View {
        ChaptersOverlayView(
            chapters: vm.chapters,
            onSelect: { chapter in
                vm.seekTo(chapter.startTime)
                showChaptersSheet = false
            },
            onDismiss: { showChaptersSheet = false },
            accessibilityId: AccessibilityID.TOSPlayer.chaptersOverlay
        )
    }

    // MARK: - SponsorBlock toast

    private func sponsorToast(for segment: SponsorSegment, vm: TOSPlayerViewModel) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 8) {
                reportSegmentButton(segment, vm: vm)
                Button {
                    vm.seekTo(segment.end)
                    vm.currentToastSegment = nil
                } label: {
                    Label(skipLabel(for: segment.category), systemImage: "forward.fill")
                        .font(DesignTokens.Typography.footnote.weight(.semibold))
                        .foregroundStyle(DesignTokens.Overlay.onMediaText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .accessibilityLabel(Text(skipLabel(for: segment.category)))
                Spacer(minLength: 0)
            }
            .padding(.leading, 16)
            .padding(.bottom, 16)
        }
        .accessibilityIdentifier(AccessibilityID.TOSPlayer.skipToast)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .animation(
            DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeInOut(duration: 0.2)),
            value: vm.currentToastSegment?.start)
    }

    /// #20: shown briefly after an auto-skip (as opposed to `sponsorToast`, which is
    /// the manual tap-to-skip prompt for showToast-configured categories). Tapping
    /// seeks back into the segment via `vm.undoAutoSkip()`.
    private func undoAutoSkipToast(for segment: SponsorSegment, vm: TOSPlayerViewModel) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 8) {
                reportSegmentButton(segment, vm: vm)
                Button {
                    vm.undoAutoSkip()
                } label: {
                    Label("\(skippedLabel(for: segment.category)) — Undo", systemImage: "arrow.uturn.backward")
                        .font(DesignTokens.Typography.footnote.weight(.semibold))
                        .foregroundStyle(DesignTokens.Overlay.onMediaText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .accessibilityLabel(
                    Text("\(skippedLabel(for: segment.category)) — Undo"))
                Spacer(minLength: 0)
            }
            .padding(.leading, 16)
            .padding(.bottom, 16)
        }
        .accessibilityIdentifier(AccessibilityID.TOSPlayer.undoAutoSkipToast)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .animation(
            DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeInOut(duration: 0.2)),
            value: vm.recentAutoSkip?.start)
    }

    /// Small "flag" icon button shared by both SponsorBlock toasts (#67).
    private func reportSegmentButton(_ segment: SponsorSegment, vm: TOSPlayerViewModel) -> some View {
        Button {
            reportSegment(segment, vm: vm)
        } label: {
            Image(systemName: "flag")
                .font(DesignTokens.Typography.footnote.weight(.semibold))
                .foregroundStyle(DesignTokens.Overlay.onMediaText)
                .padding(8)
                .background(.ultraThinMaterial, in: Circle())
                .frame(
                    width: DesignTokens.Layout.minTapTarget,
                    height: DesignTokens.Layout.minTapTarget
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Report Incorrect Segment", bundle: .module))
        .accessibilityIdentifier(AccessibilityID.TOSPlayer.reportSegmentButton)
    }

    /// V3 Screenshot (iOS): captures the current WKWebView surface via the
    /// existing snapshot path (`captureScreenshotPNGData` — includes
    /// YouTube chrome/captions when visible; see that method's doc) and
    /// saves it to Photos via `PhotoSaver`. Feedback reuses the
    /// `reportSegmentAlert` alert, following `reportSegment`'s precedent.
    #if os(iOS)
    private func saveScreenshot(vm: TOSPlayerViewModel) {
        tosViewLog.notice("[screenshot] requested")
        let title = currentVideo.title
        Task { @MainActor in
            guard vm.isReady, let data = await vm.captureScreenshotPNGData() else {
                tosViewLog.error("[screenshot] ❌ capture failed (ready=\(vm.isReady, privacy: .public))")
                reportSegmentAlert = DownloadAlertItem(
                    title: String(localized: "Screenshot Failed", bundle: .module),
                    message: String(
                        localized: "Couldn't take a screenshot right now. Please try again once the video is playing.",
                        bundle: .module))
                return
            }
            do {
                try await PhotoSaver().save(imageData: data)
                reportSegmentAlert = DownloadAlertItem(
                    title: String(localized: "Saved to Gallery", bundle: .module),
                    message: String(
                        localized: "\"\(title)\" has been saved to your Photos library.", bundle: .module))
            } catch PhotoSaverError.accessDenied {
                reportSegmentAlert = DownloadAlertItem(
                    title: String(localized: "Screenshot Failed", bundle: .module),
                    message: String(
                        localized:
                            "Could not save to Photos. Please check Settings → Privacy & Security → Photos and allow SmartTube to add photos.",
                        bundle: .module))
            } catch {
                tosViewLog.error("[screenshot] ❌ save failed: \(error.localizedDescription, privacy: .public)")
                reportSegmentAlert = DownloadAlertItem(
                    title: String(localized: "Screenshot Failed", bundle: .module),
                    message: String(
                        localized: "Couldn't take a screenshot right now. Please try again once the video is playing.",
                        bundle: .module))
            }
        }
    }
    #endif

    /// #67: submits a downvote to SponsorBlock for this segment and shows a brief
    /// confirmation. Wired from both sponsorToast and undoAutoSkipToast's report button.
    private func reportSegment(_ segment: SponsorSegment, vm: TOSPlayerViewModel) {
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

    private func skippedLabel(for category: SponsorSegment.Category) -> String {
        switch category {
        case .sponsor: return "Skipped Sponsor"
        case .selfPromo: return "Skipped Self-Promo"
        case .interaction: return "Skipped Interaction"
        case .intro: return "Skipped Intro"
        case .outro: return "Skipped Outro"
        case .preview: return "Skipped Preview"
        case .filler: return "Skipped Filler"
        case .musicOfftopic: return "Skipped Music"
        case .poiHighlight: return "Skipped to Highlight"
        }
    }

    private func skipLabel(for category: SponsorSegment.Category) -> String {
        switch category {
        case .sponsor: return "Skip Sponsor"
        case .selfPromo: return "Skip Self-Promo"
        case .interaction: return "Skip Interaction"
        case .intro: return "Skip Intro"
        case .outro: return "Skip Outro"
        case .preview: return "Skip Preview"
        case .filler: return "Skip Filler"
        case .musicOfftopic: return "Skip Music"
        case .poiHighlight: return "Skip to Highlight"
        }
    }
}

// MARK: - TOS cast device picker (V5-tos-cast-resolve, iOS)
//
// Equivalent of PlayerView+TopBar.swift's `CastDevicePickerView` for
// the TOS pipeline: that type is file-private to TopBar and TopBar is
// out of this task's scope, so this mirrors its behavior (discovery
// on appear, castCurrent-then-connect on device tap, session section
// while connecting/connected) with the accessibility identifiers from
// `AccessibilityID.Cast` reused. The media is the URL resolved at tap
// time (supplied by the `mediaProvider`, mirroring TopBar's), never a
// stored playback URL, because TOS has none.
#if os(iOS)
private struct TOSCastDevicePickerView: View {
    let controller: CastController
    let mediaProvider: @MainActor () -> CastPendingMedia?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Chromecast")
                    .font(DesignTokens.Typography.headline)
                Spacer()
                Button("Done") { dismiss() }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            Divider()
            List {
                if controller.state.isActiveSession {
                    sessionSection
                } else {
                    if case .failed(let message) = controller.state {
                        Section {
                            Label(message, systemImage: AppSymbol.warning)
                                .accessibilityIdentifier(AccessibilityID.Cast.errorLabel)
                        }
                    }
                    devicesSection
                }
            }
            .listStyle(.insetGrouped)
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            controller.startDiscovery()
        }
    }

    @ViewBuilder
    private var devicesSection: some View {
        Section {
            if controller.devices.isEmpty {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Looking for devices…")
                }
                .accessibilityIdentifier(AccessibilityID.Cast.searchingRow)
                Text("Make sure your Chromecast is on the same Wi-Fi network as this device.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(controller.devices) { device in
                    Button {
                        cast(to: device)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: AppSymbol.tvPlay)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(device.displayName)
                                if let modelName = device.modelName, !modelName.isEmpty {
                                    Text(modelName)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }
                    }
                    .accessibilityIdentifier(AccessibilityID.Cast.device(device.id))
                }
            }
            if mediaProvider() == nil {
                Text("This video has no castable stream yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier(AccessibilityID.Cast.noMediaLabel)
            }
        } header: {
            Text("Devices")
        }
        .disabled(mediaProvider() == nil)
    }

    @ViewBuilder
    private var sessionSection: some View {
        Section {
            if let device = controller.activeDevice {
                Label(device.displayName, systemImage: "airplayvideo")
                    .accessibilityIdentifier(AccessibilityID.Cast.sessionDeviceLabel)
            }
            if case .connecting = controller.state {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Connecting…")
                }
            } else {
                Button {
                    if controller.isRemotePlaying {
                        controller.pause()
                    } else {
                        controller.play()
                    }
                } label: {
                    Label(
                        controller.isRemotePlaying ? "Pause" : "Play",
                        systemImage: controller.isRemotePlaying ? "pause.fill" : "play.fill")
                }
                .accessibilityIdentifier(AccessibilityID.Cast.playPauseButton)
            }
            Button(role: .destructive) {
                controller.disconnect()
                dismiss()
            } label: {
                Label("Stop Casting", systemImage: "airplayvideo")
            }
            .accessibilityIdentifier(AccessibilityID.Cast.disconnectButton)
        } header: {
            Text("Now casting")
        }
    }

    private func cast(to device: CastDeviceInfo) {
        if let media = mediaProvider() {
            controller.castCurrent(media)
        }
        controller.connect(to: device)
        dismiss()
    }
}
#endif

// MARK: - YouTubeWebPlayerView (NSViewRepresentable)

/// Wraps the `WKWebView` owned by `TOSPlayerViewModel` in a platform view
/// so SwiftUI can host it. The view model owns the WKWebView instance;
/// this representable just displays it.
#if os(macOS)
private struct YouTubeWebPlayerView: NSViewRepresentable {
    let webView: WKWebView
    /// Fires once the view is being hosted so `TOSPlayerViewModel` can start
    /// loading the embed. Mirrors the iOS representable's parameter; on macOS the
    /// call is scheduled on the main queue after `makeNSView` returns.
    let onWindowReady: (() -> Void)?

    func makeNSView(context: Context) -> WKWebView {
        webView.autoresizingMask = [.width, .height]
        if let cb = onWindowReady {
            DispatchQueue.main.async {
                cb()
            }
        }
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
#else
/// Hosts the WKWebView inside a container with Auto Layout constraints, mirroring
/// FullScreenPlayerLayerView's transplant pattern for PersistentPlayerHostView.
/// The webView is owned by TOSPlayerViewModel (which outlives this representable's
/// lifecycle), so when this view is dismissed and TOSMiniPlayerLayerView's container
/// calls addSubview(webView), UIKit automatically removes it from this container —
/// no explicit removeFromSuperview needed on dismiss. updateUIView re-attaches the
/// webView here if it was transplanted away and is now expanding back to full screen.
private struct YouTubeWebPlayerView: UIViewRepresentable {
    let webView: WKWebView
    /// True while AVKit Picture-in-Picture owns the web view (it has been moved
    /// into the PiP view controller's view). `updateUIView` must not re-attach the
    /// web view to this container while PiP is active, or a SwiftUI re-render would
    /// yank it out of the PiP window and kill PiP.
    let isPictureInPictureActive: () -> Bool
    /// Fires when the container view is added to a visible window (i.e. the
    /// cover-present animation has finished and the WKWebView is actually
    /// on-screen). TOSPlayerView passes a closure that calls
    /// `vm.startIfNeededWhenWindowReady()` from here instead of from
    /// `.onAppear` — the .onAppear fires during the cover-present animation
    /// (while the WKWebView is still hidden), and YouTube's IFrame refuses
    /// to start its 5s player-config check against a hidden document (error
    /// 153 every time). Waiting for window-ready ensures the IFrame loads
    /// against a visible page.
    let onWindowReady: (() -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(onWindowReady: onWindowReady) }

    final class Coordinator: NSObject, @unchecked Sendable {
        let onWindowReady: (() -> Void)?
        private var observer: NSObjectProtocol?
        private let stateLock = NSLock()
        fileprivate var hasFired: Bool {
            stateLock.lock()
            defer { stateLock.unlock() }
            return _hasFired
        }
        fileprivate func setHasFired(_ v: Bool) {
            stateLock.lock()
            _hasFired = v
            stateLock.unlock()
        }
        private var _hasFired = false
        init(onWindowReady: (() -> Void)?) {
            self.onWindowReady = onWindowReady
        }
        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
        /// Called by the container view when it gets added to a window that
        /// is on-screen. The notification approach beats overriding
        /// `didMoveToWindow` because the container's own override would
        /// otherwise have to forward the call up the responder chain.
        func attach(to view: UIView) {
            guard observer == nil else { return }
            observer = NotificationCenter.default.addObserver(
                forName: UIWindow.didBecomeKeyNotification,
                object: nil,
                queue: .main
            ) { [weak self, weak view] _ in
                Task { @MainActor [weak self, weak view] in
                    guard let self, let view else { return }
                    // Only fire if the view is actually in the key window.
                    guard view.window?.isKeyWindow == true else { return }
                    if self.hasFired { return }
                    self.setHasFired(true)
                    self.onWindowReady?()
                }
            }
        }
    }

    func makeUIView(context: Context) -> UIView {
        tosViewLog.notice("[TOSView] YouTubeWebPlayerView.makeUIView called")
        let container = UIView()
        // UIKit video-surface backdrop (not a SwiftUI scrim) — stays true black.
        container.backgroundColor = .black
        // Do not steal the web view from AVKit's PiP window if a new host view is
        // created while PiP is active; it re-attaches after PiP stops.
        if !isPictureInPictureActive() {
            attach(to: container)
        }
        // No window-key notification observation here — the window is
        // already key when the WKWebView is added to it (the cover-present
        // animation runs in a key window, not a window that's about to
        // become key), so `UIWindow.didBecomeKeyNotification` never fires.
        // The 1.0s asyncAfter inside TOSPlayerViewModel.startIfNeededWhenWindowReady
        // is the actual delay that lets the cover-present complete before
        // loadEmbed runs.
        if let cb = onWindowReady {
            DispatchQueue.main.async { cb() }
        }
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        // A new video replaces tosState.vm while this container keeps its identity
        // (swipe navigation, "Up next", tapping another video). Detach any previous
        // WKWebView first: leaving it in the hierarchy keeps the old embed alive
        // (its media and message handler) so its audio keeps playing under the new video.
        for subview in uiView.subviews {
            guard let stale = subview as? WKWebView, stale !== webView else { continue }
            stale.stopLoading()
            stale.removeFromSuperview()
            Task { @MainActor in
                await stale.pauseAllMediaPlayback()
            }
        }
        // Do not re-attach while AVKit PiP is showing this web view in its own
        // window; the PiP controller moves it back into the host container on stop.
        if isPictureInPictureActive() { return }
        if webView.superview !== uiView {
            attach(to: uiView)
        }
        // No fire-from-here — the makeUIView async already schedules the
        // load, and updateUIView can fire before the view is actually visible
        // (the view is in a window but the cover-present animation is still
        // running, so document.hidden=true).
    }

    private func attach(to container: UIView) {
        webView.scrollView.isScrollEnabled = false
        webView.isUserInteractionEnabled = true
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
    }
}
#endif

#endif  // !os(tvOS)
