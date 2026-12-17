import SmartTubeIOSCore
import SwiftUI
import os

#if canImport(UIKit)
import UIKit
#endif

private let swipeLog = Logger(subsystem: appSubsystem, category: "TOSSwipe")

// MARK: - TOSSwipeNavigationOverlay
//
// Horizontal swipe-left/right navigation for the TOS (WKWebView) player —
// mirrors PlayerSwipeGestureOverlay's left/right behaviour for the AVPlayer
// pipeline (PlayerView+AVLayer.swift: left → playNext(), right → playPrevious()).
//
// Reuses PassthroughGestureView (SwipeGestureOverlay.swift) so the pan gesture
// recognizer is re-homed onto the window and never blocks touches to the
// WKWebView's own controls. To avoid stealing YouTube's native bottom
// scrubber/control-bar drag (which also uses horizontal pans for seeking),
// `gestureRecognizer(_:shouldReceive:)` only accepts touches starting in the
// top `verticalActivationFraction` of the screen.
//
// VX-05 extends this overlay with window-level double-tap seek and
// hold-for-speed recognizers. All recognizers have `cancelsTouchesInView=false`
// and recognize simultaneously so YouTube's embedded controls keep working.

#if os(iOS)
struct TOSSwipeNavigationOverlay: UIViewRepresentable {
    var onSwipeLeft: () -> Void
    var onSwipeRight: () -> Void
    /// #19: continuous vertical-drag callback for brightness (outer-left 20% of the screen)
    /// / volume (outer-right 20%, #148), fired on every `.changed` update of a drag where vertical
    /// movement dominates horizontal (so it never fires alongside a horizontal swipe-nav
    /// gesture). `isLeftHalf` is fixed for the whole gesture from where the touch began; drags starting
    /// in the middle 60% never call this.
    /// `translationY`/`viewHeight` let the caller compute a delta-from-gesture-start value
    /// itself (this view holds no brightness/volume state of its own).
    var onVerticalDragChanged: ((_ isLeftHalf: Bool, _ translationY: CGFloat, _ viewHeight: CGFloat) -> Void)? = nil
    /// Fired once when a vertical drag ends (or is cancelled) — lets the caller reset its
    /// per-gesture start value and dismiss any on-screen brightness/volume indicator.
    var onVerticalDragEnded: (() -> Void)? = nil
    /// #328: fired instead of `onSwipeRight` when the confirmed rightward swipe's touch
    /// began within `edgeSwipeActivationWidth` of the left screen edge — mirrors iOS's
    /// own edge-swipe-back affordance. Distinguishing by start position (not just
    /// direction) is what lets this coexist with the existing swipe-right = playPrevious
    /// gesture instead of replacing it everywhere.
    var onEdgeSwipeExit: (() -> Void)? = nil
    /// VX-05: normalized (0...1) horizontal double-tap location.
    var onDoubleTap: ((CGFloat) -> Void)?
    /// VX-05: hold-for-speed begin/end callbacks.
    var onLongPressStart: (() -> Void)?
    var onLongPressEnd: (() -> Void)?
    var isEnabled: Bool = true
    var doubleTapEnabled: Bool = true
    var longPressEnabled: Bool = true
    /// Outer fraction of the width used for brightness/volume drags.
    var edgeZoneFraction: CGFloat = 0.2
    /// Horizontal/vertical swipe distance threshold in points.
    var swipeThreshold: CGFloat = 40
    /// Touches below this fraction of the screen height are ignored, leaving
    /// YouTube's bottom scrubber/control-bar free to handle horizontal drags.
    var verticalActivationFraction: CGFloat = 0.75
    /// Width of the left-edge strip (in points) that activates `onEdgeSwipeExit`
    /// instead of `onSwipeRight` for a rightward swipe.
    var edgeSwipeActivationWidth: CGFloat = 24
    /// Absolute bovengrens (in window-coördinaten, vanaf de bovenkant) waarboven
    /// gebaren geaccepteerd worden. In de watch page is dat het speler-vlak, zodat
    /// scrollen in de comments geen volume/helderheid meer triggert. nil = oude
    /// gedrag (verticalActivationFraction van de schermhoogte).
    var verticalActivationHeight: CGFloat? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PassthroughGestureView {
        let view = PassthroughGestureView()
        view.backgroundColor = .clear

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.cancelsTouchesInView = false
        pan.delegate = context.coordinator
        context.coordinator.pan = pan

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false
        doubleTap.delegate = context.coordinator
        context.coordinator.doubleTap = doubleTap

        let longPress = UILongPressGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.4
        longPress.cancelsTouchesInView = false
        longPress.delegate = context.coordinator
        context.coordinator.longPress = longPress

        view.managedGestureRecognizers = [pan, doubleTap, longPress]
        return view
    }

