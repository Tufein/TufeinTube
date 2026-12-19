import Foundation

#if os(iOS)
import AVFoundation
import AVKit
import SmartTubeIOSCore
import UIKit
import WebKit
import os

private let shortsPiPLog = Logger(subsystem: appSubsystem, category: "ShortsPlayer")

// MARK: - Shorts Picture in Picture (iOS, W11)
//
// Shorts top-zone swipe-down (W7: dismisses to the presenting tab) now opens a
// portrait PiP pop-up first; the W7 dismiss remains the fallback when PiP
// cannot start now. This controller transplants the TOS pattern
// (`TOSWebViewPictureInPictureController` in
// `TOSPlayerViewModel+PictureInPicture.swift`): an AVKit video-call PiP
// controller (`AVPictureInPictureVideoCallViewController` + a content source
// built from the ACTIVE web view's host view as the active video-call source
// view) whose view visibly hosts the live WKWebView while PiP is up, then
// restores it inline on stop/restore. There is deliberately NO JavaScript PiP
// path here (unlike TOS's manual button, whose primary path is
// `video.requestPictureInPicture()` with this transplant as fallback):
//
// - `ShortsEmbedJS` has no `pipChange` bridge reporting and no frame-targeted
//   enter script, and `playerControlsHiderJS` hides the embed's native
//   controls. Adding a JS enter would require JS changes outside this task's
//   exclusive files.
// - `ShortsEmbedJS` also has no equivalent of TOS's always-on
//   `blockVisibilityChangeScript` / `window.__tufeinPiPHold` visibility
//   masking (`TOSPlayerStateDetectionJS`). The Shorts `stateDetectionJS`
//   poll classifies state purely from `<video>` paused/ended/readyState, so
//   there is no page-side pause-on-hidden handler to fight the transplant;
//   the WebKit media suspension a reparent/background can cause is handled
//   Swift-side instead (unsuspend + `play()` re-asserted after the move,
//   mirroring TOS). If device verification shows YouTube pausing or freezing
//   the embed during the Shorts PiP transplant, the precise JS follow-up is
//   to port TOS's `blockVisibilityChangeScript` into `ShortsEmbedJS` at
//   document start (after `webkitHiderJS`, every frame) — documented here
//   instead of editing that non-exclusive file.
//
// Honest gating, mirroring TOS W8's `startPictureInPicturePopup()`: the
// caller `prepare()`s, samples `isPictureInPicturePossible` right now, and
// issues exactly one `startPictureInPicture()` only when possible now. There
// is NO deferred start parked on KVO (contrast TOS's manual-button `start()`,
// which defers): if PiP is not possible at release, the caller falls back to
// the W7 dismiss synchronously. Success is read back from `isActiveOrStarting`
// after the single attempt, never assumed.
//
// ADR-0008 stays in force: this transplants the ONE active Shorts WKWebView
// (the same instance `ShortsEmbedPlayerViewModel` keeps visible for the whole
// session) and never promotes, pre-warms, or even prepares a standby VM —
// `startShortsPiPPopup()` refuses standby VMs before creating anything here,
// and `ShortsPiPStartReducer` pins that as a pure rule. The #279 history is
// the reason for the care below (and for device verification, see the task
// report): standby promotion reparented a web view decoded in a hidden host
// into the visible one and went solid black on device. The TOS transplant
// differs in the load-bearing ways this controller copies: the source web
// view is the actually-rendering, in-window one; the move into the PiP view
// is deferred until that view has a window (`pendingTransplant` → didStart);
// the return host is retained strongly and restored with constraints exactly
// mirroring `ShortsTOSWebView.attach` (safe-area top anchor included); and
// media is unsuspended + play re-asserted after every move. A failed start
// restores the web view inline with playback untouched, so the worst
// synchronous outcome is today's dismiss and the worst asynchronous outcome
// is staying full-screen — W11 never navigates anywhere on failure (Shorts
// has no mini-player landing; the view stays presented underneath PiP so
// tap-to-restore can return the web view to its host).
//
// Simulator limitation (unchanged): the Simulator cannot run PiP (and cannot
// decode VP9/AV1 Shorts at all), so `isPictureInPictureSupported()` is false
// there and every swipe takes the dismiss fallback. Real verification needs
// a physical device.
//
// Main-actor isolated, like the TOS controller: AVKit delegate callbacks are
// `nonisolated` and hop back with `MainActor.assumeIsolated` (AVKit delivers
// them on the main thread); `@unchecked Sendable` permits capturing `self` in
// those closures under Swift 6 (same pattern as the TOS controller).
// One log line per transition under the existing Shorts `[vmN] [pip]`
// prefix (category `ShortsPlayer`): start attempt (view model), willStart,
// restore-tap, didStop close, failedToStart.
@MainActor
final class ShortsPiPController: NSObject, AVPictureInPictureControllerDelegate, @unchecked Sendable {

