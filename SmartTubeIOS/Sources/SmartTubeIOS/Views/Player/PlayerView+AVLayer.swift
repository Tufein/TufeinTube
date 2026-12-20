import AVFoundation
import AVKit
import QuartzCore
import SmartTubeIOSCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Platform-specific AVKit / UIKit views
//
// Extracted from PlayerView.swift to keep that file under 1 000 lines.

// MARK: - W13 VideoFitMode → AVLayerVideoGravity mapping
//
// AVPlayer half of the persisted `VideoFitMode` setting (defined in
// SmartTubeIOSCore `AppSettings` by the fill-tos change): `.fill` crops to
// fill the layer (`.resizeAspectFill`), `.fit` letterboxes (`.resizeAspect`,
// the default — unchanged behaviour). Applied at layer setup in
// `PlayerView+Lifecycle.playerContentView` and live via its settings
// `onChange` sync; PiP inherits because its controller is bound to this
// same `AVPlayerLayer`, and the mini-player transplants the same persistent
// host view (its own backdrop logic is unchanged per the W13 roadmap).
// The mapping is unconditional: iOS, macOS and tvOS all share it through
// the same `playerContentView` call sites.
// `avGravity` mapping lives in PlayerView+AuxViews.swift (single definition).
//
// W17 ambient Fill: in `.fill` the iOS/macOS host surfaces above clear
// their layer backgrounds (see `videoFitMode` on
// `FullScreenPlayerLayerView`/`PlayerNSLayerView`) so the SwiftUI
// `.letterboxFill` backdrop behind them shows through the letterbox —
// both modes keep `.resizeAspect`, so Fill never crops. tvOS keeps its
// black layer (no `AmbientBackdropView` there) and Shorts'
// `PlayerAVLayerView` is untouched.

// MARK: - W15 AVPlayer pinch-zoom state + transform
//
// Opt-in pinch-to-zoom/pan for the AVPlayer surface, the AVPlayer half of
// the W15 roadmap §1 pinch spec. Default scale is
// `PinchZoomPolicy.resetScale` (1.0): the W14 behaviour (whole frame
// visible, nothing cropped) is byte-identical until the user pinches.
//
// All zoom math is delegated to the shared `PinchZoomPolicy` in
// SmartTubeIOSCore (`GesturePolicy.swift`, defined by the pinch-tos W15
// change — see the depends-on note in `PlayerView+Lifecycle.swift`); the
// only policy entry points used here are `clampScale`, `clampOffset`,
// `maxScale` and `resetScale`, funnelled through this type so the AVPlayer
// side has exactly one adaptation point if that API ever changes.
//
// The transform is applied by the Lifecycle layer to
// `PersistentPlayerHostView.layer` (the host view's own layer — NOT the
// AVPlayerLayer sublayer, which AVKit/PiP owns, and NOT the view's
// `transform`/frame, which layout owns); see the rationale at the
// application site in `PlayerView+Lifecycle.swift`. Application is direct
// (actions disabled, no animation ever — also under Reduce Motion, per
// roadmap §1) and live: no reload, no representable recreation.

/// Pure scale+translate → `CATransform3D` mapping for the AVPlayer zoom.
/// Translation is composed in parent space (translate first, then scale),
/// so `m41`/`m42` carry the pan offset unscaled and the anchor point
/// (layer centre) is the scale origin. Identity is returned exactly at
/// scale == `PinchZoomPolicy.resetScale` with a `.zero` offset, and for
/// any non-finite scale (defensive: the policy already clamps stored
/// state, so this only guards direct callers).
enum AVPlayerPinchZoomTransform {
    static func make(scale: Double, offset: CGPoint) -> CATransform3D {
        guard scale.isFinite, scale != PinchZoomPolicy.resetScale || offset != .zero else {
            return CATransform3DIdentity
        }
        var transform = CATransform3DIdentity
        transform = CATransform3DTranslate(transform, offset.x, offset.y, 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        return transform
    }
}

/// Zoom state for the one app-wide persistent player host layer.
///
/// Lives beside the layer it transforms rather than in `PlayerView`: the
/// `PersistentPlayerHostView` is owned by `PlayerStateStore` for the app's
/// lifetime and survives fullscreen dismiss/re-present cycles (mini-player
/// transplants), so this state is keyed to that same lifetime via the
/// shared instance. Resets (video change, mini/PiP entry, rotation) are
/// issued from `PlayerView+Lifecycle.swift`; this type only owns the
/// values and the policy funnel. Compiles on every platform; only the
/// iOS surface wires gestures to it (tvOS has no touch pinch hardware and
/// macOS uses a non-persistent layer).
@MainActor
@Observable
final class AVPlayerPinchZoomState {
    static let shared = AVPlayerPinchZoomState()