    func updateUIView(_ uiView: PassthroughGestureView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.pan?.isEnabled = isEnabled
        context.coordinator.doubleTap?.isEnabled = isEnabled && doubleTapEnabled
        context.coordinator.longPress?.isEnabled = isEnabled && longPressEnabled
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: TOSSwipeNavigationOverlay
        weak var pan: UIPanGestureRecognizer?
        weak var doubleTap: UITapGestureRecognizer?
        weak var longPress: UILongPressGestureRecognizer?
        /// Fixed at gesture `.began` from the touch's initial x — which half of the
        /// screen a vertical drag started in doesn't change mid-gesture even if the
        /// finger crosses the midline.
        private var verticalDragIsLeftHalf: Bool?
        /// True once the gesture has committed to being a vertical (brightness/volume)
        /// drag rather than a horizontal swipe — set on the first `.changed` where
        /// vertical movement dominates, so a gesture can't flip categories mid-drag.
        private var isVerticalDrag = false
        /// Captured at `.began` — the touch's x-position in the gesture's view, used both
        /// to decide vertical-drag left/right half and to detect an edge-swipe-right.
        private var gestureStartX: CGFloat?

        init(_ parent: TOSSwipeNavigationOverlay) {
            self.parent = parent
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // Gestures only fire in the active player region (top verticalActivationFraction
            // of the screen, or the explicit player frame on the watch page) so scrolling
            // in comments / YouTube's bottom scrubber remain untouched.
            guard gestureRecognizer === pan || gestureRecognizer === doubleTap || gestureRecognizer === longPress
            else { return true }
            let window = (gestureRecognizer.view as? UIWindow) ?? gestureRecognizer.view?.window
            guard let window else { return true }
            let y = touch.location(in: window).y
            let fraction = parent.verticalActivationFraction
            let limit = parent.verticalActivationHeight ?? window.bounds.height * fraction
            let accept = y <= limit
            if gestureRecognizer === pan {
                swipeLog.debug(
                    "[shouldReceive] y=\(Int(y)) height=\(Int(window.bounds.height)) fraction=\(fraction, format: .fixed(precision: 2)) → \(accept ? "accept" : "reject")"
                )
            }
            return accept
        }

        @MainActor @objc func handlePan(_ gr: UIPanGestureRecognizer) {
            let t = gr.translation(in: gr.view)
            swipeLog.notice("[handlePan] state=\(gr.state.rawValue) tx=\(Int(t.x)) ty=\(Int(t.y))")

            if gr.state == .began {
                verticalDragIsLeftHalf = nil
                isVerticalDrag = false
                gestureStartX = gr.location(in: gr.view).x
                return
            }

            if gr.state == .changed {
                // Once a gesture commits to horizontal (a swipe-nav candidate), never
                // switch it to vertical mid-drag — only the reverse (small initial
                // wiggle before the real direction emerges) is allowed.
                if !isVerticalDrag, abs(t.y) > abs(t.x), abs(t.y) > 8 {
                    isVerticalDrag = true
                    if let view = gr.view {
                        let startX = gestureStartX ?? (gr.location(in: view).x - t.x)
                        // #148: only the outer edge strips adjust brightness/volume; a
                        // vertical drag starting mid-screen commits to "vertical" (so it can't
                        // become a swipe-nav) but leaves verticalDragIsLeftHalf nil → no-op.
                        switch GestureEdgeZone.zone(
                            forStartX: startX, viewWidth: view.bounds.width,
                            edgeFraction: parent.edgeZoneFraction)
                        {
                        case .left: verticalDragIsLeftHalf = true
                        case .right: verticalDragIsLeftHalf = false
                        case nil: verticalDragIsLeftHalf = nil
                        }
                    }
                }
                if isVerticalDrag, let isLeftHalf = verticalDragIsLeftHalf, let view = gr.view {
                    parent.onVerticalDragChanged?(isLeftHalf, t.y, view.bounds.height)
                }
                return
            }

            defer {
                verticalDragIsLeftHalf = nil
                isVerticalDrag = false
                gestureStartX = nil
            }
            guard gr.state == .ended || gr.state == .cancelled else { return }
            if isVerticalDrag {
                parent.onVerticalDragEnded?()
                return
            }
            guard gr.state == .ended else { return }
            let minDistance = max(8, parent.swipeThreshold)
            guard abs(t.x) > minDistance, abs(t.x) > abs(t.y) else {
                swipeLog.notice(
                    "[handlePan] ended — ignored (tx=\(Int(t.x)) ty=\(Int(t.y)) minDist=\(Int(minDistance)))")
                return
            }
            let dir = t.x < 0 ? "LEFT" : "RIGHT"
            swipeLog.notice("[handlePan] swipe \(dir) confirmed (tx=\(Int(t.x)))")
            if t.x < 0 {
                parent.onSwipeLeft()
            } else if let startX = gestureStartX, startX <= parent.edgeSwipeActivationWidth,
                let onEdgeSwipeExit = parent.onEdgeSwipeExit
            {
                swipeLog.notice("[handlePan] edge-swipe-right confirmed (startX=\(Int(startX))) — exit")
                onEdgeSwipeExit()
            } else {
                parent.onSwipeRight()
            }
        }

        @MainActor @objc func handleDoubleTap(_ gr: UITapGestureRecognizer) {
            guard gr.state == .ended else { return }
            let view = gr.view
            let width = view?.bounds.width ?? 1
            let normalizedX = width > 0 ? gr.location(in: view).x / width : 0.5
            parent.onDoubleTap?(normalizedX)
        }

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
#endif
