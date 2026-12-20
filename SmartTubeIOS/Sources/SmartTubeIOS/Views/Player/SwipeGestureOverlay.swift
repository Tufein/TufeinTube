import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - SwipeGestureOverlay

#if os(iOS)
/// A transparent UIKit view whose pan/tap gesture recognizers are mirrored onto
/// the window, so they fire *alongside* — not instead of — touches delivered to
/// the WKWebView below. This lets YouTube's native `controls=1` chrome (play/pause,
/// volume, CC, settings gear, etc.) remain tappable while swipe up/down still
/// drives Shorts navigation and a tap still toggles `shortsOverlay`.
///
/// - `hitTest` always returns `nil`, so this view itself never intercepts a
///   touch — the WKWebView underneath becomes the hit-tested view.
/// - `didMoveToWindow` re-homes the recognizers onto the window (an ancestor of
///   both this view and the WKWebView), which is required for them to receive
///   touches that hit-test to a sibling view.
/// - The `shouldRecognizeSimultaneouslyWith` delegate returns `true` so these
///   window-level recognizers don't block WKWebView's own touch handling.
/// - `require(toFail:)` keeps the tap from firing until a vertical pan is ruled out.
/// - W15: `tap.require(toFail: doubleTap)` as well — a single tap (Shorts
///   play/pause) waits for the double-tap recognizer to fail (~300ms system
///   window), the same arbitration `PlayerSwipeGestureOverlay` uses for
///   seek-vs-tap. That delay is the documented cost of double-tap-like.
struct SwipeGestureOverlay: UIViewRepresentable {
    var onSwipeUp: () -> Void
    var onSwipeDown: () -> Void
    var onTap: (CGPoint) -> Void
    var onDoubleTap: (CGPoint) -> Void = { _ in }
    var onTwoFingerTap: () -> Void = {}
    var onPanChanged: ((CGFloat) -> Void)?
    var onSwipeCancelled: (() -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PassthroughGestureView {
        let view = PassthroughGestureView()
        view.backgroundColor = .clear

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.cancelsTouchesInView = false
        pan.delegate = context.coordinator

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false
        doubleTap.delegate = context.coordinator
        doubleTap.require(toFail: pan)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        tap.require(toFail: pan)
        // W15: single-tap play/pause waits for the double-tap recognizer to
        // fail first, so a double-tap never also toggles playback.
        tap.require(toFail: doubleTap)

        let twoFingerTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTwoFingerTap))
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.cancelsTouchesInView = false
        twoFingerTap.delegate = context.coordinator

        view.managedGestureRecognizers = [pan, tap, doubleTap, twoFingerTap]
        return view
    }

    func updateUIView(_ uiView: PassthroughGestureView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: SwipeGestureOverlay
        private let minDistance: CGFloat = 40

        init(_ parent: SwipeGestureOverlay) { self.parent = parent }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        @MainActor @objc func handlePan(_ gr: UIPanGestureRecognizer) {
            let t = gr.translation(in: gr.view)
            switch gr.state {
            case .changed:
                parent.onPanChanged?(t.y)
            case .ended:
                guard abs(t.y) > minDistance, abs(t.y) > abs(t.x) else {
                    parent.onSwipeCancelled?()
                    return
                }
                if t.y < 0 { parent.onSwipeUp() } else { parent.onSwipeDown() }
            case .cancelled, .failed:
                parent.onSwipeCancelled?()
            default:
                break
            }
        }

        @MainActor @objc func handleTap(_ gr: UITapGestureRecognizer) {
            // location(in: nil) returns window coordinates, same space as
            // UIScreen.main.bounds — used by the caller to distinguish tap zones.
            parent.onTap(gr.location(in: nil))
        }
        @MainActor @objc func handleDoubleTap(_ gr: UITapGestureRecognizer) {
            guard gr.state == .ended else { return }
            parent.onDoubleTap(gr.location(in: nil))
        }
        @MainActor @objc func handleTwoFingerTap() { parent.onTwoFingerTap() }
    }
}

/// A fully click-through view: `hitTest` always returns `nil` so it never becomes
/// the hit-tested view, and its `managedGestureRecognizers` are moved onto the
/// window (rather than kept on this view) once it's installed, so they still
/// receive touches that hit-test to a sibling view below.
final class PassthroughGestureView: UIView {
    var managedGestureRecognizers: [UIGestureRecognizer] = []

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        for gr in managedGestureRecognizers {
            if let currentView = gr.view, currentView !== window {
                currentView.removeGestureRecognizer(gr)
            }
            if let window, gr.view !== window {
                window.addGestureRecognizer(gr)
            }
        }
    }
}
#endif