    /// Above this scale the surface counts as "zoomed" for arbitration
    /// (pan enabled, swipe-down/mini/navigation gated, double-tap resets).
    /// Mirrors the roadmap's 1.001 zoom threshold.
    static let zoomedThreshold: Double = 1.001

    var scale: Double = PinchZoomPolicy.resetScale
    var offset: CGPoint = .zero
    var isPinching = false

    private var pinchStartScale: Double?
    private var panStartOffset: CGPoint?

    var isZoomed: Bool { scale > Self.zoomedThreshold }

    /// Current transform for `scale`/`offset`.
    var transform: CATransform3D {
        AVPlayerPinchZoomTransform.make(scale: scale, offset: offset)
    }

    /// Back to identity: scale → `resetScale`, offset → `.zero`, any
    /// in-flight pinch/pan forgotten.
    func reset() {
        scale = PinchZoomPolicy.resetScale
        offset = .zero
        isPinching = false
        pinchStartScale = nil
        panStartOffset = nil
    }

    /// Begin (or, from the overlay's UIKit pinch recognizer, merely flag)
    /// a pinch. The start scale is captured once per physical pinch so
    /// `updatePinch` accumulates against the pre-pinch zoom.
    func beginPinch() {
        if pinchStartScale == nil { pinchStartScale = scale }
        panStartOffset = nil
        isPinching = true
    }

    /// Accumulate a cumulative magnification value (SwiftUI's
    /// `MagnificationGesture` value, 1.0 at touch-down) onto the scale
    /// captured by `beginPinch`, policy-clamped, then re-clamp the pan
    /// offset for the new zoomed size. Safe to call without a prior
    /// `beginPinch` (captures on first call).
    func updatePinch(magnification: Double, viewportSize: CGSize) {
        beginPinch()
        let startScale = pinchStartScale ?? scale
        scale = PinchZoomPolicy.clampScale(startScale * magnification)
        offset = clampedOffset(offset, viewportSize: viewportSize)
    }

    /// Physical pinch finished; the zoomed scale/offset persist.
    func endPinch() {
        isPinching = false
        pinchStartScale = nil
    }

    /// 1-finger pan while zoomed. `translation` is cumulative since the
    /// drag began (SwiftUI `DragGesture` convention); the offset captured
    /// on the first changed event of each drag is the base. No-op at
    /// scale 1 territory (`isZoomed == false`).
    func pan(translation: CGPoint, viewportSize: CGSize) {
        guard isZoomed else { return }
        if panStartOffset == nil { panStartOffset = offset }
        let start = panStartOffset ?? offset
        let candidate = CGPoint(x: start.x + translation.x, y: start.y + translation.y)
        offset = clampedOffset(candidate, viewportSize: viewportSize)
    }

    /// Physical pan finished; the next drag re-captures its base offset.
    func endPan() {
        panStartOffset = nil
    }

    /// Policy funnel: clamp `candidate` so the zoomed content (viewport
    /// scaled by the current zoom) never leaves the viewport edges.
    func clampedOffset(_ candidate: CGPoint, viewportSize: CGSize) -> CGPoint {
        let zoomedSize = CGSize(
            width: viewportSize.width * scale,
            height: viewportSize.height * scale)
        return PinchZoomPolicy.clampOffset(
            candidate, zoomedSize: zoomedSize, viewportSize: viewportSize)
    }

