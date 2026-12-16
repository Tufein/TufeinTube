#if os(iOS)
import AVFoundation
import AVKit
import Foundation
import SmartTubeIOSCore
import UIKit
import WebKit
import os

private let tosPiPLog = Logger(subsystem: "com.void.smarttube.app", category: "TOSPlayer")

// MARK: - Picture in Picture (iOS)
//
// The TOS player's <video> lives inside YouTube's cross-origin embed iframe, so
// WebKit's own presentation-mode API (`video.webkitSetPresentationMode(...)`) is
// not usable from Swift: `evaluateJavaScript` has no user activation on iOS and
// WebKit rejects the call. Instead we use the public AVKit video-call PiP API
// (`AVPictureInPictureController.ContentSource(activeVideoCallSourceView:…)` +
// `AVPictureInPictureVideoCallViewController`) — the same pattern production apps
// use for WKWebView-hosted video (element-x-ios, Unwatched, Zyna, …).
//
// While PiP is active the WKWebView itself is moved into the PiP view controller's
// view, so WebKit keeps rendering the live video inside the floating system PiP
// window. `canStartPictureInPictureAutomaticallyFromInline` lets iOS start PiP
// itself when the app is backgrounded while the source view is visible and media
// is playing — no WebKit gesture and no JS trigger needed. This stays on the
// single WKWebView engine (no AVPlayer handoff, conform ADR-0007).

/// Owns the AVKit PiP controller for one `TOSPlayerViewModel`'s `WKWebView`.
///
/// Main-actor isolated: all state lives on the main actor. AVKit delegate
/// callbacks are marked `nonisolated` and hop back with `MainActor.assumeIsolated`
/// because AVKit delivers them on the main thread. `@unchecked Sendable` is needed
/// for Swift 6 so `self` can be captured by those `@MainActor` closures — the same
/// pattern as `ScriptMessageProxy` in TOSPlayerViewModel.swift.
@MainActor
final class TOSWebViewPictureInPictureController: NSObject, AVPictureInPictureControllerDelegate, @unchecked Sendable {

    /// The web view this controller shows in PiP. Weak because the view model owns it.
    weak var webView: WKWebView?
    /// The PiP content view controller. Strong: the AVKit content source only keeps
    /// a weak reference to it in some iOS versions, and we need its view to host the
    /// web view and to restore it after PiP ends.
    private(set) var pipViewController: AVPictureInPictureVideoCallViewController?
    private(set) var controller: AVPictureInPictureController?
    /// True once AVKit reports PiP has started (and until it stops/fails).
    private(set) var isActive = false
    /// Mirrors `controller.isPictureInPicturePossible`, updated via KVO.
    private(set) var isPossible = false
    /// The view passed to the content source as the active video-call source view.
    /// Kept weak for identity comparison when the WKWebView is transplanted between
    /// the full-screen player and the in-app mini-player.
    private weak var sourceView: UIView?
    /// The WKWebView's host container before it was moved into the PiP view
    /// controller; used to put it back inline when PiP stops. Held strongly while
    /// PiP is active so SwiftUI rebuilds/replacements cannot deallocate the host
    /// view and leave the web view orphaned with no superview while backgrounded.
    /// Cleared on stop/failure/teardown.
    private var returnSuperview: UIView?
    /// KVO observation on `isPictureInPicturePossible` (drives deferred manual start).
    private var pipPossibleObservation: NSKeyValueObservation?
    /// Last requested `canStartPictureInPictureAutomaticallyFromInline` value, kept
    /// so a rebuilt controller inherits it.
    private var wantsAutoStart = false
    /// Set when `start()` was requested before `isPictureInPicturePossible` became
    /// true; starts as soon as KVO reports it possible.
    private var pendingStart = false
    /// True between calling `startPictureInPicture()` and AVKit's first callback.
    private var isStarting = false

    /// True while PiP is active or in the process of starting (including a manual
    /// start deferred until `isPictureInPicturePossible` flips true). Lets the PiP
    /// button stop a start that is still in flight instead of ignoring a second tap.
    var isActiveOrStarting: Bool {
        isActive || isStarting || pendingStart || (controller?.isPictureInPictureActive ?? false)
    }