    /// The ACTIVE Shorts web view shown in PiP. Weak: the view model owns it.
    weak var webView: WKWebView?
    /// Strong: the AVKit content source keeps only a weak reference in some
    /// iOS versions, and this view hosts the transplanted web view.
    private(set) var pipViewController: AVPictureInPictureVideoCallViewController?
    private(set) var avkitController: AVPictureInPictureController?
    /// True once AVKit reports PiP has started (until stop/failure).
    private(set) var isActive = false
    /// True between the single `startPictureInPicture()` call and AVKit's
    /// first callback. Never parked waiting for possibility.
    private(set) var isStarting = false
    /// `avkitController.isPictureInPicturePossible`, sampled synchronously at
    /// `prepare()`/`start()` (no KVO — there is no deferred start to drive).
    private(set) var isPossible = false
    /// The host view handed to the content source as the active video-call
    /// source view (the Shorts web view's container). Weak; identity-compared
    /// on re-prepare.
    private weak var sourceView: UIView?
    /// The web view's host container before transplant, retained strongly
    /// while PiP is active so SwiftUI rebuilds cannot deallocate it and
    /// orphan the web view. Cleared on stop/failure (after restore).
    private var returnSuperview: UIView?
    /// Set when the PiP view had no window at willStart; the transplant is
    /// retried at didStart, when the PiP window exists.
    private var pendingTransplant = false
    /// Whether playback was active at willStart, so restore can auto-resume
    /// without a tap. Consumed by the restore path exactly once.
    private var wasPlayingWhenPiPStarted = false
    /// True when the session ends via tap-to-restore (`restoreUserInterface…`
    /// runs before didStop) rather than the PiP close button. didStop checks
    /// it: restore → web view already inline + resumed, log nothing more;
    /// close → stop playback through the existing `stop()` path.
    private var restoreWasRequested = false
    /// Once-only audio-session activation guard (mirrors TOS: re-activating an
    /// already-active session on every prepare stalls WebKit media). Reset on
    /// interruption / media-services reset so the next start re-activates once.
    private var didActivateAudioSession = false
    /// Tokens for audio-session observers removed from nonisolated `deinit`.
    nonisolated(unsafe) private var audioInterruptionObserver: NSObjectProtocol?
    nonisolated(unsafe) private var mediaServicesResetObserver: NSObjectProtocol?

    /// True while PiP is active or the single start attempt is in flight.
    var isActiveOrStarting: Bool {
        isActive || isStarting || (avkitController?.isPictureInPictureActive ?? false)
    }

    /// Session phase for `ShortsPiPStartReducer.decision(...)`.
    var phase: ShortsPiPPhase {
        ShortsPiPPhase.phase(isActive: isActive, isStarting: isStarting)
    }

    /// Prefix tag (`vmN`) for the one-line-per-transition `[pip]` logs.
    var logTagProvider: (@MainActor () -> String)?

    private var logTag: String { logTagProvider?() ?? "vm?" }

    /// Called on the main actor when `isActive` changes; the view model mirrors
    /// it into its observable PiP-active property.
    var onActiveChange: (@MainActor (Bool) -> Void)?
    /// Queries playback activity at willStart (playing/buffering).
    var isPlaybackActiveProvider: (@MainActor () -> Bool)?
    /// Asks the view model to call play() while PiP is active, after the
    /// transplant unsuspended WebKit media. Does not consume the restore flag.
    var onResumePlaybackRequested: (@MainActor () -> Void)?
    /// Asks the view model to unsuspend + play() when tap-to-restore put the
    /// web view back inline and playback was active at willStart.
    var onResumeInlineAfterPiP: (@MainActor () -> Void)?
    /// Asks the view model to stop playback cleanly when the user closes PiP
    /// with its close button (didStop without a preceding restore). Wired to
    /// the existing `stop()` path (pause + saveProgress).
    var onPiPClosed: (@MainActor () -> Void)?