    /// Apply the current transform to `layer` directly — implicit layer
    /// actions disabled so pinch/pan track the fingers 1:1 with no
    /// animation (Reduce Motion included: zoom/pan/reset never animate).
    func apply(to layer: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = transform
        CATransaction.commit()
    }
}

// MARK: - FullScreenPlayerLayerView (iOS)

#if os(iOS)
/// UIViewRepresentable that embeds the shared PersistentPlayerHostView into the
/// full-screen player context. UIView.addSubview transplants the hostView from
/// the mini-player container automatically, keeping the AVPlayerLayer live.
struct FullScreenPlayerLayerView: UIViewRepresentable {
    let hostView: PersistentPlayerHostView
    var videoGravity: AVLayerVideoGravity
    /// W17: persisted Video Fit mode. `.fill` clears both black backgrounds
    /// this surface paints (the representable container and the persistent
    /// host's `AVPlayerLayer`, whose black `backgroundColor` is set in
    /// `PlayerStateStore.PersistentPlayerHostView.init`) so the SwiftUI
    /// `.letterboxFill` ambient backdrop behind this view shows through
    /// the letterbox area; `.fit` restores both to black. Applied in
    /// `makeUIView` + `updateUIView` (live on settings change, no reload)
    /// and mirrored by the settings `onChange` sync in
    /// `PlayerView+Lifecycle.applyVideoFitGravity`, exactly like
    /// `videoGravity` above. Clearing the persistent layer is safe for
    /// mini/PiP: the mini container paints black (`MiniPlayerView`) and
    /// PiP's window is system-backed — neither shows this backdrop.
    var videoFitMode: AppSettings.VideoFitMode = .fit

    /// Fill → transparent (container + host layer), Fit → black (both).
    private func applyVideoFitBackground(container: UIView) {
        if videoFitMode == .fill {
            container.backgroundColor = .clear
            hostView.playerLayer.backgroundColor = nil
        } else {
            container.backgroundColor = .black
            hostView.playerLayer.backgroundColor = UIColor.black.cgColor
        }
    }

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.isAccessibilityElement = false
        container.accessibilityElementsHidden = true
        hostView.videoGravity = videoGravity
        hostView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(hostView)
        NSLayoutConstraint.activate([
            hostView.topAnchor.constraint(equalTo: container.topAnchor),
            hostView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            hostView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hostView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        applyVideoFitBackground(container: container)
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        hostView.videoGravity = videoGravity
        applyVideoFitBackground(container: uiView)
    }
}
#endif

// MARK: - AVPlayerLayerView

#if os(iOS) || os(tvOS)
/// Lightweight UIViewRepresentable wrapping an `AVPlayerLayer` directly.
/// Unlike `VideoPlayer` / `AVPlayerViewController`, it does not interfere
/// with the UIKit accessibility tree so SwiftUI overlays remain reachable.
/// On tvOS, `AVPlayerViewController` would provide system transport controls
/// but `AVPlayerLayer` is used here for layout consistency with iOS.
/// Named `PlayerAVLayerView` to avoid a module-level name clash with
/// `ShortsPlayerView`, which uses this type via `videoGravity: .resizeAspectFill`.
struct PlayerAVLayerView: UIViewRepresentable {
    let player: AVPlayer?
    var videoGravity: AVLayerVideoGravity = .resizeAspect
    var onLayerReady: ((AVPlayerLayer) -> Void)? = nil

    func makeUIView(context: Context) -> _PlayerUIView {
        let view = _PlayerUIView()
        view.backgroundColor = .black
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        view.playerLayer.player = player
        view.playerLayer.videoGravity = videoGravity
        view.onLayerReady = onLayerReady
        return view
    }

    func updateUIView(_ uiView: _PlayerUIView, context: Context) {
        uiView.playerLayer.player = player
        uiView.playerLayer.videoGravity = videoGravity
    }

    final class _PlayerUIView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        var onLayerReady: ((AVPlayerLayer) -> Void)?
        private var didFireCallback = false

        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            guard newWindow != nil, !didFireCallback else { return }
            didFireCallback = true
            // Defer to next run-loop tick so the layer has a non-zero frame.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onLayerReady?(self.playerLayer)
            }
        }
    }
}

// MARK: - PiPDelegate

/// AVPictureInPictureControllerDelegate that notifies a SwiftUI closure when
/// PiP starts or stops, and implements the restore callback required for a
/// smooth transition back to full-screen without rebuffering.
final class PiPDelegate: NSObject, AVPictureInPictureControllerDelegate {
    private let onActiveChange: (Bool) -> Void
    private let onDidStart: (() -> Void)?
    private let onRestore: (() -> Void)?

