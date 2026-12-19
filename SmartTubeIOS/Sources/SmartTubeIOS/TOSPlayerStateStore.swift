import Foundation

#if os(iOS)
import SwiftUI
import UIKit
import SmartTubeIOSCore
import os

private let tosStoreLog = Logger(subsystem: appSubsystem, category: "TOSPlayerStateStore")

// MARK: - TOSPlayerStateStore
//
// iOS equivalent of PlayerStateStore, but for the WKWebView-backed TOS player.
// Owns TOSPlayerViewModel (and its WKWebView) so it survives TOSPlayerView
// dismiss/re-present cycles — enabling mini-player audio continuity.
//
// Presentation state:
//   .hidden     — no video loaded, WKWebView released
//   .miniPlayer — audio continues in TOSMiniPlayerView, TOSPlayerView dismissed
//   .fullScreen — TOSPlayerView presented as a full-screen cover
//
// Lifecycle:
//   play(video:api:)  → create/reload vm, set .fullScreen
//   minimize()        → set .miniPlayer (vm/WKWebView kept alive, audio continues)
//   expand()          → set .fullScreen (re-present TOSPlayerView)
//   stop()            → vm.pause() + vm.saveProgress(), release vm, set .hidden
//
// Network reconnect (PL-01) is handled inside the VM itself
// (`.networkDidBecomeAvailable` → one bounded policy-gated embed reload),
// so it also works while minimized; this store only guarantees teardown —
// `cancel()` in play()/stop() ends the session before the VM is replaced
// or released (see TOSPlayerViewModel.resetNetworkReconnectSession).

@MainActor
@Observable
public final class TOSPlayerStateStore {

    // MARK: - Presentation state

    public enum Presentation: Equatable {
        case hidden
        case miniPlayer
        case fullScreen
    }

    public private(set) var presentation: Presentation = .hidden

    /// The video currently loaded or playing. Non-nil when presentation != .hidden.
    public private(set) var currentVideo: Video?

    // MARK: - Per-video fallback guard
    //
    // When the embed fires a fatal error (embeddingDisabled / notFound), we mark that
    // videoId so the next play() call routes to AVPlayer instead of TOS again.
    // Cleared when a different video is opened.
    public private(set) var fallbackVideoId: String?

    // MARK: - Owned view model
    //
    // Optional — nil when presentation == .hidden (WKWebView released).
    // The view model lives here, not in TOSPlayerView's @State, so the WKWebView
    // keeps running after the view is dismissed to mini-player.
    // Internal (not public) because TOSPlayerViewModel is an internal type;
    // all consumers (TOSPlayerView, TOSMiniPlayerView) are in the same module.
    private(set) var vm: TOSPlayerViewModel?

    // MARK: - Navigation history (swipe-right / "previous")
    //
    // Pushed in play(video:api:) whenever a *different* video is opened while one
    // is already loaded. popHistory() is used by TOSPlayerView's onPlayPrevious
    // wiring to re-play the prior video on swipe-right. Capped at 20 entries so
    // Video objects don't accumulate without bound across a long swipe session.
    private static let maxHistoryDepth = 20
    private(set) var history: [Video] = []

    // MARK: - Seen video IDs (loop prevention)
    //
    // Accumulates the ID of every video played in this session. Passed to each
    // new TOSPlayerViewModel so its fetchRelatedVideos() can filter them out —
    // prevents the same video from cycling back on repeated swipes.
    private var seenVideoIds: Set<String> = []

    // MARK: - Imperative dismiss hook

    /// Set by LandscapePresenter's coordinator when the TOS full-screen player is
    /// presented. Fired imperatively by minimize() / stop() to bypass the SwiftUI
    /// update-propagation pause that occurs when the presenting VC's view is removed
    /// from the window by UIKit's .fullScreen presentation style (so
    /// updateUIViewController never fires while the cover is on screen). Mirrors
    /// PlayerStateStore.dismissPlayerAction — see FullScreenPlayerDismissible.
    var dismissPlayerAction: (() -> Void)?

    // MARK: - App lifecycle observer (Picture in Picture)

    /// UIKit-level observer for willResignActive / didBecomeActive. Installed here
    /// (not via SwiftUI scenePhase) because the full-screen TOS cover pauses the
    /// presenting SwiftUI view's updates while it is on screen.
    @ObservationIgnored private var pipLifecycleObserver: TOSPiPLifecycleObserver?