    /// Called on the main actor when `isActive` changes; the view model mirrors it
    /// into its observable `isPictureInPictureActive` property.
    var onActiveChange: (@MainActor (Bool) -> Void)?
    /// Called on the main actor to set/clear `window.__tufeinPiPHold` in the embed
    /// iframe so YouTube's page stays "visible" while PiP is active.
    var onHoldChange: (@MainActor (Bool) -> Void)?

    init(webView: WKWebView) {
        self.webView = webView
        super.init()
    }

    // MARK: - Preparation

    /// Builds (or rebuilds) the AVKit PiP controller for the web view's current
    /// host container. Safe to call repeatedly; no-op when PiP is unsupported, the
    /// web view has no visible host view, or a controller already targets the same
    /// host view. Because the source view must be in a window, non-hidden, opaque
    /// and have non-zero bounds, every guard is checked before creating AVKit objects.
    func prepare() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        guard !isActive, !(controller?.isPictureInPictureActive ?? false) else { return }
        guard let webView else { return }
        guard let source = webView.superview else { return }
        guard source.window != nil, !source.isHidden, source.alpha > 0.01 else { return }
        guard source.bounds.width > 0, source.bounds.height > 0 else { return }

        // PiP needs an active playback audio session before starting (the app
        // declares the `audio` background mode). Re-assert on every prepare since
        // the session can be deactivated while the player was idle or backgrounded.
        activateAudioSession()

        let contentSize = preferredPiPContentSize(for: source)

        if let controller, sourceView === source {
            // Same host container — keep the existing controller, just refresh the
            // preferred PiP content size in case the source view's aspect changed
            // (for example rotating between portrait and landscape).
            pipViewController?.preferredContentSize = contentSize
            controller.delegate = self
            isPossible = controller.isPictureInPicturePossible
            return
        }

        if controller != nil {
            teardownController()
        }

        let pipVC = AVPictureInPictureVideoCallViewController()
        pipVC.preferredContentSize = contentSize

        let contentSource = AVPictureInPictureController.ContentSource(
            activeVideoCallSourceView: source,
            contentViewController: pipVC
        )
        let pipController = AVPictureInPictureController(contentSource: contentSource)
        pipController.delegate = self
        pipController.canStartPictureInPictureAutomaticallyFromInline = wantsAutoStart