    /// W10 failback handler for a swipe-down-initiated start that AVKit
    /// failed to start. Settable (not `let`) because the swipe-start helper
    /// in `PlayerView+TopBar.swift` must arm it on a delegate it did not
    /// create (the `isPlaying` observer in `PlayerView+Lifecycle.swift`
    /// creates the usual one, without a failback handler). Invoked only
    /// when `isSwipeDownStartInFlight` was set for the failed attempt.
    var onFailedToStart: ((Error) -> Void)?

    /// W10: `@State`-free origin flag for the in-flight start. Set only by
    /// the TopBar swipe-start helper immediately before it issues
    /// `startPictureInPicture()`; consumed (cleared) by the first terminal
    /// AVKit callback — `didStart`, `didStop`, or `failedToStart`. Manual
    /// PiP-button and background auto-starts never set it, so their
    /// failures keep the pre-W10 behavior (no delegate action at all).
    /// AVKit delivers these callbacks on the main thread, like the
    /// existing `onActiveChange` mutation below.
    var isSwipeDownStartInFlight = false

    init(
        onActiveChange: @escaping (Bool) -> Void, onDidStart: (() -> Void)? = nil,
        onRestore: (() -> Void)? = nil, onFailedToStart: ((Error) -> Void)? = nil
    ) {
        self.onActiveChange = onActiveChange
        self.onDidStart = onDidStart
        self.onRestore = onRestore
        self.onFailedToStart = onFailedToStart
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        isSwipeDownStartInFlight = false
        onDidStart?()
        onActiveChange(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        isSwipeDownStartInFlight = false
        onActiveChange(false)
    }

    /// W10: an async start failure. Only a swipe-down-initiated start (flag
    /// set by the TopBar swipe helper) forwards to `onFailedToStart`, which
    /// lands the user on mini-player + Home per `PiPStartFailurePolicy`;
    /// manual-button and background auto-start failures change nothing,
    /// exactly as before this delegate method existed.
    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        guard isSwipeDownStartInFlight else { return }
        isSwipeDownStartInFlight = false
        onFailedToStart?(error)
    }

    /// Called when the user taps the PiP window to return to the app.
    /// Must call completionHandler(true) once the UI is ready to show the video
    /// again — without this iOS cannot complete the restore animation and the
    /// player rebuffers/stutters.
    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        // W9: if the pop-up was started from a swipe-down minimize, expand
        // back to fullscreen first so tap-to-restore lands on the player,
        // not the mini bar. No-op when already fullscreen.
        onRestore?()
        // The AVPlayerLayer is always present and visible in PlayerView, so the
        // UI is immediately ready. Calling completionHandler(true) right away
        // lets AVKit animate the video seamlessly back into the layer.
        completionHandler(true)
    }
}

// MARK: - HoldSpeedBadge

struct HoldSpeedBadge: View {
    var rate: Double = 2.0

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "forward.fill")
                .font(.system(size: 20, weight: .semibold))
            Text(PlaybackSpeedFormatter.shortLabel(for: rate))
                .font(.system(size: 14, weight: .bold, design: .rounded))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .allowsHitTesting(false)
    }
}

// MARK: - SwipeGestureOverlay (horizontal)