    // MARK: - Init

    public init() {
        let observer = TOSPiPLifecycleObserver()
        pipLifecycleObserver = observer
        observer.store = self

        // Test-only: listen for the "takesnapshot" Darwin notification so
        // XCUITest can ask the running app to capture the WKWebView's
        // rendered content and write it to a known file path. The test
        // simulator's WKWebView is in a hidden state when the inline
        // presentation path is used (the SwiftUI `.overlay` puts the
        // WKWebView in a layer that iOS marks `document.hidden=true`),
        // so `XCUIScreen.main.screenshot()` returns a black image.
        // `webView.takeSnapshot` bypasses view visibility — it captures
        // the actual rendered web content. The test posts
        // `com.void.smarttube.tosplayer.takesnapshot`, waits for
        // `com.void.smarttube.tosplayer.snapshot.taken` (posted by
        // `TOSPlayerViewModel.takeSnapshot`), then reads the file.
        Self.installSnapshotListener()
    }

    /// One-time (per app launch) install of the Darwin notification observer
    /// for the test-only takesnapshot path. Idempotent.
    private static var hasInstalledSnapshotListener = false
    private static func installSnapshotListener() {
        guard !hasInstalledSnapshotListener else { return }
        hasInstalledSnapshotListener = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        // Use a sentinel object as the observer — the actual work happens
        // by reading `TOSPlayerStateStore.activeStore` (set on play()), so
        // we don't need to keep a strong reference to any particular store.
        let observer = Unmanaged.passRetained(SnapshotObserver()).toOpaque()
        CFNotificationCenterAddObserver(
            center,
            observer,
            { (_, _, name, _, _) in
                let path = "/tmp/smarttube-logs/tos_snapshot.png"
                if let vm = TOSPlayerStateStore.activeStore?.vm {
                    tosStoreLog.notice("[snapshot] takesnapshot received — capturing to \(path, privacy: .public)")
                    vm.takeSnapshot(to: path)
                } else {
                    tosStoreLog.notice(
                        "[snapshot] takesnapshot received but no active vm — posting snapshot.taken anyway")
                    CFNotificationCenterPostNotification(
                        CFNotificationCenterGetDarwinNotifyCenter(),
                        CFNotificationName("com.void.smarttube.tosplayer.snapshot.taken" as CFString),
                        nil, nil, true
                    )
                }
            },
            "com.void.smarttube.tosplayer.takesnapshot" as CFString,
            nil,
            .deliverImmediately
        )
    }

    /// Tracks the most-recently-active TOSPlayerStateStore so the snapshot
    /// observer (a global singleton) can find the current vm. Multiple stores
    /// could exist in theory (tests / multi-window), but in practice the app
    /// has a single one in the environment.
    fileprivate static var activeStore: TOSPlayerStateStore?

    /// The store of the currently playing TOS session (set on `play()`),
    /// for the PiP restore delegate in `TOSPlayerViewModel+PictureInPicture`
    /// to call `restoreFromPictureInPicture()` after transplant-back.
    static var active: TOSPlayerStateStore? { activeStore }
    private func setActive() { Self.activeStore = self }
    private func setInactive() {
        if Self.activeStore === self { Self.activeStore = nil }
    }

    // MARK: - Actions