        pipViewController = pipVC
        controller = pipController
        sourceView = source
        observePictureInPicturePossible(pipController, force: true)
        tosPiPLog.notice(
            "[pip] prepared — source=\(String(describing: type(of: source)), privacy: .public) possible=\(self.isPossible, privacy: .public)"
        )
    }

    /// Enables/disables iOS's automatic PiP-on-background for the prepared
    /// controller. Ignored while PiP is active; the desired value is remembered
    /// and applied after PiP stops.
    func setAutoStart(_ on: Bool) {
        wantsAutoStart = on
        applyAutoStart()
    }

    private func applyAutoStart() {
        guard let controller, !isActive else { return }
        if controller.canStartPictureInPictureAutomaticallyFromInline != wantsAutoStart {
            controller.canStartPictureInPictureAutomaticallyFromInline = wantsAutoStart
        }
    }

    // MARK: - Start / stop

    /// Manual start for the in-app PiP button. Starts immediately when PiP is
    /// possible; otherwise waits for `isPictureInPicturePossible` to flip true
    /// (the video/layer may still be settling right after load or a transplant).
    func start() {
        guard let controller else {
            tosPiPLog.notice("[pip] start() ignored — no prepared controller")
            return
        }
        guard !isActive, !isStarting, !controller.isPictureInPictureActive else { return }
        isPossible = controller.isPictureInPicturePossible
        if controller.isPictureInPicturePossible {
            pendingStart = false
            isStarting = true
            tosPiPLog.notice("[pip] start() — starting PiP")
            controller.startPictureInPicture()
        } else {
            pendingStart = true
            observePictureInPicturePossible(controller, force: false)
            tosPiPLog.notice("[pip] start() deferred — waiting for isPictureInPicturePossible")
        }
    }

    /// Stops PiP if it is active or starting. No-op otherwise.
    func stop() {
        pendingStart = false
        guard let controller else { return }
        guard isActive || isStarting || controller.isPictureInPictureActive else { return }
        tosPiPLog.notice("[pip] stop() — stopping PiP")
        controller.stopPictureInPicture()
    }

    // MARK: - KVO

    private func observePictureInPicturePossible(_ pipController: AVPictureInPictureController, force: Bool) {
        if !force, pipPossibleObservation != nil {
            isPossible = pipController.isPictureInPicturePossible
            return
        }
        pipPossibleObservation?.invalidate()
        isPossible = pipController.isPictureInPicturePossible
        pipPossibleObservation = pipController.observe(\.isPictureInPicturePossible, options: [.new]) {
            [weak self] _, change in
            let possible = change.newValue ?? false
            Task { @MainActor [weak self] in
                self?.handlePictureInPicturePossibleChanged(possible)
            }
        }
    }

    private func handlePictureInPicturePossibleChanged(_ possible: Bool) {
        isPossible = possible
        guard possible, pendingStart, !isActive, !isStarting else { return }
        pendingStart = false
        guard let controller, controller.isPictureInPicturePossible, !controller.isPictureInPictureActive else { return }
        isStarting = true
        tosPiPLog.notice("[pip] isPictureInPicturePossible became true — starting deferred PiP")
        controller.startPictureInPicture()
    }

    // MARK: - AVKit delegate

    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            self.handleWillStartPictureInPicture()
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            self.handleDidStartPictureInPicture()
        }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        MainActor.assumeIsolated {
            self.handleFailedToStartPictureInPicture(error)
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            self.handleDidStopPictureInPicture()
        }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        // Restore the web view inline first (idempotent: didStop's call is then a
        // no-op), then report success. RESTORE_USER_INTERFACE asks the app to bring
        // the video's UI back before PiP finishes closing.
        // `completionHandler` is a non-Sendable escaping closure, so it must not be
        // captured by the `@MainActor` closure (Swift 6: "Sending
        // 'completionHandler' risks causing data races"). `assumeIsolated` runs
        // synchronously on this (main) thread, so calling the handler right after
        // the block still strictly follows the restore.
        MainActor.assumeIsolated {
            self.restoreWebViewInline()
        }
        completionHandler(true)
    }

    // MARK: - Delegate handling (main actor)

    private func handleWillStartPictureInPicture() {
        isStarting = false
        pendingStart = false
        isActive = true
        onActiveChange?(true)
        // Keep YouTube's page from seeing itself as hidden: set the hold flag before
        // the web view moves into the PiP window, so stateDetectionJS masks the
        // page-hidden events and the Document.prototype getters report visible.
        onHoldChange?(true)
        moveWebViewIntoPiPView()
        tosPiPLog.notice("[pip] willStartPictureInPicture")
    }

    private func handleDidStartPictureInPicture() {
        isStarting = false
        pendingStart = false
        isActive = true
        onActiveChange?(true)
        tosPiPLog.notice("[pip] didStartPictureInPicture")
    }

    private func handleFailedToStartPictureInPicture(_ error: Error) {
        isStarting = false
        pendingStart = false
        restoreWebViewInline()
        returnSuperview = nil
        isActive = false
        onActiveChange?(false)
        applyAutoStart()
        tosPiPLog.error(
            "[pip] failedToStartPictureInPicture: \(error.localizedDescription, privacy: .public)"
        )
    }

    private func handleDidStopPictureInPicture() {
        isStarting = false
        pendingStart = false
        restoreWebViewInline()
        returnSuperview = nil
        isActive = false
        onActiveChange?(false)
        applyAutoStart()
        tosPiPLog.notice("[pip] didStopPictureInPicture")
    }

    // MARK: - Web view transplant

    private func moveWebViewIntoPiPView() {
        guard let webView, let pipVC = pipViewController else { return }
        // Read `.view` once to ensure the PiP view controller's view is loaded before
        // sizing the web view to it. (`AVPictureInPictureVideoCallViewController.view`
        // is optional in the SDK, so it must be unwrapped before use.)
        guard let pipView = pipVC.view else { return }
        guard webView.superview !== pipView else { return }
        // Remember where the web view came from (full-screen container or in-app
        // mini-player container) so it can be put back inline after PiP.
        returnSuperview = webView.superview
        webView.removeFromSuperview()
        // The host container uses Auto Layout constraints; switch to frame/autoresizing
        // for the PiP view controller's view so the web view fills it.
        webView.translatesAutoresizingMaskIntoConstraints = true
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.frame = pipView.bounds
        pipView.addSubview(webView)
    }

    private func restoreWebViewInline() {
        // Clear the hold flag regardless of whether the web view moved into PiP, so
        // a failed start can never leave the page permanently masked.
        onHoldChange?(false)
        guard let webView, let pipVC = pipViewController else {
            returnSuperview = nil
            return
        }
        guard webView.superview === pipVC.view else {
            returnSuperview = nil
            return
        }
        let target = returnSuperview
        returnSuperview = nil
        webView.removeFromSuperview()
        guard let target, target.window != nil else {
            tosPiPLog.notice("[pip] restoring webView — host container unavailable")
            return
        }
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.autoresizingMask = []
        target.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: target.topAnchor),
            webView.bottomAnchor.constraint(equalTo: target.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: target.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: target.trailingAnchor),
        ])
        tosPiPLog.notice("[pip] restored webView into host container")
    }

    // MARK: - Helpers

    /// PiP window size matching the source view's aspect ratio: portrait Shorts
    /// content gets a portrait PiP window, landscape video a landscape one. The
    /// aspect is clamped to [0.25, 4.0] so extreme layouts do not produce absurd
    /// windows, and degenerate (zero-sized) bounds fall back to 16:9 (1920×1080).
    private func preferredPiPContentSize(for source: UIView) -> CGSize {
        let width = source.bounds.width
        let height = source.bounds.height
        guard width > 0, height > 0 else {
            return CGSize(width: 1920, height: 1080)
        }
        let aspect = width / max(height, 1)
        let clampedAspect = min(max(aspect, 0.25), 4.0)
        return CGSize(width: 1920, height: max(200, (1920 / clampedAspect).rounded()))
    }

    private func activateAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            tosPiPLog.error("[pip] audioSession failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func teardownController() {
        // Clear the page hold flag and remove the chrome-hiding style element.
        onHoldChange?(false)
        pipPossibleObservation?.invalidate()
        pipPossibleObservation = nil
        controller?.delegate = nil
        controller = nil
        pipViewController = nil
        sourceView = nil
        isPossible = false
        pendingStart = false
        isStarting = false
        returnSuperview = nil
    }
}