#if os(iOS)
/// Left swipe → `onSwipeLeft`, right swipe → `onSwipeRight`, tap → `onTap`.
/// Set `isEnabled = false` (e.g. while the progress slider is being scrubbed) to
/// temporarily suppress pan recognition so the scrub drag is not mistaken for a swipe.
/// Named `PlayerSwipeGestureOverlay` to avoid a module-level clash with the
/// identically-structured private copy in `ShortsPlayerView.swift`.
struct PlayerSwipeGestureOverlay: UIViewRepresentable {
    var onSwipeLeft: () -> Void
    var onSwipeRight: () -> Void
    var onTap: () -> Void
    var onDoubleTap: (CGFloat) -> Void = { _ in }
    var onTwoFingerTap: () -> Void = {}
    var onPanChanged: ((CGFloat) -> Void)?
    var onSwipeCancelled: (() -> Void)?
    var onLongPressStart: (() -> Void)?
    var onLongPressEnd: (() -> Void)?
    var onSwipeDown: (() -> Void)? = nil
    /// W15: fired when this overlay's own pinch recognizer begins/ends a
    /// 2-finger pinch. The recognizer drives no zoom itself (SwiftUI's
    /// `MagnificationGesture` in `PlayerView+Lifecycle.swift` owns the
    /// zoom value); it exists so the pan below is suppressed from the
    /// first pinch frame, before the SwiftUI gesture's first callback.
    var onPinchActiveChanged: ((Bool) -> Void)?
    var isEnabled: Bool = true
    /// W15: gates ONLY the pan recognizer (swipe navigation + slide
    /// offset). Kept separate from `isEnabled` so tap, double-tap (the
    /// zoom-reset arbitration) and long-press stay alive while the
    /// surface is pinch-zoomed and 1-finger pan owns horizontal drags.
    var isPanEnabled: Bool = true
    /// Configurable gesture tuning (VX-05).
    var doubleTapEnabled: Bool = true
    var longPressEnabled: Bool = true
    var swipeThreshold: CGFloat = 40

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear

        let pan = UIPanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handlePan(_:)))
        pan.cancelsTouchesInView = true
        view.addGestureRecognizer(pan)
        context.coordinator.pan = pan

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false
        doubleTap.require(toFail: pan)
        view.addGestureRecognizer(doubleTap)
        context.coordinator.doubleTap = doubleTap

        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap))
        tap.cancelsTouchesInView = false
        tap.require(toFail: pan)
        tap.require(toFail: doubleTap)
        view.addGestureRecognizer(tap)
        context.coordinator.tap = tap

        let twoFingerTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTwoFingerTap))
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.cancelsTouchesInView = false
        view.addGestureRecognizer(twoFingerTap)

        let longPress = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.4
        longPress.cancelsTouchesInView = false
        view.addGestureRecognizer(longPress)
        context.coordinator.longPress = longPress

        // W15 gate recognizer: observes 2-finger pinches on this surface
        // so `handlePan` can stand down immediately (see `suppressPanForPinch`).
        // `cancelsTouchesInView = false`: the actual zoom is owned by the
        // SwiftUI `MagnificationGesture` attached to this same view from
        // Lifecycle, and touches must keep flowing to it.
        let pinch = UIPinchGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handlePinch(_:)))
        pinch.cancelsTouchesInView = false
        pinch.delegate = context.coordinator
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pinch)
        context.coordinator.pinch = pinch

        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.pan?.isEnabled = isEnabled && isPanEnabled
        context.coordinator.pinch?.isEnabled = isEnabled
        context.coordinator.tap?.isEnabled = isEnabled
        context.coordinator.doubleTap?.isEnabled = isEnabled && doubleTapEnabled
        context.coordinator.longPress?.isEnabled = isEnabled && longPressEnabled
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: PlayerSwipeGestureOverlay
        weak var pan: UIPanGestureRecognizer?
        weak var pinch: UIPinchGestureRecognizer?
        weak var tap: UITapGestureRecognizer?
        weak var doubleTap: UITapGestureRecognizer?
        weak var longPress: UILongPressGestureRecognizer?
        /// Latched while a pinch owns the touches: every pan callback is
        /// swallowed (including the pan's `.ended`, whose translation may
        /// still carry pinch-era centroid movement) until that pan
        /// terminates, so a pinch can never end as a swipe navigation or
        /// slide-offset. Cleared when the pan ends/cancels/fails, or when
        /// the pinch ends with no pan in flight.
        private var suppressPanForPinch = false
        private var minDistance: CGFloat { max(8, parent.swipeThreshold) }

        init(_ parent: PlayerSwipeGestureOverlay) { self.parent = parent }

        /// Pinch and pan must be able to track the same touches together
        /// (the pan is suppressed by `suppressPanForPinch`, not by UIKit
        /// cancellation — the SwiftUI magnification gesture needs the
        /// touches to keep flowing). Every other pairing keeps the
        /// default exclusive behaviour.
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            (gestureRecognizer === pinch && otherGestureRecognizer === pan)
                || (gestureRecognizer === pan && otherGestureRecognizer === pinch)
        }

        @MainActor @objc func handlePinch(_ gr: UIPinchGestureRecognizer) {
            switch gr.state {
            case .began:
                suppressPanForPinch = true
                parent.onPinchActiveChanged?(true)
                // Reset any slide offset the pan started before the
                // pinch recognized, so it cannot stick or navigate.
                parent.onSwipeCancelled?()
            case .ended, .cancelled, .failed:
                parent.onPinchActiveChanged?(false)
                if let pan, pan.state != .began, pan.state != .changed {
                    suppressPanForPinch = false
                }
            default:
                break
            }
        }

        @MainActor @objc func handlePan(_ gr: UIPanGestureRecognizer) {
            if suppressPanForPinch {
                switch gr.state {
                case .ended, .cancelled, .failed:
                    suppressPanForPinch = false
                default:
                    break
                }
                return
            }
            let t = gr.translation(in: gr.view)
            switch gr.state {
            case .changed:
                // Only forward horizontal pan for slide-offset animation.
                if abs(t.x) >= abs(t.y) { parent.onPanChanged?(t.x) }
            case .ended:
                // Swipe-down: vertical-dominant, downward, meets threshold → minimize
                if abs(t.y) > minDistance, t.y > 0, abs(t.y) > abs(t.x) {
                    parent.onSwipeCancelled?()  // reset any horizontal offset
                    parent.onSwipeDown?()
                    return
                }
                guard abs(t.x) > minDistance, abs(t.x) > abs(t.y) else {
                    parent.onSwipeCancelled?()
                    return
                }
                if t.x < 0 { parent.onSwipeLeft() } else { parent.onSwipeRight() }
            case .cancelled, .failed:
                parent.onSwipeCancelled?()
            default:
                break
            }
        }

        @MainActor @objc func handleTap() { parent.onTap() }
        @MainActor @objc func handleDoubleTap(_ gr: UITapGestureRecognizer) {
            let width = gr.view?.bounds.width ?? 1
            let normalizedX = width > 0 ? gr.location(in: gr.view).x / width : 0.5
            parent.onDoubleTap(normalizedX)
        }
        @MainActor @objc func handleTwoFingerTap() { parent.onTwoFingerTap() }

        @MainActor @objc func handleLongPress(_ gr: UILongPressGestureRecognizer) {
            switch gr.state {
            case .began:
                parent.onLongPressStart?()
            case .ended, .cancelled, .failed:
                parent.onLongPressEnd?()
            default:
                break
            }
        }
    }
}
#endif  // os(iOS)
#endif  // os(iOS) || os(tvOS)