    /// Load `video` and present the TOS player full-screen.
    /// If the same video is already loaded and playing, just expands.
    /// `incognito` (#94) is not honored when re-expanding an already-loaded video —
    /// its vm was already created with whatever incognito value applied at that time.
    public func play(video: Video, api: InnerTubeAPI, incognito: Bool = false) {
        tosStoreLog.notice(
            "[TOSPlayerStateStore] play — id=\(video.id) currentPresentation=\(String(describing: self.presentation))")

        // Whether the full-screen player is already showing (swipe navigation, or a deep
        // link / widget tap while watching): its view is not re-created for the new vm.
        let playerAlreadyOnScreen = presentation == .fullScreen && vm != nil

        if vm?.videoId == video.id, presentation == .miniPlayer {
            // Same video minimized — just re-expand. While a PiP pop-up owns
            // the web view, expand() is a no-op by design (W9): the pop-up's
            // own restore gesture is the way back to full-screen, then.
            expand()
            return
        }

        // Stop and release any previous session. `cancel()` also ends the
        // VM's network-reconnect session (PL-01): a retry scheduled for
        // the outgoing video can never reload its embed into this new
        // session (no duplicate audio, no stale-session resurrection).
        if let existingVM = vm {
            existingVM.pause()
            existingVM.cancel()
            existingVM.saveProgress()
        }

        // Push the outgoing video onto the navigation history so swipe-right
        // (playPrevious) can return to it. FIFO-evict when the cap is reached.
        if let current = currentVideo, current.id != video.id {
            if history.count >= Self.maxHistoryDepth { history.removeFirst() }
            history.append(current)
        }

        // Clear fallback guard when opening a new video.
        if fallbackVideoId != video.id {
            fallbackVideoId = nil
        }

        seenVideoIds.insert(video.id)
        let newVM = TOSPlayerViewModel(
            videoId: video.id, title: video.title, channelId: video.channelId, channelTitle: video.channelTitle,
            thumbnailURL: video.thumbnailURL, playlistId: video.playlistId, playlistIndex: video.playlistIndex,
            startTime: 0, isIncognito: incognito, viewCount: video.viewCount,
            publishedTimeText: video.publishedTimeText, publishedAt: video.publishedAt,
            videoDescription: video.description, api: api, isLiveHint: video.isLive)
        #if os(iOS)
        newVM.isLive = video.isLive
        #endif
        newVM.seenVideoIds = seenVideoIds
        newVM.setNavigationContext(hasPrevious: !history.isEmpty)
        // Wire swipe-navigation callbacks here (not in TOSPlayerView.onAppear) so
        // every vm created by a swipe-driven play() — not just the first — gets
        // working onPlayNext/onPlayPrevious. SwiftUI's .onAppear fires once per
        // view identity and does not re-run when tosState.vm is swapped out from
        // under an already-presented TOSPlayerView, so re-wiring only on initial
        // appearance would leave the second-and-later vm's callbacks nil.
        // [weak self] avoids a retain cycle: self -> vm -> closure -> self.
        newVM.onPlayNext = { [weak self] next in
            self?.play(video: next, api: api)
        }
        newVM.onPlayPrevious = { [weak self] in
            guard let prev = self?.popHistory() else { return }
            self?.play(video: prev, api: api)
        }
        self.vm = newVM
        self.currentVideo = video
        self.presentation = .fullScreen
        setActive()
        tosStoreLog.notice("[TOSPlayerStateStore] play — presentation set to .fullScreen, vm created for \(video.id)")
        // When a new vm replaces the one on an already-presented full-screen player,
        // YouTubeWebPlayerView is not re-created, so its window-ready callback (the only
        // trigger that loads the embed since startIfNeeded() became a no-op) never fires
        // for the new vm, leaving a black player. Start it directly; the method's own
        // delay and hasStartedLoading guard keep this safe. A first open still waits for
        // the window-ready callback (the cover animation must finish first).
        if playerAlreadyOnScreen {
            newVM.startIfNeededWhenWindowReady()
        }
    }

    /// Pops and returns the most recent video from the swipe-navigation history,
    /// or `nil` if there is none. Used by TOSPlayerView's onPlayPrevious wiring.
    func popHistory() -> Video? {
        history.isEmpty ? nil : history.removeLast()
    }