    init(webView: WKWebView) {
        self.webView = webView
        super.init()
        let existing = AVAudioSession.sharedInstance()
        if existing.category == .playback, existing.mode == .moviePlayback {
            didActivateAudioSession = true
        }
        audioInterruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let began = raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began
            guard began else { return }
            MainActor.assumeIsolated {
                self?.didActivateAudioSession = false
            }
        }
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

    /// Builds (or reuses) the AVKit controller for the web view's current host
    /// container. Safe to call repeatedly; no-ops while PiP is active, when
    /// PiP is unsupported, or when the source view is not a visible in-window
    /// non-zero-bounds view (AVKit requires all of those). The PiP content size
    /// comes from the source's actual frame, so the 9:16-ish Shorts surface
    /// yields a portrait PiP window.
    func prepare() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        guard !isActive, !(avkitController?.isPictureInPictureActive ?? false) else { return }
        guard let webView else { return }
        guard let source = webView.superview else { return }
        guard source.window != nil, !source.isHidden, source.alpha > 0.01 else { return }
        guard source.bounds.width > 0, source.bounds.height > 0 else { return }

        let contentSize = ShortsPiPContentSizePolicy.size(
            width: source.bounds.width, height: source.bounds.height)

        if let avkitController, sourceView === source {
            if pipViewController?.preferredContentSize != contentSize {
                pipViewController?.preferredContentSize = contentSize
            }
            if (avkitController.delegate as? ShortsPiPController) !== self {
                avkitController.delegate = self
            }
            isPossible = avkitController.isPictureInPicturePossible
            return
        }

        if avkitController != nil {
            teardownController()
        }

        activateAudioSession()

        let pipVC = AVPictureInPictureVideoCallViewController()
        pipVC.preferredContentSize = contentSize

        let contentSource = AVPictureInPictureController.ContentSource(
            activeVideoCallSourceView: source,
            contentViewController: pipVC
        )
        let newController = AVPictureInPictureController(contentSource: contentSource)
        newController.delegate = self
        // The gesture release starts PiP explicitly; never also auto-start on
        // backgrounding (a prepared video-call controller must not surprise-start).
        newController.canStartPictureInPictureAutomaticallyFromInline = false