// MARK: - TOSPlayerViewModel + Picture in Picture

extension TOSPlayerViewModel {

    /// Lazily creates the per-view-model PiP controller and wires its callbacks
    /// (observable active flag + iframe hold flag).
    func pictureInPictureControllerIfNeeded() -> TOSWebViewPictureInPictureController {
        if let existing = pictureInPictureController {
            return existing
        }
        let newController = TOSWebViewPictureInPictureController(webView: webView)
        newController.onActiveChange = { [weak self] active in
            self?.isPictureInPictureActive = active
        }
        newController.onHoldChange = { [weak self] hold in
            // One idempotent eval per transition: sets the page-visibility hold flag
            // and hides YouTube's in-player chrome/overlays while PiP is active, so
            // the small PiP window shows only the video. The style element is removed
            // again when PiP stops. Wrapped in try/catch so a DOM hiccup can never
            // break the hold flag update.
            let holdLiteral = hold ? "true" : "false"
            let js = """
                (function() {
                    try {
                        window.__tufeinPiPHold = \(holdLiteral);
                        var id = '__tufein_pip_style';
                        var el = document.getElementById(id);
                        if (\(holdLiteral)) {
                            if (!el) {
                                el = document.createElement('style');
                                el.id = id;
                                el.textContent = '.ytp-chrome-top,.ytp-chrome-bottom,.ytp-gradient-top,.ytp-gradient-bottom,.ytp-pause-overlay,.ytp-endscreen-content,.ytp-ce-element,.ytp-cards-teaser,.ytp-paid-content-overlay,.ytp-ad-overlay-container{display:none!important}';
                                (document.head || document.documentElement).appendChild(el);
                            }
                        } else if (el) {
                            el.remove();
                        }
                    } catch (e) {}
                })();
                """
            self?.eval("pipHold", js)
        }
        pictureInPictureController = newController
        return newController
    }