    /// Collapse the full-screen player to the mini-player bar.
    /// The WKWebView keeps running — audio continues.
    public func minimize() {
        tosStoreLog.notice(
            "[TOSPlayerStateStore] minimize — currentPresentation=\(String(describing: self.presentation))")
        guard presentation == .fullScreen else { return }
        // Persist the current position when collapsing to the mini-player so the video
        // resumes from here after minimizing, switching videos, or an app restart.
        vm?.saveProgress()
        let wasActive = vm?.playerState == .playing || vm?.playerState == .buffering
        presentation = .miniPlayer
        let action = dismissPlayerAction
        dismissPlayerAction = nil
        tosStoreLog.notice(
            "[TOSPlayerStateStore] minimize — presentation set to .miniPlayer, dismissPlayerAction=\(action != nil)")
        action?()

        // Defense-in-depth: TOSMiniPlayerLayerView transplants the WKWebView into the
        // mini-player container so the embedded <video> stays attached to the window
        // (visibilityState remains 'visible'). But a brief detach can still occur during
        // the SwiftUI/UIKit transition, which pauses the embedded YouTube player. If
        // playback was active before minimizing and hasn't resumed shortly after,
        // explicitly resume it.
        guard wasActive else { return }
        let resumeVM = vm
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, self.presentation == .miniPlayer, self.vm === resumeVM else { return }
            // Do not fight an active or starting PiP: the PiP controller owns
            // playback/resume while the video is in the floating PiP window.
            let pipActiveOrStarting =
                (resumeVM?.isPictureInPictureActive ?? false)
                || (resumeVM?.pictureInPictureController?.isActiveOrStarting ?? false)
            if pipActiveOrStarting {
                tosStoreLog.notice(
                    "[TOSPlayerStateStore] minimize — PiP active/starting, skipping play() re-assert")
                return
            }
            let state = resumeVM?.playerState
            if state != .playing, state != .buffering {
                tosStoreLog.notice(
                    "[TOSPlayerStateStore] minimize — playback did not resume (state=\(String(describing: state))), calling vm.play()"
                )
                resumeVM?.play()
            }
        }
    }

    /// Expand the mini-player back to full-screen.
    ///
    /// W9: while a PiP pop-up is active or starting, this is a no-op. The
    /// pop-up owns the WKWebView (AVKit transplant or JS PiP), and the
    /// full-screen host refuses to attach it while PiP is active
    /// (`YouTubeWebPlayerView`), so presenting the full-screen cover now
    /// would show an empty/black player and strand the web view in the
    /// mini container it transplants back to on restore. The pop-up's
    /// restore gesture (`restoreFromPictureInPicture()`) is the expand
    /// path in that state; once the pop-up has stopped, a mini-player tap
    /// expands normally again.
    public func expand() {
        tosStoreLog.notice(
            "[TOSPlayerStateStore] expand — currentPresentation=\(String(describing: self.presentation))")
        switch PopupRestorePolicy.miniExpandDecision(
            phase: popupRestorePhase,
            isPictureInPictureActiveOrStarting: isPictureInPictureActiveOrStarting)
        {
        case .expand:
            presentation = .fullScreen
            tosStoreLog.notice("[TOSPlayerStateStore] expand — presentation set to .fullScreen")
        case .blockedByPictureInPicture:
            tosStoreLog.notice(
                "[TOSPlayerStateStore] expand ignored — PiP pop-up active/starting owns the web view; restore the pop-up to expand"
            )
        case .none:
            return
        }
    }

    /// Restore landing after a PiP pop-up restore (tap on the pop-up).
    ///
    /// Contract for the AVKit/JS PiP restore owner
    /// (`TOSPlayerViewModel+PictureInPicture.swift`, not this file): call
    /// this from the restore path (`restoreUserInterface...`) after the
    /// web view has been transplanted back inline. It flips a minimized
    /// player to full-screen so tap-to-restore lands fullscreen (W9 §1.3)
    /// instead of on the mini bar, and it deliberately does not consult
    /// the still-set PiP-active flag — the restore delegate runs before
    /// `didStop` clears it. From full-screen it is a no-op (the cover
    /// never left), and from hidden it must stay a no-op so a close/stop
    /// can never be resurrected into a player. Playback resume stays with
    /// the PiP file's existing restore handling; this only moves
    /// presentation.
    public func restoreFromPictureInPicture() {
        tosStoreLog.notice(
            "[TOSPlayerStateStore] restoreFromPictureInPicture — currentPresentation=\(String(describing: self.presentation))"
        )
        guard vm != nil, currentVideo != nil,
            PopupRestorePolicy.pictureInPictureRestoreDecision(phase: popupRestorePhase) == .expand
        else { return }
        presentation = .fullScreen
        tosStoreLog.notice(
            "[TOSPlayerStateStore] restoreFromPictureInPicture — presentation set to .fullScreen")
    }

    /// Presentation mapped onto the pure restore policy's phase enum.
    private var popupRestorePhase: PopupRestorePhase {
        switch presentation {
        case .hidden: return .hidden
        case .miniPlayer: return .miniPlayer
        case .fullScreen: return .fullScreen
        }
    }

    /// True while any PiP path owns or is acquiring the web view. Mirrors
    /// the view model's private `isPictureInPictureActiveOrStarting` in
    /// `TOSPlayerViewModel+PictureInPicture.swift` signal for signal
    /// (AVKit active/starting, JS PiP active/pending, shared active flag).
    private var isPictureInPictureActiveOrStarting: Bool {
        guard let vm else { return false }
        return vm.isPictureInPictureActive
            || vm.isJavaScriptPictureInPictureActive
            || vm.isJavaScriptPictureInPicturePending
            || (vm.pictureInPictureController?.isActiveOrStarting ?? false)
    }

    // MARK: - Picture in Picture (auto-enter when leaving the app)

    /// Called from `TOSPiPLifecycleObserver` when UIKit is about to resign active
    /// (Home swipe / app switcher / locking the phone). Prepares the AVKit PiP
    /// controller and enables auto-start-from-inline; iOS itself puts the video into
    /// the system PiP window as the app backgrounds (no explicit JS start needed).
    func handleWillResignActiveForPictureInPicture() {
        guard presentation != .hidden, let vm else { return }
        guard vm.settings.pipEnabled else { return }
        tosStoreLog.notice(
            "[TOSPlayerStateStore] willResignActive — preparing auto-PiP for \(vm.videoId, privacy: .public)")
        vm.preparePictureInPictureForBackground()
    }

    /// Called when the app becomes active again. Does not stop PiP here: PiP
    /// stop/restore is driven only by AVKit delegate callbacks (Element X pattern),
    /// avoiding a race with the restore delegate. The vm clears its auto-arm flag,
    /// lifts WebKit's media suspension, and resumes inline playback when appropriate
    /// (also covers the in-app mini-player case, where TOSPlayerView is not mounted
    /// to see scenePhase).
    func handleDidBecomeActiveForPictureInPicture() {
        guard let vm else { return }
        vm.handleAppBecameActiveFromBackground()
        vm.handleForeground()
    }

    /// Stop playback completely, release the WKWebView, and hide all player UI.
    public func stop() {
        tosStoreLog.notice("[TOSPlayerStateStore] stop — currentPresentation=\(String(describing: self.presentation))")
        vm?.exitPictureInPictureIfActive()
        vm?.pause()
        vm?.saveProgress()
        vm?.clearNowPlayingInfo()
        // Cancel in-flight fetches, release the idle-timer assertion, and stop any
        // lingering PiP before dropping the last reference to the view model.
        // `cancel()` also invalidates any scheduled reconnect reload
        // (PL-01) and, on the VM's deinit, its notification subscription —
        // after stop() nothing may restart this session's audio.
        vm?.cancel()
        vm?.onPlayNext = nil
        vm?.onPlayPrevious = nil
        vm = nil
        currentVideo = nil
        presentation = .hidden
        seenVideoIds = []
        history = []
        setInactive()
        let action = dismissPlayerAction
        dismissPlayerAction = nil
        tosStoreLog.notice(
            "[TOSPlayerStateStore] stop — presentation set to .hidden, vm released, dismissPlayerAction=\(action != nil)"
        )
        action?()
    }

    /// Mark a video as requiring AVPlayer fallback (embedding disabled / not found).
    /// The next play() call for this videoId will be routed to AVPlayer by the caller.
    public func markFallback(videoId: String) {
        tosStoreLog.notice("[TOSPlayerStateStore] markFallback — videoId=\(videoId)")
        fallbackVideoId = videoId
    }
}

