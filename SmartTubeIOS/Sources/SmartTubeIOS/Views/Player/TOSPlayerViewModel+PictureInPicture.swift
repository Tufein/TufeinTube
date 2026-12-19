#if os(iOS)
import AVFoundation
import AVKit
import Foundation
import SmartTubeIOSCore
import UIKit
import WebKit
import os

private let tosPiPLog = Logger(subsystem: appSubsystem, category: "TOSPlayer")

// MARK: - Picture in Picture (iOS)
//
// Manual PiP button: frame-targeted JS calls the standard
// `video.requestPictureInPicture()` (legacy `webkitSetPresentationMode` fallback)
// inside the cross-origin YouTube embed iframe, and stateDetectionJS reports
// enter/leave events back through the bridge. If JS PiP returns unsupported/no-video
// or fails, the AVKit video-call PiP API (`AVPictureInPictureController` +
// `AVPictureInPictureVideoCallViewController`) transplants the WKWebView into the
// PiP view controller's view so the floating system PiP window still shows the
// live video. This stays on the single WKWebView engine (no AVPlayer handoff,
// conform ADR-0007).
//
// Background auto-PiP (`willResignActive`) uses the AVKit video-call PiP directly:
// device logs show JS `requestPictureInPicture()` issued during the background
// transition enters and immediately exits again, whereas a pre-prepared video-call
// controller auto-starts reliably when the app enters the background. The prepared
// controller is disarmed while manual JS PiP owns the window so the two paths never
// start double PiP sessions. Always-on visibility masking (blockVisibilityChangeScript)
// keeps YouTube from pausing on backgrounding.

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
    /// W10 failback: origin of the in-flight AVKit start, captured by `start()`
    /// (including a deferred start via KVO) and consumed by
    /// `handleFailedToStart…`. Reset to `.other` on every terminal callback
    /// (willStart/didStart/didStop/failure/teardown) so a stale origin can
    /// never tag a later start. Internal (not private) because AVKit's own
    /// background auto-start has no `start()` call to capture:
    /// `preparePictureInPictureForBackground` tags it directly.
    var inFlightStartOrigin: PiPStartFailureOrigin = .other
    /// W10 failback: origin of the current JS-enter attempt (`manualButton`
    /// from `togglePictureInPicture`, `swipeDownPopUp` from
    /// `startPictureInPicturePopup`), propagated into the AVKit fallback
    /// start so a JS→AVKit failure keeps the gesture's origin. Every
    /// JS-enter caller tags it before requesting the enter, so no terminal
    /// reset is needed — the next attempt always overwrites it first.
    var jsEnterOrigin: PiPStartFailureOrigin = .other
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
    /// Tokens for audio-session observers removed from nonisolated `deinit`.
    /// Only touched in `init` and `deinit` (uniquely referenced during cleanup).
    nonisolated(unsafe) private var audioInterruptionObserver: NSObjectProtocol?
    nonisolated(unsafe) private var mediaServicesResetObserver: NSObjectProtocol?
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
    /// Called on the main actor when the embed document (re)loads (the bridge
    /// "ready" path), so the view model can clear JS PiP flags that belonged to
    /// the previous document — no listener survives a reload to report the exit.
    var onEmbedDocumentReloaded: (@MainActor () -> Void)?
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
    /// Also notifies the view model so stale JS PiP flags from the previous
    /// document are cleared (see `onEmbedDocumentReloaded`).
    func invalidateVisibilityHoldCache() {
        lastRequestedVisibilityHold = nil
        onEmbedDocumentReloaded?()
    }

    init(webView: WKWebView) {
        self.webView = webView
        super.init()
        // TOSPlayerViewModel.loadEmbed() already configures and activates the shared
        // session (.playback/.moviePlayback) before loading the embed. Re-calling
        // setCategory/setActive(true) here while WebKit is already playing triggers a
        // system audio interruption that pauses/stalls the YouTube video (observed on
        // device: state 1→2 right after `[pip] prepared`). Treat that player-owned
        // session as our activation; the interruption/media-services observers below
        // reset this flag so we only re-activate after an actual interruption.
        let existing = AVAudioSession.sharedInstance()
        if existing.category == .playback, existing.mode == .moviePlayback {
            didActivateAudioSession = true
        }
        // The system deactivates the shared session on interruption (e.g. a call);
        // clear the activation guard so the next PiP start re-activates it once.
        audioInterruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            // Read the non-Sendable Notification payload outside the main-actor
            // closure so only the extracted Bool crosses isolation (Swift 6).
            let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let began = raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began
            guard began else { return }
            MainActor.assumeIsolated {
                self?.didActivateAudioSession = false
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
    /// `origin` tags this attempt for the W10 failback decision; it is only
    /// recorded on the paths that actually issue or defer a start, never on
    /// the early-return guards (an ignored start must not retag an attempt
    /// already in flight).
    func start(origin: PiPStartFailureOrigin = .other) {
        guard let controller else {
            tosPiPLog.notice("[pip] start() ignored — no prepared controller")
            return
        }
        guard !isActive, !isStarting, !controller.isPictureInPictureActive else { return }
        inFlightStartOrigin = origin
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
        guard let controller, controller.isPictureInPicturePossible, !controller.isPictureInPictureActive else {
            return
        }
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
            // W9: after swipe-down minimized the player to start the pop-up,
            // tap-to-restore must land back on fullscreen (store policy
            // decides mini→fullScreen; hidden stays hidden).
            TOSPlayerStateStore.active?.restoreFromPictureInPicture()
        }
        completionHandler(true)
    }

    // MARK: - Delegate handling (main actor)

    private func handleWillStartPictureInPicture() {
        isStarting = false
        pendingStart = false
        // The start succeeded; its origin must not tag any later attempt.
        inFlightStartOrigin = .other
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
        inFlightStartOrigin = .other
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

    /// W10 failback landing per origin (`PiPStartFailurePolicy`):
    /// - swipe-down pop-up (`startPictureInPicturePopup`, AVKit directly or
    ///   JS→AVKit fallback): the W9 caller (`TOSPlayerView` onMinimize)
    ///   already minimized + navigated Home synchronously right after the
    ///   start returned, so the failure normally observes `.miniPlayer`
    ///   (`.alreadyLanded`, nothing extra). Only a failure delivered while
    ///   the store is still `.fullScreen` — re-entrant delivery before the
    ///   caller's minimize, or a future caller that starts the pop-up
    ///   without minimizing — lands here: after the cleanup below, minimize
    ///   to the mini-player and navigate Home once (deduped by
    ///   `PopupHomeNavigator` against the caller's own post).
    /// - manual PiP button (JS→AVKit fallback) and background auto-start:
    ///   no minimize ever ran for these starts, so the pre-W10 behavior is
    ///   preserved exactly — stay on the current presentation
    ///   (`.keepCurrentPresentation`). `.hidden` likewise stays hidden.
    ///
    /// Exactly one `[pip]` error line per failure names origin + landing.
    private func handleFailedToStartPictureInPicture(_ error: Error) {
        // Consume the origin before cleanup/logging so no later start can
        // inherit it, and read the presentation phase the landing decision
        // is based on (before this handler changes anything).
        let origin = inFlightStartOrigin
        inFlightStartOrigin = .other
        // Phase mirror (cf. `PopupRestorePolicy`): missing store / `.hidden`
        // both read as `.hidden` — a failure never resurrects a stopped player.
        let activePresentation = TOSPlayerStateStore.active?.presentation
        let phase: PopupRestorePhase =
            activePresentation == .fullScreen
            ? .fullScreen
            : activePresentation == .miniPlayer ? .miniPlayer : .hidden
        let landing = PiPStartFailurePolicy.landing(origin: origin, phase: phase)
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
            "[pip] failedToStart origin=\(origin.logLabel, privacy: .public) landing=\(landing.logLabel, privacy: .public): \(error.localizedDescription, privacy: .public)"
        )
        if landing == .landOnMiniPlayerAndHome {
            // The web view is back in its original (full-screen) host;
            // minimizing now transplants it into the mini-player container
            // and dismisses the cover, then Home selects the Home tab.
            TOSPlayerStateStore.active?.minimize()
            PopupHomeNavigator.shared.goHome(source: .tos)
        }
    }

    private func handleDidStopPictureInPicture() {
        isStarting = false
        pendingStart = false
        inFlightStartOrigin = .other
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

    /// Activates the shared playback audio session for PiP without preparing any
    /// AVKit video-call controller. The JS PiP path needs this to keep WebKit media
    /// playing when the app enters the background; preparing the AVKit controller
    /// itself is deferred to the fallback path (a prepared video-call controller
    /// auto-starts when the app backgrounds, which would race JS PiP).
    func activateAudioSessionForPictureInPicture() {
        activateAudioSession()
    }

    private func activateAudioSession() {
        // Once-only per controller lifetime (reset on teardown/interruption):
        // repeating setCategory/setActive on an already-active session stalls
        // WebKit media on device (state oscillation 1↔3 at t=0 with SessionCore
        // main-thread warnings — see didActivateAudioSession's doc comment).
        guard !didActivateAudioSession else { return }
        let session = AVAudioSession.sharedInstance()
        // TOSPlayerViewModel.loadEmbed() configures and activates this exact
        // category/mode before loading the embed. Calling setCategory/setActive(true)
        // again while WebKit is playing triggers an audio interruption that pauses
        // the video right as PiP starts (observed on device). Accept the player-owned
        // configuration as activated instead of renegotiating it.
        if session.category == .playback, session.mode == .moviePlayback {
            didActivateAudioSession = true
            return
        }
        do {
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
            didActivateAudioSession = true
        } catch {
            tosPiPLog.error("[pip] audioSession failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Drops the prepared (inactive) AVKit controller so it cannot auto-start when
    /// the app backgrounds while JS PiP owns the PiP window. Keeps PiP audio-session
    /// state and the visibility hold intact (teardownController resets those).
    func disarmPreparedController() {
        guard !isActive, !isStarting, !pendingStart, !(controller?.isPictureInPictureActive ?? false) else { return }
        pipPossibleObservation?.invalidate()
        pipPossibleObservation = nil
        controller?.delegate = nil
        controller = nil
        pipViewController = nil
        sourceView = nil
        pendingTransplant = false
        isPossible = false
        returnSuperview = nil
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
        inFlightStartOrigin = .other
        returnSuperview = nil
    }
}

// MARK: - TOSPlayerViewModel + Picture in Picture

extension TOSPlayerViewModel {

    // MARK: JS PiP scripts (frame-targeted into the YouTube embed iframe)
    //
    // Adapted from Unwatched (github.com/fer0n/Unwatched, GPL-3.0) —
    // Unwatched/Unwatched/View/Player/PlayerWebView/PlayerWebView+Scripts.swift
    // (`enterPipScript`, `exitPipScript`). Unlike Unwatched, the TOS <video> lives in
    // a cross-origin YouTube iframe, so these run via frame-targeted eval targeting
    // embedFrameInfo (never the wrapper main frame) and return a synchronous status
    // string; request rejections are reported through the bridge.

    /// Primary JS PiP enter: standard `requestPictureInPicture()` with legacy
    /// `webkitSetPresentationMode('picture-in-picture')` fallback. Returns one of:
    /// 'already' | 'requested' | 'webkit-requested' | 'no-video' | 'unsupported' | 'error'.
    static let enterPictureInPictureJS: String = """
        (function() {
            try {
                var v = document.querySelector('video');
                if (!v) return 'no-video';
                if (document.pictureInPictureElement === v
                    || v.webkitPresentationMode === 'picture-in-picture') return 'already';
                try { if (v.disablePictureInPicture) v.disablePictureInPicture = false; } catch (e0) {}
                if (document.pictureInPictureEnabled && typeof v.requestPictureInPicture === 'function') {
                    try {
                        var p = v.requestPictureInPicture();
                        if (p && typeof p['catch'] === 'function') {
                            p['catch'](function(error) {
                                try {
                                    var cb = window.__nativeYTCallback;
                                    if (cb) cb.postMessage(JSON.stringify({
                                        type: 'pipEnterFailed',
                                        error: String(error && error.message ? error.message : error)
                                    }));
                                } catch (e1) {}
                            });
                        }
                        return 'requested';
                    } catch (e2) {}
                }
                if (typeof v.webkitSetPresentationMode === 'function'
                    && (typeof v.webkitSupportsPresentationMode !== 'function'
                        || v.webkitSupportsPresentationMode('picture-in-picture'))) {
                    try {
                        v.webkitSetPresentationMode('picture-in-picture');
                        return 'webkit-requested';
                    } catch (e3) {}
                }
                return 'unsupported';
            } catch (e) {
                return 'error';
            }
        })();
        """

    /// Primary JS PiP exit: standard `document.exitPictureInPicture()` with legacy
    /// `webkitSetPresentationMode('inline')` fallback.
    static let exitPictureInPictureJS: String = """
        (function() {
            try {
                var v = document.querySelector('video');
                try {
                    if (document.pictureInPictureElement
                        && typeof document.exitPictureInPicture === 'function') {
                        var p = document.exitPictureInPicture();
                        if (p && typeof p['catch'] === 'function') {
                            p['catch'](function() {});
                        }
                    }
                } catch (e0) {}
                if (v && v.webkitPresentationMode === 'picture-in-picture') {
                    try {
                        if (typeof v.webkitSetPresentationMode === 'function') {
                            v.webkitSetPresentationMode('inline');
                        }
                    } catch (e1) {}
                }
                return 'exit-requested';
            } catch (e) {
                return 'exit-error';
            }
        })();
        """

    /// Lazily creates the per-view-model AVKit PiP fallback controller and wires its
    /// callbacks:
    /// - active state → observable `isPictureInPictureActive` (without clobbering JS PiP)
    /// - visibility hold → `window.__tufeinPiPHold` only (armed early, pre-background)
    /// - chrome style → YouTube chrome hidden only while the AVKit transplant is active
    /// - playback activity query + inline resume after AVKit PiP stops
    func pictureInPictureControllerIfNeeded() -> TOSWebViewPictureInPictureController {
        if let existing = pictureInPictureController {
            return existing
        }
        let newController = TOSWebViewPictureInPictureController(webView: webView)
        newController.onActiveChange = { [weak self] active in
            guard let self else { return }
            if active {
                self.isPictureInPictureActive = true
            } else {
                // AVKit fallback stopping must not clear active state if JS PiP owns it.
                self.isPictureInPictureActive = self.isJavaScriptPictureInPictureActive
            }
        }
        newController.onVisibilityHoldChange = { [weak self] hold in
            self?.applyPageVisibilityHold(hold)
        }
        newController.onEmbedDocumentReloaded = { [weak self] in
            self?.handleEmbedDocumentReloadedForPictureInPicture()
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
                            el.textContent = '#player-control-overlay,.player-controls-background,.player-controls-background-container,.player-controls-content,.player-controls-top,.player-controls-middle,.player-controls-bottom,.fullscreen-controls,.top-full-screen-controls,.ytp-chrome-top,.ytp-chrome-bottom,.ytp-gradient-top,.ytp-gradient-bottom,.ytp-pause-overlay,.ytp-endscreen-content,.ytp-ce-element,.ytp-cards-teaser,.ytp-paid-content-overlay,.ytp-ad-overlay-container,.ytp-popup,.ytp-settings-menu,.ytp-contextmenu{display:none!important}';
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

    // MARK: JS PiP primary + AVKit fallback

    /// True when any PiP path is active or starting (JS PiP pending/active or the
    /// AVKit fallback active/starting). Used for toggle guards without double-start.
    private var isPictureInPictureActiveOrStarting: Bool {
        isPictureInPictureActive
            || isJavaScriptPictureInPictureActive
            || isJavaScriptPictureInPicturePending
            || (pictureInPictureController?.isActiveOrStarting ?? false)
    }

    /// Called from WebBridge `pipChange` messages emitted by stateDetectionJS's
    /// enterpictureinpicture / leavepictureinpicture / webkitpresentationmodechanged
    /// listeners. Accepts "enter"/"exit" plus legacy presentation-mode values.
    ///
    /// The page installs BOTH the standard and the webkit listener, so one real
    /// transition can be reported twice. `TOSJSPiPSessionReducer` collapses a
    /// duplicate to `.none`: no state churn, no second AVKit stop/disarm, and no
    /// duplicate `[pip]` log line for a single transition.
    func handlePictureInPictureModeChange(_ mode: String) {
        let normalized = mode.lowercased()
        let event: TOSJSPiPSessionEvent
        if normalized == "enter" || normalized == "picture-in-picture" {
            event = .enter
        } else if normalized == "exit" || normalized == "inline" {
            event = .exit
        } else {
            tosPiPLog.notice("[pip] js-active event — unknown mode=\(mode, privacy: .public)")
            return
        }
        let current = TOSJSPiPSessionReducer.state(
            isActive: isJavaScriptPictureInPictureActive,
            isPending: isJavaScriptPictureInPicturePending)
        switch TOSJSPiPSessionReducer.transition(from: current, event: event).action {
        case .none:
            return
        case .enteredJS:
            jsPictureInPictureAttempt &+= 1
            jsPictureInPictureFallbackTask?.cancel()
            jsPictureInPictureFallbackTask = nil
            isJavaScriptPictureInPicturePending = false
            isJavaScriptPictureInPictureActive = true
            isPictureInPictureActive = true
            tosPiPLog.notice("[pip] js-active event — enter (mode=\(mode, privacy: .public))")
            // If the AVKit fallback raced and is active/starting, stop it so only
            // one PiP window remains (JS PiP is primary).
            if pictureInPictureController?.isActiveOrStarting == true {
                tosPiPLog.notice("[pip] js-active event while AVKit fallback active/starting — stopping AVKit fallback")
                pictureInPictureController?.stop()
            } else {
                // JS PiP owns the floating window now. Drop the prepared video-call
                // controller so it cannot auto-start a second PiP when the app
                // subsequently enters the background.
                pictureInPictureController?.disarmPreparedController()
            }
        case .exitedJS:
            isJavaScriptPictureInPictureActive = false
            isJavaScriptPictureInPicturePending = false
            isPictureInPictureActive = pictureInPictureController?.isActive ?? false
            tosPiPLog.notice("[pip] js-active event — exit (mode=\(mode, privacy: .public))")
            // Re-arm the video-call controller for background auto-PiP if playback
            // is still active (it was disarmed while JS PiP was in control).
            syncAutoStart()
        case .clearedStaleOnReload:
            // Unreachable: enter/exit events never clear stale state (reloads do).
            return
        }
    }

    /// Called by the AVKit controller when the embed document (re)loads — the
    /// bridge "ready" path invalidates the visibility-hold cache for exactly
    /// this moment. A JS PiP session belongs to the document that entered it:
    /// after a reload (e.g. the stuck-buffering `location.reload()` recovery) no
    /// listener survives to report `leavepictureinpicture`, so the JS flags
    /// would stay set forever — `syncAutoStart` would never re-prepare the AVKit
    /// controller (killing background auto-PiP) and the PiP button would stay
    /// stuck treating every tap as an exit. Clear the stale flags here; the
    /// caller ("ready") immediately re-runs `syncAutoStart()`. No-op while the
    /// AVKit transplant owns the web view (a reload must not fight PiP).
    func handleEmbedDocumentReloadedForPictureInPicture() {
        let current = TOSJSPiPSessionReducer.state(
            isActive: isJavaScriptPictureInPictureActive,
            isPending: isJavaScriptPictureInPicturePending)
        guard
            TOSJSPiPSessionReducer.transition(from: current, event: .documentReloaded).action
                == .clearedStaleOnReload
        else { return }
        guard !(pictureInPictureController?.isActiveOrStarting ?? false) else { return }
        jsPictureInPictureAttempt &+= 1
        jsPictureInPictureFallbackTask?.cancel()
        jsPictureInPictureFallbackTask = nil
        isJavaScriptPictureInPicturePending = false
        isJavaScriptPictureInPictureActive = false
        isPictureInPictureActive = false
        tosPiPLog.notice(
            "[pip] embed document reloaded — cleared stale JS PiP state \(String(describing: current), privacy: .public)"
        )
    }

    /// Called from WebBridge when the JS requestPictureInPicture() promise rejects.
    func handleJSPiPEnterFailed(_ message: String) {
        // Guard first: a rejection landing after the attempt was already
        // superseded (entered/exited/cancelled) is stale noise, not a failure.
        guard isJavaScriptPictureInPicturePending else { return }
        tosPiPLog.notice("[pip] js-enter failed — \(message, privacy: .public)")
        jsPictureInPictureAttempt &+= 1
        jsPictureInPictureFallbackTask?.cancel()
        jsPictureInPictureFallbackTask = nil
        isJavaScriptPictureInPicturePending = false
        startAVKitPictureInPictureFallback(reason: "js-enter failed: \(message)")
    }

    /// Issues the primary JS PiP enter into the embed iframe and arms a ~1.5s
    /// timeout; if the JS path returns unsupported/no-video or never produces a
    /// pipChange enter event, the AVKit transplant is started as fallback.
    private func requestPictureInPictureEnter(reason: String) {
        guard settings.pipEnabled else { return }
        guard isReady, embedFrameInfo != nil else {
            tosPiPLog.notice("[pip] js-enter skipped — player not ready (reason=\(reason, privacy: .public))")
            return
        }
        guard !isPictureInPictureActive, !isJavaScriptPictureInPictureActive else { return }
        jsPictureInPictureAttempt &+= 1
        let attempt = jsPictureInPictureAttempt
        isJavaScriptPictureInPicturePending = true
        jsPictureInPictureFallbackTask?.cancel()
        jsPictureInPictureFallbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            guard let self,
                self.jsPictureInPictureAttempt == attempt,
                self.isJavaScriptPictureInPicturePending,
                !self.isJavaScriptPictureInPictureActive
            else { return }
            self.isJavaScriptPictureInPicturePending = false
            self.startAVKitPictureInPictureFallback(reason: "no pipChange enter event within 1.5s")
        }
        tosPiPLog.notice(
            "[pip] js-enter requested (reason=\(reason, privacy: .public), attempt=\(attempt, privacy: .public))"
        )
        evalPictureInPictureResult("js-enter", Self.enterPictureInPictureJS, attempt: attempt)
    }

    private func evalPictureInPictureResult(_ label: String, _ js: String, attempt: Int) {
        let frame = embedFrameInfo
        webView.evaluateJavaScript(js, in: frame, in: .page) { [weak self] result in
            let value: String
            switch result {
            case .success(let v):
                value = (v as? String) ?? "unknown"
            case .failure(let error):
                value = "error:\(error.localizedDescription)"
            }
            tosPiPLog.notice("[pip] \(label, privacy: .public) result=\(value, privacy: .public)")
            Task { @MainActor [weak self] in
                self?.handleJSPiPEnterResult(value, attempt: attempt)
            }
        }
    }

    private func handleJSPiPEnterResult(_ result: String, attempt: Int) {
        // The eval result itself is already logged once by
        // `evalPictureInPictureResult`; do not log it again here.
        guard attempt == jsPictureInPictureAttempt, isJavaScriptPictureInPicturePending else { return }
        let normalized = result.lowercased()
        if normalized == "already" {
            handlePictureInPictureModeChange("enter")
            return
        }
        if normalized == "requested" || normalized == "webkit-requested" {
            // Wait for the bridge pipChange enter event; the 1.5s timer falls back.
            return
        }
        // no-video / unsupported / error / unknown → immediate AVKit fallback.
        jsPictureInPictureAttempt &+= 1
        jsPictureInPictureFallbackTask?.cancel()
        jsPictureInPictureFallbackTask = nil
        isJavaScriptPictureInPicturePending = false
        startAVKitPictureInPictureFallback(reason: "js-enter returned \(result)")
    }

    private func startAVKitPictureInPictureFallback(reason: String) {
        guard settings.pipEnabled else { return }
        guard !isJavaScriptPictureInPictureActive, !isPictureInPictureActive else { return }
        guard !(pictureInPictureController?.isActiveOrStarting ?? false) else {
            tosPiPLog.notice("[pip] fallback skipped — AVKit already active/starting")
            return
        }
        tosPiPLog.notice("[pip] fallback to AVKit transplant — reason=\(reason, privacy: .public)")
        let controller = pictureInPictureControllerIfNeeded()
        controller.prepare()
        controller.setAutoStart(false)
        controller.setVisibilityHold(true)
        // W10: carry the JS attempt's origin (manual button vs swipe-down,
        // tagged by the enter callers) into this AVKit start so an async
        // failure lands per `PiPStartFailurePolicy`.
        controller.start(origin: controller.jsEnterOrigin)
    }

    /// Called from `TOSPlayerStateStore`'s willResignActive observer.
    ///
    /// Uses the AVKit video-call PiP controller directly: device logs on iOS 27 show
    /// that a JS `requestPictureInPicture()` issued during the background transition
    /// enters and then immediately exits (`js-active enter` → `exit` within ~250 ms,
    /// with the video pausing), whereas a prepared `AVPictureInPictureVideoCallViewController`
    /// automatically starts when the app enters the background (AVKit ignores
    /// `canStartPictureInPictureAutomaticallyFromInline` for video-call sources). The
    /// JS PiP path remains the primary path for the manual PiP button; backgrounding
    /// uses AVKit only so there is never a double PiP session.
    func preparePictureInPictureForBackground() {
        guard settings.pipEnabled else { return }
        // A JS enter still pending (PiP button tapped moments before Home) must
        // not block background auto-PiP: per the device evidence above, a JS
        // request issued during the background transition enters and immediately
        // exits, and the pending flag would otherwise skip AVKit preparation
        // entirely. Cancel the pending attempt (same teardown as
        // `exitPictureInPictureIfActive`) and fall through to the AVKit path,
        // which auto-starts reliably from the prepared video-call controller.
        if isJavaScriptPictureInPicturePending, !isJavaScriptPictureInPictureActive,
            !(pictureInPictureController?.isActiveOrStarting ?? false)
        {
            jsPictureInPictureAttempt &+= 1
            jsPictureInPictureFallbackTask?.cancel()
            jsPictureInPictureFallbackTask = nil
            isJavaScriptPictureInPicturePending = false
            tosPiPLog.notice(
                "[pip] willResignActive — cancelled pending JS PiP enter, preparing AVKit auto-PiP instead")
        }
        guard !isPictureInPictureActiveOrStarting else { return }
        guard isReady, embedFrameInfo != nil else {
            tosPiPLog.notice("[pip] willResignActive — skipped, player not ready")
            return
        }
        guard playerState == .playing || playerState == .buffering else { return }
        let controller = pictureInPictureControllerIfNeeded()
        controller.prepare()
        // W10: AVKit issues this start itself on backgrounding (no `start()`
        // call), so tag its origin here for the failback decision.
        controller.inFlightStartOrigin = .backgroundAutoStart
        controller.setAutoStart(false)
        controller.setVisibilityHold(true)
        // Arm the auto-enter flag only when a controller is actually prepared, so
        // the didBecomeActive log does not claim auto-PiP was armed after a
        // prepare() guard (no window / zero bounds) silently no-opped.
        didAutoEnterPictureInPicture = controller.controller != nil
        tosPiPLog.notice(
            "[pip] willResignActive — preparing AVKit video-call PiP (prepared=\(controller.controller != nil, privacy: .public) possible=\(controller.isPossible, privacy: .public))"
        )
    }

    /// Manual toggle for the player's PiP button. JS PiP enter is primary; a second
    /// tap while active/pending exits JS PiP and/or stops the AVKit fallback.
    func togglePictureInPicture() {
        if isPictureInPictureActiveOrStarting {
            exitPictureInPictureIfActive()
            return
        }
        guard settings.pipEnabled else { return }
        // Gate on readiness: the JS PiP eval must target embedFrameInfo (the embed
        // iframe), never the wrapper main frame.
        guard isReady, embedFrameInfo != nil else {
            tosPiPLog.notice("[pip] PiP button ignored — player not ready yet")
            return
        }
        let controller = pictureInPictureControllerIfNeeded()
        controller.activateAudioSessionForPictureInPicture()
        controller.setAutoStart(false)
        controller.setVisibilityHold(true)
        // W10: tag this attempt's origin (manual button) for its AVKit
        // fallback; a manual failure keeps today's fullscreen behavior.
        controller.jsEnterOrigin = .manualButton
        tosPiPLog.notice("[pip] PiP button tapped — js-enter (AVKit fallback deferred until JS fails)")
        requestPictureInPictureEnter(reason: "manual")
    }

    /// Swipe-down pop-up start (W8, W9 ordering): the PiP pop-up is attempted
    /// first on a TOS swipe-down release past threshold. Since W9 the caller
    /// (`TOSPlayerView`) minimizes to the mini-player and navigates Home after
    /// this call regardless of the result — the return value now only selects
    /// the logged path (popup vs. fallback), not whether minimize runs.
    ///
    /// Exactly one start attempt (see `TOSSwipeDownPopupReducer`): the AVKit
    /// video-call transplant is started programmatically from the gesture
    /// release when a prepared controller is possible right now — the same
    /// `prepare()` + `start()` sequence as `startAVKitPictureInPictureFallback`,
    /// with `setAutoStart(false)` so the gesture can never also auto-start PiP
    /// on backgrounding. Only when AVKit cannot start now does the existing
    /// JS-enter path run (with its built-in AVKit fallback on failure);
    /// `controller.start()` is deliberately not called while not possible,
    /// since that would park a deferred start racing the JS attempt. An
    /// already active/starting pop-up starts nothing again.
    ///
    /// - Returns: `true` when a pop-up attempt is now in flight (or already
    ///   was); `false` when no attempt could be made now (PiP disabled, player
    ///   not ready, or PiP unsupported on this device — e.g. Simulator). Since
    ///   W9 both outcomes minimize + navigate Home exactly once in the caller;
    ///   `false` additionally means the mini-player is the visible outcome.
    @discardableResult
    func startPictureInPicturePopup() -> Bool {
        // Sample availability once, then let the pure reducer pick exactly one
        // outcome (no second start attempt from any branch below).
        let avkitController: TOSWebViewPictureInPictureController?
        let canStartAVKitNow: Bool
        if settings.pipEnabled, !isPictureInPictureActiveOrStarting {
            // Prepare (idempotent for the same host view; mirrors
            // `startAVKitPictureInPictureFallback`) so `isPossible` reflects a
            // controller that could start right now. No background arming: the
            // gesture release starts PiP explicitly below.
            let controller = pictureInPictureControllerIfNeeded()
            controller.prepare()
            avkitController = controller.controller != nil ? controller : nil
            canStartAVKitNow = controller.controller != nil && controller.isPossible
        } else {
            avkitController = nil
            canStartAVKitNow = false
        }
        // Manual-button JS-enter preconditions (see `togglePictureInPicture` /
        // `requestPictureInPictureEnter`), plus the device-support check:
        // without system PiP support no JS attempt can ever complete, so the
        // swipe must fall back synchronously (Simulator) instead of stranding
        // the player full-screen behind an async attempt.
        let canEnterJS =
            settings.pipEnabled
            && AVPictureInPictureController.isPictureInPictureSupported()
            && isReady && embedFrameInfo != nil
            && !isPictureInPictureActive && !isJavaScriptPictureInPictureActive
        switch TOSSwipeDownPopupReducer.decision(
            isPipEnabled: settings.pipEnabled,
            isPictureInPictureActiveOrStarting: isPictureInPictureActiveOrStarting,
            canStartAVKitNow: canStartAVKitNow,
            canEnterJSPiP: canEnterJS)
        {
        case .alreadyStarting:
            // Pop-up already active or in flight from another path: not a
            // second attempt. Returns true (popup path); the W9 caller still
            // minimizes/goes Home once for this release — minimize() no-ops
            // unless fullscreen, and navigation posts once per release.
            return true
        case .startAVKitPiP:
            guard let avkitController else { return false }
            tosPiPLog.notice("[pip] swipe-down pop-up — starting AVKit transplant")
            avkitController.setAutoStart(false)
            avkitController.setVisibilityHold(true)
            avkitController.start(origin: .swipeDownPopUp)
            return avkitController.isActiveOrStarting
        case .startJSPiP:
            // Same arming as the manual PiP button, then the existing JS-enter
            // path (its failure/timer AVKit fallback still applies). The
            // attempt is accepted synchronously (`isJavaScriptPictureInPicturePending`
            // is set before the eval), so the return value is honest here.
            tosPiPLog.notice("[pip] swipe-down pop-up — AVKit not possible now, js-enter")
            let controller = pictureInPictureControllerIfNeeded()
            controller.activateAudioSessionForPictureInPicture()
            controller.setAutoStart(false)
            controller.setVisibilityHold(true)
            // W10: tag the JS attempt (and its AVKit fallback) as swipe-born.
            controller.jsEnterOrigin = .swipeDownPopUp
            requestPictureInPictureEnter(reason: "swipe-down")
            return isJavaScriptPictureInPicturePending || isJavaScriptPictureInPictureActive
        case .fallBackToMini:
            return false
        }
    }

    /// Called when the app becomes active again (TOSPlayerStateStore observer).
    /// Does NOT stop PiP: JS PiP keeps floating over the app and is restored inline
    /// by tapping the PiP window (Element X behavior); AVKit fallback stop/restore is
    /// driven by its delegate callbacks only. Clears the auto-arm flag, lifts WebKit's
    /// media suspension, and resumes inline playback only when PiP is not active.
    func handleAppBecameActiveFromBackground() {
        let wasAutoArmed = didAutoEnterPictureInPicture
        didAutoEnterPictureInPicture = false
        let pipActive = isPictureInPictureActiveOrStarting
        tosPiPLog.notice(
            "[pip] app became active — PiP stays floating if active (active=\(pipActive, privacy: .public), autoArmed=\(wasAutoArmed, privacy: .public))"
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

    /// Called by the AVKit fallback controller during PiP start (after the web view
    /// transplant / backgrounding may have suspended WebKit media) and on PiP
    /// stop/restore while playback was active at willStart: unsuspend media and call
    /// play() so playback resumes without a user tap.
    func resumePlaybackForPiP() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.webView.setAllMediaPlaybackSuspended(false)
            self.play()
        }
    }

    /// Explicitly leave PiP (toggle stop / stop / cancel / swipe): cancels a pending
    /// JS enter, requests JS PiP exit, and stops the AVKit fallback if active.
    func exitPictureInPictureIfActive() {
        didAutoEnterPictureInPicture = false
        jsPictureInPictureAttempt &+= 1
        jsPictureInPictureFallbackTask?.cancel()
        jsPictureInPictureFallbackTask = nil
        let wasPendingJS = isJavaScriptPictureInPicturePending
        isJavaScriptPictureInPicturePending = false
        let shouldExitJS = isJavaScriptPictureInPictureActive || wasPendingJS
        if shouldExitJS {
            tosPiPLog.notice("[pip] js-exit requested")
            eval("js-exit", Self.exitPictureInPictureJS)
        }
        pictureInPictureController?.stop()
        if !shouldExitJS, !(pictureInPictureController?.isActiveOrStarting ?? false) {
            isPictureInPictureActive = false
        }
    }

    /// Keeps PiP state in sync with the current playback state and the user's PiP
    /// setting. JS PiP is primary. The AVKit fallback controller is deliberately NOT
    /// prepared here: a prepared video-call PiP controller auto-starts on backgrounding
    /// (even with `canStartPictureInPictureAutomaticallyFromInline = false`), which
    /// would double-start alongside JS PiP. It is prepared lazily in
    /// `startAVKitPictureInPictureFallback` only after JS PiP fails.
    /// Called on state changes, settings updates, and when the app is about to
    /// resign active.
    func syncAutoStart() {
        let on = settings.pipEnabled && isReady && (playerState == .playing || playerState == .buffering)
        if on {
            let controller = pictureInPictureControllerIfNeeded()
            controller.activateAudioSessionForPictureInPicture()
            // Prepare the AVKit video-call controller while still foreground: iOS
            // uses its source view's visibility at the moment of backgrounding to
            // auto-start PiP, and prepare() activates the playback audio session
            // (which can take ~1 s on device — too slow to do during willResignActive).
            // Never prepare it while JS PiP owns the window (and it is disarmed on
            // JS PiP enter, see handlePictureInPictureModeChange) so the two paths
            // cannot double-start.
            if !isJavaScriptPictureInPictureActive {
                controller.prepare()
            }
            controller.setAutoStart(false)
            // Arm the page-visibility hold EARLY (still used for blur masking and
            // kept from the surge fixes); the always-on blockVisibilityChangeScript
            // does the heavy Page Visibility masking.
            controller.setVisibilityHold(true)
        } else {
            pictureInPictureController?.setAutoStart(false)
            let isActiveOrStarting = isPictureInPictureActiveOrStarting
            if !isActiveOrStarting {
                pictureInPictureController?.setVisibilityHold(false)
                // Paused/ended: drop the prepared video-call controller so it cannot
                // auto-start PiP for a paused video when the app backgrounds.
                pictureInPictureController?.disarmPreparedController()
            }
        }
    }
}
#endif  // os(iOS)

// MARK: - JS PiP session reducer (pure, cross-platform)
//
// The JavaScript PiP session (primary manual path) as a pure state machine so
// its transition rules are unit-testable without a WKWebView or iOS. Kept
// outside `#if os(iOS)` on purpose: `swift test` builds for macOS, where the
// AVKit controller above does not exist.
//
// Why a reducer: stateDetectionJS reports one real PiP transition through up
// to two listeners (standard `enterpictureinpicture`/`leavepictureinpicture`
// AND legacy `webkitpresentationmodechanged`), and a document reload destroys
// the listeners without reporting the exit. The reducer collapses duplicates
// to `.none` (no state churn, no duplicate `[pip]` log) and treats a reload
// while pending/active as stale state to clear, instead of a stuck flag.

/// Session phase of the JS (WebKit) PiP path, derived from the view model's
/// `isJavaScriptPictureInPictureActive` / `isJavaScriptPictureInPicturePending`.
enum TOSJSPiPSessionState: Equatable {
    case inactive
    case pending
    case active
}

/// Events that can move the JS PiP session.
enum TOSJSPiPSessionEvent: Equatable {
    /// Bridge `pipChange` enter (standard or legacy presentation mode).
    case enter
    /// Bridge `pipChange` exit (standard or legacy presentation mode).
    case exit
    /// The embed document was replaced; any session belonged to the old document.
    case documentReloaded
}

/// What the view model must do for a transition.
enum TOSJSPiPSessionAction: Equatable {
    /// Duplicate event (already in the target phase): change nothing, log nothing.
    case none
    /// Became active: stop/disarm the AVKit fallback so only one PiP window exists.
    case enteredJS
    /// Became inactive from pending/active: mirror AVKit activity, re-arm auto-PiP.
    case exitedJS
    /// Reload killed the session's document: clear the stale JS flags.
    case clearedStaleOnReload
}

enum TOSJSPiPSessionReducer {
    /// Maps the view model's two JS flags onto a session phase. Active wins if
    /// both happen to be set (defensive; production sets pending=false on enter).
    static func state(isActive: Bool, isPending: Bool) -> TOSJSPiPSessionState {
        if isActive { return .active }
        if isPending { return .pending }
        return .inactive
    }

    /// The transition table:
    /// - enter: inactive/pending → active (`.enteredJS`); active → `.none` (duplicate report)
    /// - exit: pending/active → inactive (`.exitedJS`); inactive → `.none` (duplicate report)
    /// - documentReloaded: pending/active → inactive (`.clearedStaleOnReload`); inactive → `.none`
    static func transition(
        from state: TOSJSPiPSessionState,
        event: TOSJSPiPSessionEvent
    ) -> (newState: TOSJSPiPSessionState, action: TOSJSPiPSessionAction) {
        switch (state, event) {
        case (.active, .enter):
            return (.active, .none)
        case (_, .enter):
            return (.active, .enteredJS)
        case (.inactive, .exit):
            return (.inactive, .none)
        case (_, .exit):
            return (.inactive, .exitedJS)
        case (.inactive, .documentReloaded):
            return (.inactive, .none)
        case (_, .documentReloaded):
            return (.inactive, .clearedStaleOnReload)
        }
    }
}

// MARK: - Swipe-down pop-up decision (pure, cross-platform)
//
// W8 pop-up-first rule for a TOS swipe-down release past threshold: open the
// Picture-in-Picture pop-up (AVKit transplant first, then the existing JS
// enter); only when no pop-up attempt can be made now does the caller fall
// back to the W7 mini-player minimize. Kept outside `#if os(iOS)` on purpose
// (like `TOSJSPiPSessionReducer` above) so the decision is unit-testable
// without AVKit, a WKWebView, or iOS.

/// What a TOS swipe-down release past threshold should do about the pop-up.
enum TOSSwipeDownPopupDecision: Equatable {
    /// Start the AVKit video-call transplant now (prepared and possible).
    case startAVKitPiP
    /// AVKit cannot start now; use the existing JS `enterPictureInPicture`
    /// path (its built-in AVKit fallback still applies if JS fails).
    case startJSPiP
    /// A pop-up is already active or starting: start nothing again and do
    /// not also minimize to the mini-player.
    case alreadyStarting
    /// No pop-up attempt is possible now: fall back to the mini-player.
    case fallBackToMini
}

enum TOSSwipeDownPopupReducer {
    /// Pop-up-vs-fallback decision from the availability booleans sampled by
    /// `TOSPlayerViewModel.startPictureInPicturePopup()` at gesture release:
    /// - `isPictureInPictureActiveOrStarting`: any PiP session active or in
    ///   flight (JS pending/active or AVKit active/starting) — checked first
    ///   so exactly one start attempt ever runs and an in-flight pop-up is
    ///   never doubled by a mini-player minimize.
    /// - `isPipEnabled`: the user's PiP setting; off means no new attempt.
    /// - `canStartAVKitNow`: a prepared AVKit controller exists and reports
    ///   `isPictureInPicturePossible` right now (sampled after `prepare()`).
    /// - `canEnterJSPiP`: the manual PiP button's JS-enter preconditions
    ///   (player ready, embed frame known, PiP supported on this device).
    static func decision(
        isPipEnabled: Bool,
        isPictureInPictureActiveOrStarting: Bool,
        canStartAVKitNow: Bool,
        canEnterJSPiP: Bool
    ) -> TOSSwipeDownPopupDecision {
        if isPictureInPictureActiveOrStarting { return .alreadyStarting }
        guard isPipEnabled else { return .fallBackToMini }
        if canStartAVKitNow { return .startAVKitPiP }
        if canEnterJSPiP { return .startJSPiP }
        return .fallBackToMini
    }
}

// MARK: - Swipe-down pop-up → mini + Home (pure, cross-platform)
//
// W9 ordering for a TOS swipe-down release past threshold: try the pop-up
// first (`startPictureInPicturePopup()`), then — whether the pop-up started
// or fell back to the mini-player — minimize so the underlying tabs are
// reachable, then navigate Home exactly once via the existing
// `.smartTubeOpenSection` route. A release without dismiss intent
// (spring-back under threshold) reaches neither action. Kept outside
// `#if os(iOS)` on purpose (like the reducers above) so the ordering is
// unit-testable without AVKit, a WKWebView, or iOS.

/// One in-order step the swipe-down closure performs after the pop-up attempt.
enum TOSPopupHomeAction: Equatable {
    /// `tosState.minimize()` — collapse fullscreen so the tabs are reachable.
    case minimize
    /// Post `.smartTubeOpenSection` for Home — land on the Home tab.
    case goHome
}

/// Which path a granted swipe-down took, for the single `[pip]` outcome log.
enum TOSPopupHomePath: Equatable {
    /// `startPictureInPicturePopup()` accepted an attempt (AVKit or JS).
    case popup
    /// No pop-up attempt could start now; mini-player fallback.
    case fallback

    /// Token used in the `[pip]` outcome line (`path=popup|fallback`).
    var logLabel: String {
        switch self {
        case .popup: return "popup"
        case .fallback: return "fallback"
        }
    }
}

/// The ordered actions (and taken path) for one swipe-down release.
struct TOSPopupHomeOutcome: Equatable {
    var actions: [TOSPopupHomeAction]
    var path: TOSPopupHomePath?
}

enum TOSPopupHomeReducer {
    /// Maps release intent + pop-up start result onto the W9 actions:
    /// - `hasDismissIntent == false` (spring-back): no actions, no path —
    ///   no minimize, no navigation.
    /// - `hasDismissIntent == true`: always `[.minimize, .goHome]` in that
    ///   order, exactly once each; `popupStarted` only selects the path.
    ///
    /// Async `failedToStart` after a synchronous popup success never
    /// re-enters this reducer: the AVKit delegate (`handleFailedToStart…`)
    /// restores the web view inline and clears PiP state, leaving the
    /// already-minimized Home landing (the fallback outcome) in place —
    /// navigation therefore happens exactly once per granted release.
    /// W10: the delegate consults `PiPStartFailurePolicy` and only lands
    /// (minimize + Home) itself when the store is somehow still
    /// `.fullScreen`; `.miniPlayer` there is `.alreadyLanded`.
    static func outcome(hasDismissIntent: Bool, popupStarted: Bool) -> TOSPopupHomeOutcome {
        guard hasDismissIntent else { return TOSPopupHomeOutcome(actions: [], path: nil) }
        return TOSPopupHomeOutcome(
            actions: [.minimize, .goHome], path: popupStarted ? .popup : .fallback)
    }
}

// MARK: - PiP start-failure failback (pure, cross-platform, W10)
//
// Where the user lands when AVKit reports `failedToStart`
// asynchronously, per start origin × store presentation. Shared by both
// players (TOS `handleFailedToStart…`, AVPlayer `PiPDelegate` via the
// TopBar swipe helper) so the rule lives in exactly one place. Kept
// outside `#if os(iOS)` on purpose (like the reducers above) so it is
// unit-testable without AVKit, a WKWebView, or iOS.

/// Why a PiP start was issued. Only `.swipeDownPopUp` may land the user;
/// every other origin preserves today's behavior exactly.
enum PiPStartFailureOrigin: Equatable, Sendable {
    /// Swipe-down pop-up attempt (TOS AVKit/JS, AVPlayer swipe helper).
    case swipeDownPopUp
    /// Manual PiP button (TOS JS→AVKit fallback, AVPlayer PiP button).
    case manualButton
    /// AVKit auto-start on backgrounding (no explicit start call).
    case backgroundAutoStart
    /// Untagged/generic start (default).
    case other

    /// Token used in the single `[pip]` failure log line.
    var logLabel: String {
        switch self {
        case .swipeDownPopUp: return "swipe-down"
        case .manualButton: return "manual-button"
        case .backgroundAutoStart: return "background-auto"
        case .other: return "other"
        }
    }
}

/// What a `failedToStart` handler should do about the landing (after its
/// normal cleanup, which is unchanged).
enum PiPStartFailureLanding: Equatable, Sendable {
    /// Swipe-born failure while still full-screen: the user would be
    /// stranded in fullscreen with no mini-player, so land on the
    /// mini-player + Home now (`minimize()` then `goHome`).
    case landOnMiniPlayerAndHome
    /// Swipe-born failure, but presentation is already `.miniPlayer`:
    /// the W9 swipe caller minimized + navigated Home synchronously
    /// right after issuing the start, so the landing already happened.
    /// Do nothing extra (never a second navigation, never re-expand).
    case alreadyLanded
    /// Non-swipe origin, or `.hidden`: keep the current presentation
    /// exactly as before W10 (manual/background failures stay put;
    /// hidden is never resurrected).
    case keepCurrentPresentation

    /// Token used in the single `[pip]` failure log line.
    var logLabel: String {
        switch self {
        case .landOnMiniPlayerAndHome: return "land-mini-home"
        case .alreadyLanded: return "already-landed"
        case .keepCurrentPresentation: return "keep-presentation"
        }
    }
}

enum PiPStartFailurePolicy {
    /// The failback table:
    /// - swipe + `.fullScreen` → `.landOnMiniPlayerAndHome` (the one
    ///   provable gap: failure delivered before the caller's synchronous
    ///   minimize, or any non-minimizing pop-up caller)
    /// - swipe + `.miniPlayer` → `.alreadyLanded` (normal W9 async case)
    /// - swipe + `.hidden`, and every non-swipe origin at any phase →
    ///   `.keepCurrentPresentation`
    static func landing(
        origin: PiPStartFailureOrigin,
        phase: PopupRestorePhase
    ) -> PiPStartFailureLanding {
        guard origin == .swipeDownPopUp else { return .keepCurrentPresentation }
        switch phase {
        case .fullScreen: return .landOnMiniPlayerAndHome
        case .miniPlayer: return .alreadyLanded
        case .hidden: return .keepCurrentPresentation
        }
    }
}
