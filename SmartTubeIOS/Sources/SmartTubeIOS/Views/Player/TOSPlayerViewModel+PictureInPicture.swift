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
    /// Whether the embed was playing/buffering when PiP started, so PiP start and
    /// stop/restore can auto-resume playback without a user tap. Captured once at
    /// willStart; start-time resume reads it without consuming it, restore consumes it.
    private var wasPlayingWhenPiPStarted = false
    /// True once this controller has activated the shared audio session. Guards
    /// against re-running setCategory/setActive on every prepare(): syncAutoStart
    /// runs prepare() on every playback state change, and re-activating an already
    /// active session on the main thread renegotiates WebKit's media route — on
    /// device that stalls the embed (readyState drops, state flips buffering,
    /// which triggers the next state change, which re-activates… see device log
    /// loop with SessionCore main-thread warnings at t=0). Reset on teardown and
    /// on audio interruptions so the next real start re-activates exactly once.
    private var didActivateAudioSession = false
    private var audioInterruptionObserver: NSObjectProtocol?
    private var mediaServicesResetObserver: NSObjectProtocol?
    /// Set when the PiP view controller's view has no window yet at willStart, so
    /// the WKWebView transplant is deferred until didStart (when the PiP window exists).
    private var pendingTransplant = false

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
    /// iframe. This is the *visibility* hold only: it is armed early (while PiP
    /// auto-start is armed, before the app backgrounds) so YouTube's page already
    /// reports visible when WebKit flips the document hidden. It is intentionally
    /// separate from the chrome-hide style, which applies only while PiP is active.
    var onVisibilityHoldChange: (@MainActor (Bool) -> Void)?
    /// Called on the main actor ONLY while PiP is active: true at willStart adds
    /// the chrome-hiding style element, false at didStop/failure/teardown removes it.
    var onChromeHiddenChange: (@MainActor (Bool) -> Void)?
    /// Queries the view model's playback state at willStart (playing/buffering).
    var isPlaybackActiveProvider: (@MainActor () -> Bool)?
    /// Asks the view model to unsuspend media and call play() when PiP stops while
    /// playback was active at willStart.
    var onResumeInlineAfterPiP: (@MainActor () -> Void)?
    /// Asks the view model to resume playback while PiP is active (after the PiP
    /// transplant suspended WebKit media at start). Does not consume the restore flag.
    var onResumePlaybackRequested: (@MainActor () -> Void)?

    /// Last hold value actually requested from the view model for the current embed
    /// document. Dedupes per-state-change `syncAutoStart` calls; invalidated on bridge
    /// "ready" because an iframe reload (e.g. stuck-buffering `location.reload()`)
    /// resets `window.__tufeinPiPHold` in the new document.
    private var lastRequestedVisibilityHold: Bool?

    /// Applies the early page-visibility hold flag via `onVisibilityHoldChange`.
    /// Called by the view model whenever PiP is armed/disarmed (not only at willStart).
    /// Deduped: only issues the `pipHold` eval when the desired value changes.
    func setVisibilityHold(_ hold: Bool) {
        guard lastRequestedVisibilityHold != hold else { return }
        lastRequestedVisibilityHold = hold
        onVisibilityHoldChange?(hold)
    }

    /// Clears the visibility-hold dedupe cache after the embed document reloads, so
    /// the next `setVisibilityHold` re-applies `window.__tufeinPiPHold` in the new
    /// iframe (called from the bridge "ready" handler before `syncAutoStart()`).
    func invalidateVisibilityHoldCache() {
        lastRequestedVisibilityHold = nil
    }

    init(webView: WKWebView) {
        self.webView = webView
        super.init()
        // The system deactivates the shared session on interruption (e.g. a call);
        // clear the activation guard so the next PiP start re-activates it once.
        audioInterruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self,
                    let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                    let type = AVAudioSession.InterruptionType(rawValue: raw),
                    type == .began
                else { return }
                self.didActivateAudioSession = false
            }
        }
        // Media daemon reset recreates the session with defaults; clear the guard
        // so the next PiP start re-configures and re-activates (Unwatched pattern).
        mediaServicesResetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.didActivateAudioSession = false
            }
        }
    }

    deinit {
        if let audioInterruptionObserver {
            NotificationCenter.default.removeObserver(audioInterruptionObserver)
        }
        if let mediaServicesResetObserver {
            NotificationCenter.default.removeObserver(mediaServicesResetObserver)
        }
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

        let contentSize = preferredPiPContentSize(for: source)

        if let controller, sourceView === source {
            // Same host container — keep the existing controller. prepare() runs on
            // every playback state change via syncAutoStart, so only touch the PiP
            // view controller when the computed aspect actually changed (e.g.
            // rotating portrait/landscape) and never reassign an unchanged delegate.
            if pipViewController?.preferredContentSize != contentSize {
                pipViewController?.preferredContentSize = contentSize
            }
            if (controller.delegate as? TOSWebViewPictureInPictureController) !== self {
                controller.delegate = self
            }
            isPossible = controller.isPictureInPicturePossible
            return
        }

        if controller != nil {
            teardownController()
        }

        // PiP needs an active playback audio session before starting (the app
        // declares the `audio` background mode). Activate only on the (re)build
        // path, and only once (see didActivateAudioSession): prepare() also runs
        // on every playback state change via syncAutoStart, and re-activating an
        // already-active session stalls the embed in a buffering loop on device.
        activateAudioSession()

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
        // the block still strictly follows the restore/resume.
        MainActor.assumeIsolated {
            self.restoreWebViewInline()
            self.resumeInlinePlaybackIfNeeded()
        }
        completionHandler(true)
    }

    // MARK: - Delegate handling (main actor)

    private func handleWillStartPictureInPicture() {
        isStarting = false
        pendingStart = false
        isActive = true
        // Re-assert the playback audio session right before PiP starts; the app may
        // have been backgrounded or the session may have been deactivated while idle.
        activateAudioSession()
        // Capture whether playback was active NOW so stop/restore can auto-resume
        // inline without a user tap.
        wasPlayingWhenPiPStarted = isPlaybackActiveProvider?() ?? false
        onActiveChange?(true)
        // Hide YouTube's in-player chrome/overlays ONLY while PiP is active; the
        // page-visibility hold flag was already armed early by the view model.
        onChromeHiddenChange?(true)
        pendingTransplant = false
        _ = moveWebViewIntoPiPView()
        // Transplanting the web view (plus backgrounding) can suspend WebKit media;
        // unsuspend and resume playback so the PiP window shows a playing video.
        unsuspendAndResumePlaybackForPiP()
        tosPiPLog.notice(
            "[pip] willStartPictureInPicture (wasPlaying=\(self.wasPlayingWhenPiPStarted, privacy: .public) deferredTransplant=\(self.pendingTransplant, privacy: .public))"
        )
    }

    private func handleDidStartPictureInPicture() {
        isStarting = false
        pendingStart = false
        isActive = true
        if pendingTransplant {
            // willStart ran before the PiP view had a window; move the web view now
            // that the PiP window is on screen, then resume media after the move.
            let moved = moveWebViewIntoPiPView()
            tosPiPLog.notice(
                "[pip] didStart deferred transplant moved=\(moved, privacy: .public)"
            )
        }
        unsuspendAndResumePlaybackForPiP()
        onActiveChange?(true)
        tosPiPLog.notice("[pip] didStartPictureInPicture")
    }

    /// Schedules `webView.setAllMediaPlaybackSuspended(false)` and, if playback was
    /// active when PiP started, asks the view model to call play(). Reads (does not
    /// consume) `wasPlayingWhenPiPStarted` so the restore path still auto-resumes.
    private func unsuspendAndResumePlaybackForPiP() {
        Task { @MainActor [weak self] in
            guard let self, let webView = self.webView else { return }
            await webView.setAllMediaPlaybackSuspended(false)
            guard self.isActive, self.wasPlayingWhenPiPStarted else { return }
            self.onResumePlaybackRequested?()
        }
    }

    private func handleFailedToStartPictureInPicture(_ error: Error) {
        isStarting = false
        pendingStart = false
        pendingTransplant = false
        restoreWebViewInline()
        wasPlayingWhenPiPStarted = false
        onChromeHiddenChange?(false)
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
        pendingTransplant = false
        restoreWebViewInline()
        resumeInlinePlaybackIfNeeded()
        onChromeHiddenChange?(false)
        returnSuperview = nil
        isActive = false
        onActiveChange?(false)
        applyAutoStart()
        tosPiPLog.notice("[pip] didStopPictureInPicture")
    }

    /// If playback was active when PiP started, ask the view model to unsuspend the
    /// web view's media and call play() so playback resumes inline without a tap.
    /// Consumes `wasPlayingWhenPiPStarted` so restoreDelegate + didStop don't double-fire.
    private func resumeInlinePlaybackIfNeeded() {
        guard wasPlayingWhenPiPStarted else { return }
        wasPlayingWhenPiPStarted = false
        onResumeInlineAfterPiP?()
    }

    // MARK: - Web view transplant

    /// Moves the WKWebView into the PiP view controller's view. Returns true when the
    /// web view is in the PiP view, false when the PiP view has no window yet (sets
    /// `pendingTransplant` so didStart retries) or the move was not possible.
    private func moveWebViewIntoPiPView() -> Bool {
        guard let webView, let pipVC = pipViewController else { return false }
        // Ensure the PiP view controller's view is loaded before checking its window
        // and sizing the web view to it.
        pipVC.loadViewIfNeeded()
        guard let pipView = pipVC.view else { return false }
        guard webView.superview !== pipView else {
            pendingTransplant = false
            return true
        }
        // At willStart the PiP window may not exist yet; moving the web view into a
        // detached view would make WebKit mark the page hidden. Defer to didStart.
        guard pipView.window != nil else {
            pendingTransplant = true
            return false
        }
        pendingTransplant = false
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
        return true
    }

    private func restoreWebViewInline() {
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
        // Re-attach whenever the host container still exists, even if it is not in
        // a window right now — otherwise the web view is left with no superview and
        // can be dropped when the app is backgrounded/switching back.
        guard let target else {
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
        // Once-only per controller lifetime (reset on teardown/interruption):
        // repeating setCategory/setActive on an already-active session stalls
        // WebKit media on device (state oscillation 1↔3 at t=0 with SessionCore
        // main-thread warnings — see didActivateAudioSession's doc comment).
        guard !didActivateAudioSession else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
            didActivateAudioSession = true
        } catch {
            tosPiPLog.error("[pip] audioSession failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func teardownController() {
        // Remove the chrome-hiding style element (if any). The visibility hold flag
        // is owned by the view model's arming state and is not cleared here.
        onChromeHiddenChange?(false)
        wasPlayingWhenPiPStarted = false
        pendingTransplant = false
        didActivateAudioSession = false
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

    /// Lazily creates the per-view-model PiP controller and wires its callbacks:
    /// - active state → observable `isPictureInPictureActive`
    /// - visibility hold → `window.__tufeinPiPHold` only (armed early, pre-background)
    /// - chrome style → YouTube chrome hidden only while PiP is active
    /// - playback activity query + inline resume after PiP stops
    func pictureInPictureControllerIfNeeded() -> TOSWebViewPictureInPictureController {
        if let existing = pictureInPictureController {
            return existing
        }
        let newController = TOSWebViewPictureInPictureController(webView: webView)
        newController.onActiveChange = { [weak self] active in
            self?.isPictureInPictureActive = active
        }
        newController.onVisibilityHoldChange = { [weak self] hold in
            self?.applyPageVisibilityHold(hold)
        }
        newController.onChromeHiddenChange = { [weak self] hidden in
            self?.applyPageChromeHidden(hidden)
        }
        newController.isPlaybackActiveProvider = { [weak self] in
            guard let self else { return false }
            return self.playerState == .playing || self.playerState == .buffering
        }
        newController.onResumeInlineAfterPiP = { [weak self] in
            self?.resumePlaybackForPiP()
        }
        newController.onResumePlaybackRequested = { [weak self] in
            self?.resumePlaybackForPiP()
        }
        pictureInPictureController = newController
        return newController
    }

    /// Visibility hold eval: sets ONLY `window.__tufeinPiPHold` in the embed iframe.
    /// Driven by PiP arming (syncAutoStart / prepareForBackground / manual toggle /
    /// pause disarm), never by the PiP start/stop lifecycle itself.
    private func applyPageVisibilityHold(_ hold: Bool) {
        eval(
            "pipHold",
            hold ? "window.__tufeinPiPHold = true;" : "window.__tufeinPiPHold = false;"
        )
    }

    /// Chrome-hide style eval: adds/removes a style element hiding YouTube's
    /// in-player chrome/overlays. Applied ONLY while PiP is active. Wrapped in
    /// try/catch so a DOM hiccup can never break anything else.
    private func applyPageChromeHidden(_ hidden: Bool) {
        let hiddenLiteral = hidden ? "true" : "false"
        let js = """
            (function() {
                try {
                    var id = '__tufein_pip_style';
                    var el = document.getElementById(id);
                    if (\(hiddenLiteral)) {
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
        eval("pipChromeStyle", js)
    }

    /// Called from `TOSPlayerStateStore`'s willResignActive observer. Prepares the
    /// AVKit PiP controller, enables auto-start-from-inline, and arms the early
    /// page-visibility hold; iOS itself starts the system PiP window as the app
    /// backgrounds — no explicit start and no JS presentation-mode call (which
    /// WebKit rejects without a user gesture).
    func preparePictureInPictureForBackground() {
        guard settings.pipEnabled else { return }
        guard !isPictureInPictureActive else { return }
        guard isReady, playerState == .playing || playerState == .buffering else { return }
        didAutoEnterPictureInPicture = true
        let controller = pictureInPictureControllerIfNeeded()
        controller.prepare()
        controller.setAutoStart(true)
        controller.setVisibilityHold(true)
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
        // Arm the visibility hold BEFORE starting PiP so the flag is already set
        // before WebKit can flip the page hidden.
        controller.setVisibilityHold(true)
        controller.start()
        tosPiPLog.notice("[pip] PiP button tapped (possible=\(controller.isPossible, privacy: .public))")
    }

    /// Called when the app becomes active again (TOSPlayerStateStore observer).
    /// Does NOT stop PiP: stop/restore is driven solely by AVKit delegate callbacks
    /// (Element X pattern), so this cannot race the restore delegate. Clears the
    /// auto-arm flag, lifts WebKit's media suspension, and resumes inline playback
    /// only when PiP is not active and playback was playing/buffering.
    func handleAppBecameActiveFromBackground() {
        let wasAutoArmed = didAutoEnterPictureInPicture
        didAutoEnterPictureInPicture = false
        let pipActive = isPictureInPictureActive || (pictureInPictureController?.isActiveOrStarting ?? false)
        tosPiPLog.notice(
            "[pip] app became active — PiP stays AVKit-driven (active=\(pipActive, privacy: .public), autoArmed=\(wasAutoArmed, privacy: .public))"
        )
        let shouldResumeInline = !pipActive && (playerState == .playing || playerState == .buffering)
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.webView.setAllMediaPlaybackSuspended(false)
            if shouldResumeInline, !self.isPictureInPictureActive {
                self.play()
            }
        }
    }

    /// Called by the PiP controller during PiP start (after the web view transplant /
    /// backgrounding may have suspended WebKit media) and on PiP stop/restore while
    /// playback was active at willStart: unsuspend media and call play() so playback
    /// resumes without a user tap.
    func resumePlaybackForPiP() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.webView.setAllMediaPlaybackSuspended(false)
            self.play()
        }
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
            // Arm the page-visibility hold EARLY (while PiP is merely armed) so
            // YouTube already sees the page as visible when WebKit hides it on
            // backgrounding, closing the willStart eval race.
            controller.setVisibilityHold(true)
        } else {
            pictureInPictureController?.setAutoStart(false)
            let isActiveOrStarting =
                isPictureInPictureActive || (pictureInPictureController?.isActiveOrStarting ?? false)
            if !isActiveOrStarting {
                pictureInPictureController?.setVisibilityHold(false)
            }
        }
    }
}
#endif  // os(iOS)