// MARK: - SnapshotObserver (test-only)
//
// Sentinel object that the Darwin notification observer holds a strong reference
// to (via `Unmanaged.passRetained`). The observer closure itself doesn't use
// the observer — it looks up the active TOSPlayerStateStore via the static
// `activeStore` property — but CFNotificationCenter requires a non-nil
// observer pointer to be passed to `CFNotificationCenterAddObserver`. Without
// this object, the observer pattern leaks / misbehaves.
private final class SnapshotObserver: NSObject {}

// MARK: - TOSPiPLifecycleObserver
//
// UIKit-level app lifecycle observer for auto-PiP. Selector-based observers run on
// the posting thread (main for UIApplication notifications); store access is
// hopped onto the main actor explicitly so Swift 6 strict concurrency is happy.
// `@unchecked Sendable` mirrors ScriptMessageProxy/ScriptMessageHandler proxies:
// `store` is only written once at init (on the main actor) and only read on the
// main thread afterwards, but the class itself must be Sendable for `self` to be
// captured by the `@MainActor` closure below. Without it Swift 6 reports
// "Sending 'self' risks causing data races".
private final class TOSPiPLifecycleObserver: NSObject, @unchecked Sendable {
    weak var store: TOSPlayerStateStore?

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(appWillResignActive(_:)),
            name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(
            self, selector: #selector(appDidBecomeActive(_:)),
            name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func appWillResignActive(_ notification: Notification) {
        MainActor.assumeIsolated { [weak store] in
            store?.handleWillResignActiveForPictureInPicture()
        }
    }

    @objc private func appDidBecomeActive(_ notification: Notification) {
        MainActor.assumeIsolated { [weak store] in
            store?.handleDidBecomeActiveForPictureInPicture()
        }
    }
}

// MARK: - MainTabView pipeline-exclusivity glue (iOS)
//
// Backs the two `onChange` guards next to RootView's full-screen covers:
// whichever pipeline just entered full-screen stops the other pipeline if
// it is still mini/full-screen. PlayerRouter already stops the other on
// its paths, but direct opens bypass it (DownloadsView plays AVPlayer
// without stopping a TOS mini-player), which would leave the other
// pipeline's audio playing underneath the new cover. The stores arrive
// as parameters so the decision stays in the pure policy below; stopping
// the other pipeline lands it on .hidden,
// which the policy answers with nil, so the handlers cannot ping-pong.
extension MainTabView {
    /// Store presentations mapped onto the pure exclusivity policy's phases.
    static func pipelinePhase(
        _ presentation: PlayerStateStore.Presentation
    ) -> PipelinePresentationPhase {
        switch presentation {
        case .hidden: return .hidden
        case .miniPlayer: return .miniPlayer
        case .fullScreen: return .fullScreen
        }
    }