        pipViewController = pipVC
        avkitController = newController
        sourceView = source
        isPossible = newController.isPictureInPicturePossible
    }

    // MARK: - Start / stop

    /// Issues the single programmatic start, only when PiP is possible RIGHT
    /// NOW. Never parks a deferred start: when not possible it returns `false`
    /// and the caller falls back to the W7 dismiss. The caller reads success
    /// back from `isActiveOrStarting`, not from this return value.
    @discardableResult
    func start() -> Bool {
        guard let avkitController else { return false }
        guard !isActive, !isStarting, !avkitController.isPictureInPictureActive else { return false }
        isPossible = avkitController.isPictureInPicturePossible
        guard isPossible else { return false }
        isStarting = true
        avkitController.startPictureInPicture()
        return true
    }

    /// Stops PiP if active or starting. No-op otherwise.
    func stop() {
        guard let avkitController else { return }
        guard isActive || isStarting || avkitController.isPictureInPictureActive else { return }
        avkitController.stopPictureInPicture()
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
        // `completionHandler` is non-Sendable and must not be captured by a
        // MainActor closure (Swift 6); `assumeIsolated` runs synchronously on
        // this main thread, so calling it right after strictly follows the
        // restore/resume (same pattern as the TOS controller).
        MainActor.assumeIsolated {
            self.restoreWasRequested = true
            self.restoreWebViewInline()
            self.resumeInlinePlaybackIfNeeded()
            shortsPiPLog.notice(
                "[\(self.logTag, privacy: .public)] [pip] restore — webview returned inline"
            )
        }
        completionHandler(true)
    }

    // MARK: - Delegate handling (main actor)

    private func handleWillStartPictureInPicture() {
        isStarting = false
        isActive = true
        restoreWasRequested = false
        activateAudioSession()
        wasPlayingWhenPiPStarted = isPlaybackActiveProvider?() ?? false
        onActiveChange?(true)
        pendingTransplant = false
        let moved = moveWebViewIntoPiPView()
        unsuspendAndResumePlaybackForPiP()
        shortsPiPLog.notice(
            "[\(self.logTag, privacy: .public)] [pip] willStart — transplanted=\(moved, privacy: .public) wasPlaying=\(self.wasPlayingWhenPiPStarted, privacy: .public)"
        )
    }

    private func handleDidStartPictureInPicture() {
        isStarting = false
        isActive = true
        if pendingTransplant {
            // willStart ran before the PiP view had a window; move the web
            // view now that the PiP window is on screen, then resume media.
            let moved = moveWebViewIntoPiPView()
            unsuspendAndResumePlaybackForPiP()
            shortsPiPLog.notice(
                "[\(self.logTag, privacy: .public)] [pip] didStart deferred transplant moved=\(moved, privacy: .public)"
            )
        }
        onActiveChange?(true)
    }

    /// Schedules `setAllMediaPlaybackSuspended(false)` and, if playback was
    /// active at willStart, asks the view model to call play(). Reads (does
    /// not consume) `wasPlayingWhenPiPStarted` so restore still auto-resumes.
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
        pendingTransplant = false
        restoreWebViewInline()
        wasPlayingWhenPiPStarted = false
        restoreWasRequested = false
        returnSuperview = nil
        isActive = false
        onActiveChange?(false)
        // Playback was never stopped during the attempt and Shorts was never
        // dismissed, so staying full-screen IS the fallback landing: one line.
        shortsPiPLog.error(
            "[\(self.logTag, privacy: .public)] [pip] failedToStart — webview restored inline, Shorts stays full-screen: \(error.localizedDescription, privacy: .public)"
        )
    }

    private func handleDidStopPictureInPicture() {
        isStarting = false
        pendingTransplant = false
        let wasRestore = restoreWasRequested
        restoreWasRequested = false
        restoreWebViewInline()
        if wasRestore {
            // Tap-to-restore already logged its one line and resumed inline
            // in the restore delegate; didStop adds nothing (no second resume,
            // no stop) — the consumed `wasPlayingWhenPiPStarted` guards it too.
            wasPlayingWhenPiPStarted = false
        } else {
            // PiP close button: stop playback cleanly via the existing path.
            wasPlayingWhenPiPStarted = false
            onPiPClosed?()
            shortsPiPLog.notice(
                "[\(self.logTag, privacy: .public)] [pip] didStop path=close — playback stopped"
            )
        }
        returnSuperview = nil
        isActive = false
        onActiveChange?(false)
    }

    /// If playback was active at willStart, asks the view model to unsuspend
    /// and play() so tap-to-restore resumes inline. Consumes the flag.
    private func resumeInlinePlaybackIfNeeded() {
        guard wasPlayingWhenPiPStarted else { return }
        wasPlayingWhenPiPStarted = false
        onResumeInlineAfterPiP?()
    }

    // MARK: - Web view transplant

    /// Moves the WKWebView into the PiP view controller's view. Returns false
    /// (and arms `pendingTransplant` for didStart) while the PiP view has no
    /// window yet — moving into a detached view would make WebKit mark the
    /// page hidden.
    private func moveWebViewIntoPiPView() -> Bool {
        guard let webView, let pipVC = pipViewController else { return false }
        pipVC.loadViewIfNeeded()
        guard let pipView = pipVC.view else { return false }
        guard webView.superview !== pipView else {
            pendingTransplant = false
            return true
        }
        guard pipView.window != nil else {
            pendingTransplant = true
            return false
        }
        pendingTransplant = false
        returnSuperview = webView.superview
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = true
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.frame = pipView.bounds
        pipView.addSubview(webView)
        return true
    }

    /// Returns the web view to its Shorts host container with the EXACT
    /// constraints `ShortsTOSWebView.attach` installed (safe-area top anchor;
    /// every other edge to the container), re-attaching whenever the host
    /// still exists even if not currently in a window, so the web view is
    /// never left superview-less.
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
        guard let target else { return }
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.autoresizingMask = []
        target.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: target.safeAreaLayoutGuide.topAnchor),
            webView.bottomAnchor.constraint(equalTo: target.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: target.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: target.trailingAnchor),
        ])
    }

    // MARK: - Helpers

    private func activateAudioSession() {
        guard !didActivateAudioSession else { return }
        let session = AVAudioSession.sharedInstance()
        if session.category == .playback, session.mode == .moviePlayback {
            didActivateAudioSession = true
            return
        }
        do {
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
            didActivateAudioSession = true
        } catch {
            shortsPiPLog.error(
                "[\(self.logTag, privacy: .public)] [pip] audioSession failed: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private func teardownController() {
        wasPlayingWhenPiPStarted = false
        restoreWasRequested = false
        pendingTransplant = false
        didActivateAudioSession = false
        avkitController?.delegate = nil
        avkitController = nil
        pipViewController = nil
        sourceView = nil
        isPossible = false
        isStarting = false
        returnSuperview = nil
    }
}

// MARK: - ShortsEmbedPlayerViewModel + Picture in Picture (W11)
//
// Mirrors TOS's `TOSPlayerViewModel+PictureInPicture.swift` layout: the view
// model's PiP entry points live beside the controller they drive. Top-zone
// swipe-down release (`ShortsPlayerView`) calls `startShortsPiPPopup()` first;
// only a `false` return takes today's W7 dismiss.

extension ShortsEmbedPlayerViewModel {

    /// Lazily creates the AVKit transplant controller for this VM's web view
    /// and wires its callbacks: active state → `isShortsPiPActive`, playback
    /// activity query, resume-after-transplant/restore → `play()`, PiP close →
    /// the existing `stop()` path (pause + saveProgress).
    func shortsPiPControllerIfNeeded() -> ShortsPiPController {
        if let existing = shortsPiPController {
            return existing
        }
        let newController = ShortsPiPController(webView: webView)
        newController.logTagProvider = { [weak self] in
            self?.logTag ?? "vm?"
        }
        newController.onActiveChange = { [weak self] active in
            self?.isShortsPiPActive = active
        }
        newController.isPlaybackActiveProvider = { [weak self] in
            guard let self else { return false }
            return self.playerState == .playing || self.playerState == .buffering
        }
        newController.onResumePlaybackRequested = { [weak self] in
            self?.play()
        }
        newController.onResumeInlineAfterPiP = { [weak self] in
            self?.resumePlaybackForShortsPiP()
        }
        newController.onPiPClosed = { [weak self] in
            self?.stop()
        }
        shortsPiPController = newController
        return newController
    }

    /// Unsuspends WebKit media and calls play() so tap-to-restore (and PiP
    /// start) resumes without a user tap — mirrors TOS's `resumePlaybackForPiP`.
    func resumePlaybackForShortsPiP() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.webView.setAllMediaPlaybackSuspended(false)
            self.play()
        }
    }

    /// Stops the PiP pop-up if active/starting (dismiss/back path while PiP is
    /// up). No-op when PiP was never started, so the W7 fallback dismiss keeps
    /// today's exact semantics (`onDisappear` → `stop()`).
    func stopShortsPictureInPictureIfNeeded() {
        shortsPiPController?.stop()
    }

    /// Swipe-down pop-up start (W11): prepare, then issue exactly one AVKit
    /// start only when PiP is possible NOW — the pure
    /// `ShortsPiPStartReducer` picks start-vs-dismiss from the sampled
    /// availability × phase, and success is read back from the controller's
    /// active-or-starting state. No deferred start is ever parked (contrast
    /// TOS's manual-button `start()`); an already in-flight pop-up returns
    /// `true` without starting again or logging a second attempt.
    ///
    /// - Returns: `true` when the PiP pop-up is now in flight (or already
    ///   was); `false` when no attempt could be made now (PiP disabled,
    ///   unsupported — e.g. Simulator, standby VM per ADR-0008, player not
    ///   ready, or not possible at release), in which case the caller takes
    ///   the W7 dismiss exactly as before W11.
    @discardableResult
    func startShortsPiPPopup() -> Bool {
        // ADR-0008 hard rule: never transplant — or even prepare — a standby
        // VM's web view. The reducer pins this too; this guard additionally
        // keeps the failure to a single log line with no controller created.
        guard !isStandby else {
            shortsPiPLog.notice(
                "[\(self.logTag, privacy: .public)] [pip] swipe-down pop-up refused — standby VM (ADR-0008), falling back to dismiss"
            )
            return false
        }
        let controller = shortsPiPControllerIfNeeded()
        // Prepare only when a start could actually be issued now (mirrors TOS
        // W8): a prepared video-call controller left armed could auto-start on
        // backgrounding, which the gesture pop-up must never do.
        var canStartNow = false
        if settings.pipEnabled, !controller.isActiveOrStarting {
            controller.prepare()
            canStartNow = controller.avkitController != nil && controller.isPossible
        }
        let supported = AVPictureInPictureController.isPictureInPictureSupported()
        let sample = ShortsPiPSwipeDownSample(
            isPipEnabled: settings.pipEnabled,
            isSupported: supported,
            isReady: isReady,
            isStandby: isStandby,
            phase: controller.phase,
            canStartNow: canStartNow)
        switch ShortsPiPStartReducer.decision(sample: sample) {
        case .fallBackToDismiss:
            shortsPiPLog.notice(
                "[\(self.logTag, privacy: .public)] [pip] swipe-down pop-up unavailable (enabled=\(self.settings.pipEnabled, privacy: .public) supported=\(supported, privacy: .public) ready=\(self.isReady, privacy: .public) possibleNow=\(canStartNow, privacy: .public)) — falling back to dismiss"
            )
            return false
        case .startPiP:
            if controller.isActiveOrStarting {
                // Second release callback for the same touch, or a re-swipe
                // while the pop-up is up: no second start, no dismiss.
                return true
            }
            controller.start()
            let accepted = controller.isActiveOrStarting
            shortsPiPLog.notice(
                "[\(self.logTag, privacy: .public)] [pip] swipe-down pop-up attempt started=\(accepted, privacy: .public)"
            )
            return accepted
        }
    }
}
#endif  // os(iOS)