// MARK: - PlayerNSLayerView (macOS)

#if os(macOS)
/// NSViewRepresentable wrapping an AVPlayerLayer directly — the AppKit
/// equivalent of PlayerAVLayerView on iOS/tvOS.
struct PlayerNSLayerView: NSViewRepresentable {
    let player: AVPlayer?
    var videoGravity: AVLayerVideoGravity = .resizeAspect
    /// W17: macOS twin of `FullScreenPlayerLayerView.videoFitMode` — here
    /// the `AVPlayerLayer` *is* the view's layer, so Fill clears its
    /// background (letting the SwiftUI `.letterboxFill` backdrop behind
    /// this view show through the letterbox area) and Fit paints it black.
    /// Live via `updateNSView` on settings change, no reload.
    var videoFitMode: AppSettings.VideoFitMode = .fit

    private func applyVideoFitBackground(to view: _PlayerNSView) {
        view.playerLayer.backgroundColor =
            videoFitMode == .fill ? nil : NSColor.black.cgColor
    }

    func makeNSView(context: Context) -> _PlayerNSView {
        let view = _PlayerNSView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = videoGravity
        applyVideoFitBackground(to: view)
        return view
    }

    func updateNSView(_ nsView: _PlayerNSView, context: Context) {
        nsView.playerLayer.player = player
        nsView.playerLayer.videoGravity = videoGravity
        applyVideoFitBackground(to: nsView)
    }

    final class _PlayerNSView: NSView {
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer = AVPlayerLayer()
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

        override func layout() {
            super.layout()
            playerLayer.frame = bounds
        }
    }
}
#endif