    static func pipelinePhase(
        _ presentation: TOSPlayerStateStore.Presentation
    ) -> PipelinePresentationPhase {
        switch presentation {
        case .hidden: return .hidden
        case .miniPlayer: return .miniPlayer
        case .fullScreen: return .fullScreen
        }
    }

    /// Stop whichever pipeline `PlayerPipelineExclusivityPolicy` selects
    /// after `changedPipeline`'s presentation changed; no-op when it
    /// selects none. Called from RootView's cover `onChange` handlers with
    /// the environment stores.
    @MainActor
    func stopOtherPipelineIfNeeded(
        changedPipeline: PlayerPipelineExclusivityPolicy.Pipeline,
        avStore: PlayerStateStore,
        tosStore: TOSPlayerStateStore
    ) {
        let isAVChanged = changedPipeline == .avPlayer
        let changedPhase =
            isAVChanged
            ? Self.pipelinePhase(avStore.presentation) : Self.pipelinePhase(tosStore.presentation)
        let otherPhase =
            isAVChanged
            ? Self.pipelinePhase(tosStore.presentation) : Self.pipelinePhase(avStore.presentation)
        switch PlayerPipelineExclusivityPolicy.pipelineToStop(
            changedPipeline: changedPipeline,
            changedPhase: changedPhase,
            otherPhase: otherPhase)
        {
        case .avPlayer: avStore.stop()
        case .tos: tosStore.stop()
        case nil: break
        }
    }
}

#endif  // os(iOS)

// MARK: - Pop-up restore decisions (pure, cross-platform)
//
// W9 §1.3 restore coherence for the TOS store, as pure state-transition
// decisions so they are unit-testable without UIKit/WKWebView (same pattern
// as `TOSJSPiPSessionReducer`). Kept outside `#if os(iOS)` on purpose:
// `swift test` builds for macOS, where `TOSPlayerStateStore` does not exist.
//
// Why these rules: after a swipe-down pop-up start the store is minimized
// (`.miniPlayer`) while the system PiP window owns the WKWebView. In that
// state a mini-player expand tap must not present the full-screen cover
// (its host cannot attach the web view until PiP stops), and the pop-up's
// restore gesture must land full-screen. A close/stop (`.hidden`) must
// never be resurrected by either path.

/// Mirror of `TOSPlayerStateStore.Presentation` for the pure decisions.
enum PopupRestorePhase: Equatable, Sendable {
    case hidden
    case miniPlayer
    case fullScreen
}

/// What a restore-related store action should do.
enum PopupRestoreDecision: Equatable, Sendable {
    /// Move presentation to full-screen.
    case expand
    /// A PiP pop-up is active/starting and owns the web view: expanding
    /// now would present an empty cover and strand the web view in the
    /// wrong host. The pop-up restore is the expand gesture instead.
    case blockedByPictureInPicture
    /// Nothing to do (not minimized, or already stopped).
    case none
}

enum PopupRestorePolicy {
    /// Mini-player expand tap (also the same-video re-tap path in `play`):
    /// - `.miniPlayer` without an active/starting pop-up → `.expand`
    /// - `.miniPlayer` with an active/starting pop-up →
    ///   `.blockedByPictureInPicture`
    /// - any other phase → `.none`
    static func miniExpandDecision(
        phase: PopupRestorePhase,
        isPictureInPictureActiveOrStarting: Bool
    ) -> PopupRestoreDecision {
        guard phase == .miniPlayer else { return .none }
        return isPictureInPictureActiveOrStarting ? .blockedByPictureInPicture : .expand
    }