    /// Called from `TOSPlayerStateStore`'s willResignActive observer. Prepares the
    /// AVKit PiP controller and enables auto-start-from-inline; iOS itself starts
    /// the system PiP window as the app backgrounds — no explicit start and no JS
    /// presentation-mode call (which WebKit rejects without a user gesture).
    func preparePictureInPictureForBackground() {
        guard settings.pipEnabled else { return }
        guard !isPictureInPictureActive else { return }
        guard isReady, playerState == .playing || playerState == .buffering else { return }
        didAutoEnterPictureInPicture = true
        let controller = pictureInPictureControllerIfNeeded()
        controller.prepare()
        controller.setAutoStart(true)
        tosPiPLog.notice(
            "[pip] willResignActive — prepared auto-PiP (possible=\(controller.isPossible, privacy: .public))"
        )
    }

    /// Manual toggle for the player's PiP button.
    func togglePictureInPicture() {
        if isPictureInPictureActive || (pictureInPictureController?.isActiveOrStarting ?? false) {
            didAutoEnterPictureInPicture = false
            pictureInPictureController?.stop()
            return
        }
        // Gate on readiness: the hold-flag eval targets `embedFrameInfo` (the embed
        // iframe). Starting before the iframe frame is captured would land the eval
        // in the wrapper main frame and leave YouTube's page unmasked.
        guard isReady, embedFrameInfo != nil else {
            tosPiPLog.notice("[pip] PiP button ignored — player not ready yet")
            return
        }
        let controller = pictureInPictureControllerIfNeeded()
        controller.prepare()
        controller.start()
        tosPiPLog.notice("[pip] PiP button tapped (possible=\(controller.isPossible, privacy: .public))")
    }

    /// Called when the app becomes active again (TOSPlayerStateStore observer).
    /// Stop PiP whenever it is active — whether it auto-started on leaving the app
    /// or the user started it manually from the player — so the video always
    /// returns inline into the player when the app reopens. Clears both PiP flags.
    func handleAppBecameActiveFromBackground() {
        let wasAutoStarted = didAutoEnterPictureInPicture
        let wasActive = isPictureInPictureActive || (pictureInPictureController?.isActiveOrStarting ?? false)
        didAutoEnterPictureInPicture = false
        if wasActive {
            tosPiPLog.notice(
                "[pip] app active again — stopping \(wasAutoStarted ? "auto-started" : "manually started", privacy: .public) PiP to return inline"
            )
            pictureInPictureController?.stop()
        } else if wasAutoStarted {
            tosPiPLog.notice("[pip] app active again — clearing auto-PiP arm (PiP never started)")
        }
        isPictureInPictureActive = false
    }

    /// Explicitly leave PiP (stop / cancel / swipe to another video).
    func exitPictureInPictureIfActive() {
        didAutoEnterPictureInPicture = false
        pictureInPictureController?.stop()
    }

    /// Keeps `canStartPictureInPictureAutomaticallyFromInline` in sync with the
    /// current playback state and the user's PiP setting. Called on state changes,
    /// settings updates, and when the app is about to resign active.
    func syncAutoStart() {
        let on = settings.pipEnabled && isReady && (playerState == .playing || playerState == .buffering)
        if on {
            let controller = pictureInPictureControllerIfNeeded()
            controller.prepare()
            controller.setAutoStart(true)
        } else {
            pictureInPictureController?.setAutoStart(false)
        }
    }
}
#endif  // os(iOS)