// MARK: - Start decision (pure, cross-platform)
//
// W11 pop-up-first rule for a Shorts top-zone swipe-down release past the W7
// threshold: attempt the AVKit transplant only when it can start NOW; every
// other availability/phase combination takes the existing W7 dismiss. Kept
// outside `#if os(iOS)` on purpose (like TOS's PiP reducers) so the decision
// is unit-testable without AVKit, a WKWebView, or iOS.

/// Session phase of the Shorts PiP controller at gesture release.
enum ShortsPiPPhase: Equatable, Sendable {
    case idle
    case starting
    case active

    /// Active wins if both flags happen to be set (defensive).
    static func phase(isActive: Bool, isStarting: Bool) -> ShortsPiPPhase {
        if isActive { return .active }
        if isStarting { return .starting }
        return .idle
    }
}

/// What a granted Shorts top-zone swipe-down release should do.
enum ShortsPiPStartDecision: Equatable, Sendable {
    /// Take the PiP path: issue the single start now when idle, or (when a
    /// session is already starting/active) start nothing again and do not
    /// dismiss — exactly one attempt ever runs per pop-up.
    case startPiP
    /// PiP cannot start now: fall back to the W7 dismiss exactly as today.
    case fallBackToDismiss
}

/// Availability × phase sampled once at gesture release (see
/// `ShortsPiPStartReducer`): the view model prepares the controller, then
/// snapshots these booleans plus the controller phase for the decision.
struct ShortsPiPSwipeDownSample: Equatable, Sendable {
    var isPipEnabled: Bool
    var isSupported: Bool
    var isReady: Bool
    var isStandby: Bool
    var phase: ShortsPiPPhase
    var canStartNow: Bool
}