    /// PiP tap-to-restore landing: `.miniPlayer` → `.expand` full-screen;
    /// `.fullScreen` (pop-up started from full-screen, cover never left)
    /// and `.hidden` (already closed/stopped — never resurrect) → `.none`.
    /// The PiP-active flag is not consulted: the AVKit restore delegate
    /// runs before `didStop` clears it.
    static func pictureInPictureRestoreDecision(
        phase: PopupRestorePhase
    ) -> PopupRestoreDecision {
        phase == .miniPlayer ? .expand : .none
    }
}

// MARK: - Pipeline exclusivity decisions (pure, cross-platform)
//
// Which of the AVPlayer/TOS pipelines RootView's cover guards must stop
// when a presentation just changed. The AVPlayer and TOS pipelines are
// mutually exclusive (PlayerRouter stops the other before opening a
// video), but not every open goes through the router — e.g. DownloadsView
// plays AVPlayer directly. Without this second line of defence that
// leaves the other pipeline minimized with its audio still playing
// underneath the new full-screen cover. Pure so the decision is
// unit-testable without UIKit (same pattern as `PopupRestorePolicy`).

/// Mirror of both stores' `Presentation` for the pure exclusivity decision.
enum PipelinePresentationPhase: Equatable, Sendable {
    case hidden
    case miniPlayer
    case fullScreen
}

enum PlayerPipelineExclusivityPolicy {
    /// Which pipeline is playing back (AVPlayer vs TOS WKWebView).
    enum Pipeline: Equatable, Sendable {
        case avPlayer
        case tos
    }

    /// The pipeline to stop when `changedPipeline` just changed phase:
    /// a pipeline that entered full-screen stops the other pipeline
    /// unless it is already hidden. Every other combination (entering
    /// mini/hidden, or the other pipeline already stopped) stops nothing,
    /// so router-ordered hand-offs and stop cascades cannot loop.
    static func pipelineToStop(
        changedPipeline: Pipeline,
        changedPhase: PipelinePresentationPhase,
        otherPhase: PipelinePresentationPhase
    ) -> Pipeline? {
        guard changedPhase == .fullScreen, otherPhase != .hidden else { return nil }
        return changedPipeline == .avPlayer ? .tos : .avPlayer
    }
}

// MARK: - MainTabView mini-player inset (pure, cross-platform)
//
// Moved from RootView.swift with the exclusivity glue above so RootView's
// cover section stays lean; still `MainTabView` API (the AdaptiveTabShell
// tests resolve it exactly as before).

extension MainTabView {
    /// Largest bottom inset a sidebar layout can legitimately report — the
    /// Face ID home indicator (34 pt; iPad reports less). In sidebar mode
    /// (`.sidebarAdaptable`, regular width) there is no bottom tab bar, so the
    /// captured inset should already collapse to at most this. The cap guards
    /// against a phantom tab-bar-sized value surviving a compact → regular
    /// transition (e.g. iPad rotation / Stage Manager resize): without it the
    /// mini player would float a tab-bar height above the bottom edge.
    static let maximumSidebarBottomInset: CGFloat = 34

    static func resolvedMiniPlayerBottomInset(
        captured: CGFloat,
        isRegularWidth: Bool,
        sidebarAdaptableAvailable: Bool
    ) -> CGFloat {
        guard sidebarAdaptableAvailable, isRegularWidth else { return captured }
        return min(max(captured, 0), maximumSidebarBottomInset)
    }
}