enum ShortsPiPStartReducer {
    /// Pop-up-vs-dismiss decision from the sampled availability and phase:
    /// - `phase != .idle`: a pop-up is already in flight — PiP path, no
    ///   second start, no dismiss under a live PiP window.
    /// - `isStandby`: ADR-0008 hard rule — a standby VM's web view is never
    ///   transplanted or promoted, whatever else is available.
    /// - `canStartNow`: a prepared AVKit controller exists and reports
    ///   `isPictureInPicturePossible` right now (sampled after `prepare()`;
    ///   no deferred start is ever parked).
    /// Everything else (PiP off, unsupported — e.g. Simulator — not ready,
    /// not possible now) falls back to dismiss.
    static func decision(sample: ShortsPiPSwipeDownSample) -> ShortsPiPStartDecision {
        if sample.phase != .idle { return .startPiP }
        guard sample.isPipEnabled, sample.isSupported, sample.isReady,
            !sample.isStandby, sample.canStartNow
        else {
            return .fallBackToDismiss
        }
        return .startPiP
    }
}

// MARK: - PiP content size (pure, cross-platform)

/// PiP window size from the Shorts surface's ACTUAL frame: the hosted embed
/// is 9:16-ish portrait, so the PiP window is portrait; the aspect is clamped
/// to [0.25, 4.0] (mirroring TOS) so extreme layouts stay sane, and degenerate
/// (zero-sized) bounds fall back to portrait 1080×1920 — unlike TOS's
/// landscape fallback, a Shorts PiP window must never come up landscape.
enum ShortsPiPContentSizePolicy {
    static func size(width: CGFloat, height: CGFloat) -> CGSize {
        guard width > 0, height > 0 else {
            return CGSize(width: 1080, height: 1920)
        }
        let aspect = width / max(height, 1)
        let clampedAspect = min(max(aspect, 0.25), 4.0)
        return CGSize(width: 1920, height: max(200, (1920 / clampedAspect).rounded()))
    }
}
