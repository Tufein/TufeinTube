#if !os(tvOS)
import Foundation
import CoreFoundation
import AVFoundation
import WebKit
import SmartTubeIOSCore
import os
#if os(iOS)
import UIKit
#endif

private let tosLog = Logger(subsystem: appSubsystem, category: "TOSPlayer")

// MARK: - YTPlayerState

/// Maps the numeric state code returned by the YouTube IFrame API.
enum YTPlayerState: Int {
    case unstarted = -1
    case ended = 0
    case playing = 1
    case paused = 2
    case buffering = 3
    case cued = 5
    case unknown = 999

    init(raw: Int) {
        self = YTPlayerState(rawValue: raw) ?? .unknown
    }
}

// MARK: - TOSPlayerError

enum TOSPlayerError: Equatable {
    /// Video does not allow embedding (IFrame error 101 / 150).
    case embeddingDisabled
    /// Video not found (IFrame error 100).
    case notFound
    /// Generic IFrame player error.
    case iframeError(Int)
    /// WKWebView failed to load the player page.
    case webViewLoadFailed
    /// YouTube asked for a sign-in inside the embed ("Sign in to confirm you're not a bot",
    /// #158). The embed only has the TV session cookies, and Google sign-in can't complete
    /// inside it, so the standard player (authenticated InnerTube) takes over.
    case signInRequired

    var isFatal: Bool {
        switch self {
        case .embeddingDisabled, .notFound, .webViewLoadFailed, .signInRequired: return true
        case .iframeError(153): return true  // Video player configuration error
        default: return false
        }
    }

    /// Localized user-facing message for fatal errors. Nil for non-fatal errors
    /// (YouTube's own error surface remains authoritative for those).
    var fatalMessage: String? {
        guard isFatal else { return nil }
        switch self {
        case .embeddingDisabled:
            return String(localized: "This video can't be played here.", bundle: .module)
        case .notFound:
            return String(localized: "This video isn't available.", bundle: .module)
        case .webViewLoadFailed:
            return String(localized: "Couldn't load this video.", bundle: .module)
        case .signInRequired:
            return String(localized: "YouTube asked to sign in before playing this video.", bundle: .module)
        case .iframeError:
            return String(localized: "This video can't be played right now.", bundle: .module)
        }
    }
}

extension TOSPlayerError {
    /// Classification for bounded reconnect recovery (PL-01). Only
    /// failures connectivity can plausibly fix are recoverable:
    /// `webViewLoadFailed` and IFrame 153 (player-config check timed out,
    /// often while the page/network was unavailable). Permanent fatals —
    /// embedding disabled, not found, sign-in required — stay
    /// non-recoverable so reconnect never delays their existing
    /// banner/fallback routing (RootView `onFallback`, sign-in → AVPlayer).
    var reconnectFailureKind: PlaybackReconnectFailureKind {
        switch self {
        case .webViewLoadFailed:
            return .webViewLoadFailed
        case .iframeError(let code):
            return PlaybackReconnectFailureKind.classifyIFrameErrorCode(code)
        case .embeddingDisabled, .notFound, .signInRequired:
            return .nonRecoverable
        }
    }
}

// MARK: - TOSPlayerViewModel

/// State owner for the iOS/macOS TOS-compliant YouTube embed player.
///
/// Architecture: loads `https://www.youtube.com/embed/{videoId}` directly in WKWebView
/// (not via the IFrame API in our own HTML), then injects `stateDetectionJS` to poll
/// the `<video>` element and relay state via `window.webkit.messageHandlers.ytCallback`.
///
/// All mutation is `@MainActor`. The `WKScriptMessageHandler` bridge dispatches back
/// to main actor via `Task { @MainActor in ... }`.
@MainActor
@Observable
final class TOSPlayerViewModel: NSObject {

    // MARK: - Public state

    /// Last rate sent to the embedded <video> via `setPlaybackRate` (diagnostics/tests).
    private(set) var lastRequestedPlaybackRate: Double?
    /// Persisted DeArrow branding resolved from VideoPreloadCache for this video.
    var deArrowBranding: DeArrowService.BrandingInfo?
    /// Community title when DeArrow is enabled and a cached override exists.
    var displayTitle: String {
        DeArrowPresentation.displayTitle(
            originalTitle: videoTitle, branding: deArrowBranding, enabled: settings.deArrowEnabled)
    }
    /// Community thumbnail when DeArrow is enabled and a timestamp exists;
    /// otherwise the original thumbnail URL.
    var displayThumbnailURL: URL? {
        DeArrowPresentation.thumbnailURL(
            videoId: videoId, branding: deArrowBranding, enabled: settings.deArrowEnabled)
            ?? thumbnailURL
    }

    var playerState: YTPlayerState = .unstarted
    var currentTime: Double = 0
    var duration: Double = 0
    /// Live/DVR state reported by `stateDetectionJS` (PL-09). `seekTo` /
    /// `seekRelative` consult this via `LiveSeekPolicy` so live seeks are
    /// clamped to a finite DVR window or rejected when none exists.
    var liveMediaState: LiveMediaState = .unknown
    var isReady: Bool = false

    /// Read-only "Stats for nerds" snapshot (S4) built purely from state the
    /// embed/VM already exposes — see `TOSPlaybackStats` for what is included
    /// and deliberately omitted. Adds no playback logic and no network calls;
    /// tick updates to `currentTime`/`playerState`/`liveMediaState` refresh it.
    var playbackStats: TOSPlaybackStats {
        #if os(iOS)
        let pictureInPictureActive: Bool? = isPictureInPictureActive
        #else
        let pictureInPictureActive: Bool? = nil
        #endif
        return TOSPlaybackStats.make(
            from: TOSPlaybackStats.Input(
                videoId: videoId,
                playerState: playerState,
                currentTime: currentTime,
                duration: duration,
                liveMediaState: liveMediaState,
                isLive: isLivePlayback,
                playbackRate: settings.playbackSpeed,
                sponsorSegmentCount: sponsorSegments.count,
                playlistIndex: playlistIndex,
                isPictureInPictureActive: pictureInPictureActive))
    }

    /// Single in-flight history-session resolution; tick callbacks can arrive rapidly.
    var trackingSessionTask: Task<Void, Never>?
    /// Last time tracking-URL resolution came back empty; gates retries in
    /// `ensureTrackingSession()` so a failure doesn't re-fire on every tick.
    var lastTrackingResolveFailureAt: Date?
    /// Non-nil when the player encounters an error that requires falling back.
    var playerError: TOSPlayerError? = nil
    /// A revision lets repeated requests refresh the native controls' hide timer,
    /// even when YouTube's own chrome has auto-hidden between surface taps.
    var surfaceTapRevision = 0
    var surfaceTapControlsVisible = false

    // MARK: - SponsorBlock

    var sponsorSegments: [SponsorSegment] = []
    /// The segment currently showing a skip toast, if any.
    var currentToastSegment: SponsorSegment? = nil
    /// The segment an auto-skip most recently jumped past, while its "Skipped — Undo"
    /// toast is still visible (#20). Cleared by `undoAutoSkipDismissTask` after a few
    /// seconds, or immediately by `undoAutoSkip()`. Distinct from `currentToastSegment`
    /// (the manual "tap to skip" toast for showToast-configured categories) — this one
    /// is for the opposite direction: undoing a skip that already happened automatically.
    var recentAutoSkip: SponsorSegment? = nil
    var undoAutoSkipDismissTask: Task<Void, Never>? = nil

    // MARK: - Like / Dislike / Sleep Timer
    //
    // Backed by the shared LikeDislikeController/SleepTimerController
    // (PlayerFeatures/) also used by PlaybackViewModel — both features are pure
    // API/timer operations with no AVPlayer dependency.

    /// Seeded from cached `nextInfo.likeStatus` in `beginWatchtimeTracking()`.
    let likeDislike: LikeDislikeController
    var likeStatus: LikeStatus { likeDislike.likeStatus }
    func like() { likeDislike.like(videoId: videoId) }
    func dislike() { likeDislike.dislike(videoId: videoId) }
    /// Non-nil while a sleep-timer countdown is active; drives the moreButton's label
    /// and the checkmark in its picker submenu. Mirrors `PlaybackViewModel.sleepTimerMinutes`.
    let sleepTimer = SleepTimerController()
    var sleepTimerMinutes: Int? { sleepTimer.sleepTimerMinutes }
    var sleepTimerMode: SleepTimerMode? { sleepTimer.mode }
    var sleepTimerRemainingSeconds: Int? { sleepTimer.remainingSeconds }
    var sleepTimerCountdownLabel: String? { sleepTimer.countdownLabel }

    func setSleepTimer(mode: SleepTimerMode?) {
        if mode == nil {
            setVideoVolume(1.0)
        } else if sleepTimer.mode?.minutes != nil {
            setVideoVolume(1.0)
        }
        guard let mode else {
            sleepTimer.setTimer(mode: nil)
            return
        }
        sleepTimer.setTimer(
            mode: mode,
            fadeOutEnabled: settings.sleepTimerFadeOutEnabled,
            onFade: { [weak self] volume in
                self?.setVideoVolume(volume)
            },
            onFire: { [weak self] in
                self?.setVideoVolume(1.0)
                self?.pause()
                tosLog.notice("[sleepTimer] fired — pausing playback")
            }
        )
    }

    func setSleepTimer(minutes: Int?) {
        setSleepTimer(mode: minutes.map { .minutes($0) })
    }

    /// Sets the embedded <video> element's volume (0...1) via the frame-targeted
    /// JS bridge. Used by the PL-10 sleep-timer fade-out.
    func setVideoVolume(_ volume: Double) {
        let clamped = min(1.0, max(0.0, volume))
        eval(
            "setVideoVolume(\(String(format: "%.3f", clamped)))",
            "(function(){var v=document.querySelector('video');if(v){v.volume=\(String(format: "%.3f", clamped));}return {found: !!v, volume: v ? v.volume : null};})();"
        )
    }

    // MARK: - Comments
    //
    // Backed by the shared CommentsController (PlayerFeatures/) also used by
    // PlaybackViewModel — see TOSPlayerViewModel+Comments.swift for loadComments().

    let comments: CommentsController

    // MARK: - Navigation (swipe left/right)
    //
    // Backs TOSSwipeNavigationOverlay (swipe-left → next, swipe-right → previous).
    // See TOSPlayerViewModel+Navigation.swift for fetchRelatedVideos()/playNext()/playPrevious().

    /// Populated by `fetchRelatedVideos()` once the "ready" bridge message fires.
    var relatedVideos: [Video] = []
    /// Populated alongside `relatedVideos` — same `fetchNextInfo`/cache round trip
    /// already fetches chapters, so there's no extra network cost to also keep them (#10).
    var chapters: [Chapter] = []
    /// Set by `TOSPlayerStateStore.play(video:api:)` via `setNavigationContext(hasPrevious:)`
    /// based on whether a navigation history exists.
    var hasPrevious: Bool = false
    /// Wired by TOSPlayerView to `tosState.play(video:api:)` for the next related video.
    var onPlayNext: ((Video) -> Void)?
    /// Wired by TOSPlayerView to pop `TOSPlayerStateStore.history` and re-play it.
    var onPlayPrevious: (() -> Void)?

    // MARK: - Dependencies

    private(set) var settings: AppSettings = AppSettings()
    /// Used by `fetchSponsorSegments()` (TOSPlayerViewModel+SponsorBlock.swift).
    let sponsorService = SponsorBlockService()
    /// Passed to `likeDislike`/`comments` controllers and used to construct
    /// `tracker` below.
    let api: InnerTubeAPI
    /// Injectable queue store; defaults to the app-wide `.shared` queue. Tests use an
    /// isolated `suiteName` instance so parallel suites cannot clear each other's queue.
    let queueStore: CurrentQueueStore
    /// Center `.networkDidBecomeAvailable` is observed on; `.default` in
    /// production, injected in tests so suites cannot cross-post.
    @ObservationIgnored let notificationCenter: NotificationCenter
    /// Feed/`/next` live metadata hint. Keeps a live stream treated as live even
    /// when the embed reports a zero/unknown duration before DVR metadata arrives.
    var isLiveHint: Bool
    /// Drives watch-position checkpointing (VideoStateStore) and watch-history
    /// reporting (InnerTubeAPI) — parity with the standard PlaybackViewModel's
    /// `tracker`. See `beginWatchtimeTracking()`/`saveProgress()`
    /// (TOSPlayerViewModel+WatchHistory.swift) for where this is begun/used.
    let tracker: WatchtimeTracker

    // MARK: - Internal

    let webView: WKWebView
    /// Used by `fetchSponsorSegments()`/`beginWatchtimeTracking()`/`saveProgress()`/
    /// `like()`/`dislike()` — all in extension files, hence `internal` not `private`.
    let videoId: String
    let videoTitle: String
    /// Used to respect `settings.sponsorBlockExcludedChannels` — mirrors the
    /// channel-exclusion check in `PlaybackViewModel+Loading`'s SponsorBlock phase.
    /// Read by `fetchSponsorSegments()` in TOSPlayerViewModel+SponsorBlock.swift.
    let channelId: String?
    /// Used for Now Playing info (lock screen / Control Center) — see
    /// TOSPlayerViewModel+NowPlaying.swift.
    let channelTitle: String
    let thumbnailURL: URL?
    /// Video metadata carried from the originating `Video` so the watch page
    /// can show the current video's details after a swipe replaces the vm.
    let viewCount: Int?
    let publishedTimeText: String?
    let publishedAt: Date?
    let videoDescription: String?
    /// Authoritative metadata resolved from the WEB `/next` response by
    /// fetchRelatedVideos(). The feed Video often has no view count, so these
    /// are the watch page's real source for "views · date · description".
    var resolvedViewCountText: String?
    var resolvedPublishedTimeText: String?
    var resolvedDescription: String?
    var resolvedOwnerAvatarURL: URL?
    /// Compact like count from `/next` (e.g. "19M").
    var resolvedLikeCountText: String?
    /// Channel subscriber count from `/next` (e.g. "4.57M subscribers").
    var resolvedOwnerSubscriberCountText: String?
    /// Defensive live/upcoming metadata from `/next` (videoPrimaryInfoRenderer /
    /// liveBroadcastDetails / upcomingEventData). Nil until resolved or for VODs.
    var liveStreamInfo: LiveStreamInfo?
    /// Read-only live chat continuation token from `/next`; nil for VODs / chat off.
    var liveChatContinuation: String?
    /// Current subscription state for the playing video's channel (optimistic after tap).
    var channelSubscribed: Bool = false
    /// True while subscribe/unsubscribe is in flight.
    var isUpdatingChannelSubscription: Bool = false
    /// Community dislike estimate from Return YouTube Dislike (when enabled).
    var rydVote: ReturnYouTubeDislikeVote?
    /// Playlist context passed from `Video.playlistId`/`playlistIndex`. Non-nil
    /// when the video was opened from the CurrentQueue or a YouTube playlist.
    let playlistId: String?
    let playlistIndex: Int?
    /// Playlist/queue items loaded for the watch-page "Up next" panel (YT-04).
    var playlistVideos: [Video] = []
    var isLoadingPlaylistVideos: Bool = false
    var playlistTask: Task<Void, Never>?
    /// End-screen cards fetched for VOD playback (YT-04). Gating lives in
    /// `EndCardGating`; the overlay is `TOSEndCardOverlay`.
    var endCards: [EndCard] = []
    var endCardsDismissed: Bool = false
    var endCardsTask: Task<Void, Never>?
    /// Video IDs already played in this session — filtered from suggestions so
    /// the same videos don't cycle back on repeated swipes.
    var seenVideoIds: Set<String> = []
    private let startTime: Double
    /// #94: when true, this video plays without opening a WatchtimeTracker session —
    /// no watch-history entry, no resume-position checkpoint. Set once at init from
    /// the "Play Incognito" context-menu action; does not propagate to whatever plays
    /// next via swipe navigation (a different video the user didn't explicitly mark
    /// incognito reverts to normal recording).
    let isIncognito: Bool
    /// Guards against re-triggering a skip within the same segment.
    /// Mutated by `checkSponsorSkip(at:)` in TOSPlayerViewModel+SponsorBlock.swift.
    var activeSkipEnd: Double? = nil
    /// Set when an auto-skip seek is fired; cleared once a subsequent "tick" confirms
    /// where playback landed (or times out). `seekTo` is a fire-and-forget JS eval with
    /// no completion callback, so the "after" time can only be observed asynchronously
    /// from the next tick — never synchronously right after calling `seekTo`. See
    /// `PendingSkipLog` / the "tick" handler in `handleScriptMessage` for the landing
    /// check (both in TOSPlayerViewModel+SponsorBlock.swift).
    var pendingSkipLog: PendingSkipLog? = nil
    /// The most recently logged toast segment, so `checkSponsorSkip` logs a "toast SHOW"
    /// notice only on the transition into a new segment — not on every tick while the
    /// toast remains visible (which would spam the log at ~4 lines/second).
    var lastLoggedToastSegment: SponsorSegment? = nil
    /// The most recently logged near-end segment (`.skipToPlaybackEnd`), so
    /// `checkSponsorSkip` logs once per segment rather than on every tick until
    /// the video naturally ends.
    var lastLoggedNearEndSegment: SponsorSegment? = nil
    /// Strong reference to the WKWebView's navigation and UI delegate (WKWebView retains it weakly).
    private var navigationDelegate: TOSNavigationDelegate?
    /// Fires the "tickstarted" Darwin notification on the first tick received.
    /// Mutated by `handleScriptMessage(_:)` in TOSPlayerViewModel+WebBridge.swift.
    var hasReceivedFirstTick = false
    /// Fires the "timeadvanced" Darwin notification on the FIRST tick where
    /// `currentTime > 0.1` AND `state == .playing` — i.e. the playhead has
    /// actually moved past the seek-to-start point, which is the strict proof
    /// the video is actually playing (not just buffering at t=0). Mutated by
    /// `handleScriptMessage(_:)` in TOSPlayerViewModel+WebBridge.swift.
    ///
    /// WHY THIS EXISTS — the existing "playing" notification fires on state=1
    /// OR state=3 (buffering), so it can be triggered by the IFrame sitting at
    /// t=0 in a buffering state, which is NOT proof of actual playback. The
    /// iOS UI test (TOSPlayerIOSUITests) gates its "video is actually playing"
    /// assertion on this notification, and the two-screenshot diff that
    /// follows it; without it, the test would pass on a stuck-at-t=0
    /// thumbnail screenshot, which was the previous turn's failure mode.
    var hasReceivedTimeAdvanced = false
    /// Prevents loadEmbed from firing in instances SwiftUI creates-then-discards during init.
    private var hasStartedLoading = false
    /// Stored handle for the in-flight fetchSponsorSegments Task. Cancelled on full dismiss
    /// to prevent a late @Observable mutation after TOSPlayerView teardown.
    var sponsorTask: Task<Void, Never>?
    /// Stored handle for the in-flight fetchRelatedVideos Task. Cancelled on full dismiss
    /// to prevent a late @Observable mutation after TOSPlayerView teardown.
    var navigationTask: Task<Void, Never>?
    /// Stored handle for the in-flight Return YouTube Dislike fetch. Cancelled on dismiss.
    var rydTask: Task<Void, Never>?
    /// Tracks `pause()`'s in-flight `webView.pauseAllMediaPlayback()` call, which can
    /// take a noticeable amount of time to execute inside WebKit's WebContent
    /// process. Without tracking it, a `play()` shortly after a `pause()` races the
    /// delayed call — the video resumes, then the stale pauseAllMediaPlayback()
    /// lands and pauses it again ~0.2-1s later ("press play, stops again").
    /// `play()` awaits this before issuing its play eval so the two cannot reorder.
    /// Mirrors ShortsEmbedPlayerViewModel.pauseAllMediaTask.
    private var pauseAllMediaTask: Task<Void, Never>?
    /// Incremented on every `play()`/`pause()` call. `play()`'s ~400ms verifyPlay
    /// re-assertion checks this is unchanged, so it never overrides a newer
    /// deliberate pause or another play. Mirrors ShortsEmbedPlayerViewModel.
    private var playPauseEpoch: Int = 0
    /// Epoch of the last background force-play, so a single pause episode is
    /// resumed once (Unwatched BackgroundMonitor equivalent).
    private var backgroundForcePlayEpoch: Int?

    // MARK: - Network reconnect recovery (PL-01, `.networkDidBecomeAvailable`)
    //
    // Bounded policy state (Core `PlaybackReconnectPolicy`), mirroring
    // PlaybackViewModel: attempts spent this load/play session, the epoch
    // guarding a scheduled backoff retry, and the subscription task.
    // The VM observes the notification itself (installed in init) so
    // recovery works from the mini-player/background-audio state where
    // TOSPlayerView is dismissed but this VM (owned by
    // TOSPlayerStateStore) is still alive. `cancel()` ends the session.
    @ObservationIgnored var networkReconnectTracker = PlaybackReconnectTracker()
    @ObservationIgnored var networkReconnectEpoch: Int = 0
    @ObservationIgnored var networkReconnectTask: Task<Void, Never>?
    /// Number of reconnect reloads actually performed (diagnostics/tests).
    @ObservationIgnored var networkReconnectRetryCount: Int = 0
    /// Test seam: replaces the embed reload so unit tests can prove a
    /// retry fired without loading a real WKWebView page. The handler's
    /// own state clearing (error/ready/frame) runs before the seam.
    @ObservationIgnored var networkReconnectReloadAction: (() -> Void)?
    /// Subscription task; cancelled in deinit (`nonisolated(unsafe)`
    /// mirrors PlaybackViewModel so deinit can cancel off-actor).
    @ObservationIgnored nonisolated(unsafe) var networkReconnectObserverTask: Task<Void, Never>?

    // MARK: - Picture in Picture (iOS — see TOSPlayerViewModel+PictureInPicture.swift)

    #if os(iOS)
    /// True while the video is in the system Picture-in-Picture window (JavaScript
    /// PiP primary path OR the AVKit fallback transplant).
    var isPictureInPictureActive: Bool = false
    /// True when PiP was armed automatically as the app left the foreground.
    var didAutoEnterPictureInPicture: Bool = false
    /// Owns the AVKit video-call PiP controller for this view model's WKWebView
    /// (fallback transplant path). See TOSPlayerViewModel+PictureInPicture.swift.
    @ObservationIgnored var pictureInPictureController: TOSWebViewPictureInPictureController?
    /// True while WebKit's native JS Picture-in-Picture is active (enterpictureinpicture
    /// reported through the bridge). The JS PiP path is primary.
    @ObservationIgnored var isJavaScriptPictureInPictureActive: Bool = false
    /// True while a JS `requestPictureInPicture()` enter is awaiting its active event.
    @ObservationIgnored var isJavaScriptPictureInPicturePending: Bool = false
    /// Generation token so stale JS enter results/timeouts are ignored.
    @ObservationIgnored var jsPictureInPictureAttempt: Int = 0
    /// ~1.5s timer that falls back to the AVKit transplant if the JS PiP enter
    /// request fails to produce a `pipChange` enter event.
    @ObservationIgnored var jsPictureInPictureFallbackTask: Task<Void, Never>?
    #endif

    // MARK: - Now Playing (see TOSPlayerViewModel+NowPlaying.swift)

    #if os(iOS)
    @ObservationIgnored var nowPlayingInfoCache: [String: Any] = [:]
    /// `nonisolated(unsafe)` so MPMediaItemArtwork's requestHandler closure (invoked
    /// on MediaPlayer's private serial queue) can read it without a Swift 6
    /// actor-isolation assertion — mirrors PlaybackViewModel.cachedArtwork exactly.
    /// (Plain `nonisolated` is rejected for mutable stored properties; the resulting
    /// "'nonisolated(unsafe)' has no effect" warning is harmless.)
    nonisolated(unsafe) var cachedArtwork: UIImage? = nil
    @ObservationIgnored var cachedArtworkVideoID: String? = nil
    #endif

    /// `WKFrameInfo` of the cross-origin YouTube embed `<iframe>` — the ONLY frame
    /// whose document contains the `<video>` element. Captured from the first "ready"
    /// message (see `handleScriptMessage`'s "ready" case in +WebBridge.swift).
    ///
    /// WHY THIS EXISTS — root cause of `play/pause/seekTo/setPlaybackRate` being
    /// silent no-ops: `loadEmbed()` wraps the YouTube IFrame embed in a cross-origin
    /// `<iframe id="yt" src="https://www.youtube.com/embed/...">` inside a wrapper
    /// page loaded at `https://www.example.com`. `webView.evaluateJavaScript(_:)`
    /// (no frame parameter) ALWAYS targets the wrapper's MAIN frame — Apple-documented
    /// behavior — so `document.querySelector('video')` run that way always finds
    /// nothing (`{found: false, iframes: 1}`, confirmed empirically — see `eval`'s
    /// diagnostic and the device-log evidence in `pause()`'s doc comment) and the
    /// `if (v) ...` guards silently no-op every command.
    ///
    /// `stateDetectionJS` succeeds where `eval` fails because it's injected with
    /// `forMainFrameOnly: false` (runs natively inside the iframe's own document).
    /// It posts "ready" ONLY after `document.querySelector('video')` actually located
    /// a `<video>` element — so the `WKScriptMessage.frameInfo` carried by that
    /// specific message is GUARANTEED to be the iframe's frame, not the wrapper's.
    /// `ScriptMessageProxy` threads that `frameInfo` through to `handleScriptMessage`,
    /// which stores it here on first sight. From then on, `eval()` targets it directly
    /// via the frame-aware `evaluateJavaScript(_:in:in:completionHandler:)` overload
    /// (macOS 11+ / iOS 14+) — the actual fix for the cross-origin-iframe defect.
    var embedFrameInfo: WKFrameInfo?

    // MARK: - Init

    init(
        videoId: String, title: String = "", channelId: String? = nil, channelTitle: String = "",
        thumbnailURL: URL? = nil, playlistId: String? = nil, playlistIndex: Int? = nil, startTime: Double = 0,
        isIncognito: Bool = false, viewCount: Int? = nil, publishedTimeText: String? = nil,
        publishedAt: Date? = nil, videoDescription: String? = nil, api: InnerTubeAPI,
        queueStore: CurrentQueueStore = .shared, isLiveHint: Bool = false,
        notificationCenter: NotificationCenter = .default
    ) {
        self.videoId = videoId
        self.videoTitle = title
        self.channelId = channelId
        self.channelTitle = channelTitle
        self.thumbnailURL = thumbnailURL
        self.viewCount = viewCount
        self.publishedTimeText = publishedTimeText
        self.publishedAt = publishedAt
        self.videoDescription = videoDescription
        self.playlistId = playlistId
        self.playlistIndex = playlistIndex
        self.startTime = startTime
        self.isIncognito = isIncognito
        self.api = api
        self.queueStore = queueStore
        self.notificationCenter = notificationCenter
        self.isLiveHint = isLiveHint
        self.liveMediaState = isLiveHint ? LiveMediaState(isLive: true) : .unknown
        self.tracker = WatchtimeTracker(api: api)
        self.likeDislike = LikeDislikeController(
            api: api,
            logError: { msg in tosLog.error("[likeDislike] \(msg)") }
        )
        self.comments = CommentsController(
            api: api,
            logError: { msg in tosLog.error("[comments] \(msg)") }
        )

        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        #if os(iOS)
        // CRITICAL on iOS: without this, YouTube's embed hijacks the native system
        // video player when the user taps play, taking control away from the WKWebView.
        config.allowsInlineMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        // Explicit (default may vary across iOS versions) — required for the native
        // PiP button to appear in the embedded <video>'s controls. Investigated as
        // part of #283 (background play/PiP support); does not by itself enable PiP
        // or background audio — see task-283 for what was actually tried and learned.
        config.allowsPictureInPictureMediaPlayback = true
        #endif

        let contentController = WKUserContentController()
        let proxyHandler = ScriptMessageProxy()
        contentController.add(proxyHandler, contentWorld: .page, name: "ytCallback")

        // Hide window.webkit BEFORE any page script runs. YouTube's embed player
        // checks window.webkit.messageHandlers to detect a WKWebView environment and
        // fires error 153 when found. Hiding it lets the player treat this as a normal
        // browser. The native ytCallback reference is saved as window.__nativeYTCallback
        // for use by stateDetectionJS (injected later at atDocumentEnd).
        let webkitHiderScript = WKUserScript(
            source: Self.webkitHiderJS,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .page
        )
        contentController.addUserScript(webkitHiderScript)

        #if os(iOS)
        // Always-on Page Visibility masking ported from Unwatched's
        // blockVisibilityChangeScript. Injected AFTER webkitHiderJS (which captured the
        // original addEventListener as window.__tufeinNativeAddEventListener first)
        // and forMainFrameOnly: false so it reaches the cross-origin YouTube embed too.
        // Installed unconditionally like Unwatched's default-on backgroundPlayback
        // setting; if the user later disables PiP in Settings the masking simply stays
        // on, which is acceptable.
        let visibilityBlockScript = WKUserScript(
            source: Self.blockVisibilityChangeScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .page
        )
        contentController.addUserScript(visibilityBlockScript)

        contentController.addUserScript(
            WKUserScript(
                source: TOSPlayerSurfaceTapScript.source,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false,
                in: .page
            ))
        #endif

        // Inject state-detection JS into every frame at document-end.
        // The YouTube embed runs inside an <iframe> (see loadEmbed), so
        // forMainFrameOnly: false is required to reach the iframe's document.
        let detectionScript = WKUserScript(
            source: Self.stateDetectionJS,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false,
            in: .page
        )
        contentController.addUserScript(detectionScript)

        config.userContentController = contentController

        self.webView = WKWebView(frame: .zero, configuration: config)
        // Use a TV User-Agent so YouTube serves the TV player variant of the
        // embed (vs. the web variant). The TV variant runs the YouTube TV
        // API for its player-config check, which authenticates against the
        // YouTube TV session cookies (`__Secure-YT_TVFAS`, `__Secure-YT_DERP`,
        // `DEVICE_INFO`) that the TV device-code sign-in flow sets. The web
        // variant needs a YouTube WEB session (SAPISID on youtube.com),
        // which the TV flow can never produce — see `AuthService+YouTubeCookies.swift`
        // for the Multilogin 403 INVALID_TOKENS root cause.
        //
        // Same user agent as `YouTubeClientCredentials.swift` (TVHTML5 bot
        // scraping) and the yuliskov Android SmartTube app's TV WebView
        // config — confirmed to work against YouTube's TV auth path.
        self.webView.customUserAgent =
            "Mozilla/5.0 (SMART-TV; Linux; Tizen 5.0) " + "AppleWebKit/537.36 (KHTML, like Gecko) "
            + "SamsungBrowser/2.1 Chrome/56.0.2924.0 TV Safari/537.36"
        #if os(macOS)
        // NSView-level KVC — not available on iOS UIView.
        self.webView.setValue(false, forKey: "drawsBackground")
        #else
        // Opaque black background (matching the AVPlayer pipeline's container) so
        // WKWebView's default white rendering doesn't flash through before the
        // YouTube embed's content paints during the fullscreen transition.
        self.webView.isOpaque = true
        // #144 (unverified attempt): the player surface is always black, but YouTube's own
        // in-player settings sheet rendered white in system Dark Mode. Force the web
        // view's appearance dark so its prefers-color-scheme matches the black surface.
        self.webView.overrideUserInterfaceStyle = .dark
        self.webView.backgroundColor = .black
        self.webView.scrollView.backgroundColor = .black
        #endif

        super.init()

        proxyHandler.target = self

        // Separate NSObject navigation delegate avoids Swift 6 @MainActor isolation
        // interfering with Objective-C WKNavigationDelegate dispatch.
        let navDel = TOSNavigationDelegate()
        navDel.onSignInRequested = { [weak self] url in
            guard let self, self.playerError == nil else { return }
            tosLog.notice("[nav] embed requested sign-in (\(url.host ?? "?", privacy: .public)) — falling back")
            self.playerError = .signInRequired
        }
        navDel.onNavigationFailed = { [weak self] error in
            self?.noteNavigationFailed(error)
        }
        self.webView.navigationDelegate = navDel
        // #158: without a UI delegate, links the embed opens in a new window (its bot-check
        // "Sign in" button) were dropped silently.
        self.webView.uiDelegate = navDel
        self.navigationDelegate = navDel
        setupNetworkReconnectObserver()

        // loadEmbed is NOT called here — SwiftUI calls View.init() many times during
        // layout (creating and discarding State(initialValue:) values). Only the instance
        // that actually appears calls startIfNeeded() from onAppear.
    }

    /// Called from TOSPlayerView.onAppear and TOSPlayerStateStore.play().
    /// No-op — the actual load happens from YouTubeWebPlayerView's
    /// window-ready callback via startIfNeededWhenWindowReady. Kept as a
    /// public method for the existing call sites; the hasStartedLoading
    /// guard is no longer needed here because the window callback's
    /// DispatchQueue.main.asyncAfter is the single, idempotent trigger
    /// for the load.
    func startIfNeeded() {
        // Intentionally empty — see startIfNeededWhenWindowReady().
    }

    /// Called by YouTubeWebPlayerView (TOSPlayerView.swift) once the
    /// WKWebView is added to a visible (key) window. This is when
    /// the cover-present animation has completed and the IFrame can
    /// safely run its player-config check. Safe to call multiple times —
    /// loads only once.
    func startIfNeededWhenWindowReady() {
        tosLog.notice("[vm] startIfNeededWhenWindowReady called, hasStartedLoading=\(self.hasStartedLoading)")
        guard !hasStartedLoading else { return }
        hasStartedLoading = true
        // Delay before loading the IFrame. The historical reason for any delay
        // here was the SwiftUI cover-present animation (UIKit .fullScreen modal)
        // that hides the WKWebView's view during presentation — YouTube's 5s
        // player-config check would time out against a hidden page, producing
        // error 153 (and, at 0.6s on device, a wedged buffering state at t=0).
        // 1.0s keeps a safety margin over the ~0.4s cover animation while
        // still opening 0.5s faster than the old fixed 1.5s. With the
        // test-only inline presentation path (see RootView.swift
        // `--uitesting-inline-tos`), the WKWebView is visible from frame 1,
        // so we use a much smaller delay there.
        let useInlinePresentation = ProcessInfo.processInfo.arguments.contains("--uitesting-inline-tos")
        let delaySeconds: TimeInterval = useInlinePresentation ? 0.3 : 1.0
        tosLog.notice(
            "[vm] startIfNeededWhenWindowReady — useInlinePresentation=\(useInlinePresentation) delaySeconds=\(delaySeconds)"
        )
        // Using DispatchQueue.main.asyncAfter (not a Task @MainActor in)
        // because Tasks get cancelled by the SwiftUI re-render cycle before
        // the sleep completes — asyncAfter isn't subject to view-lifecycle
        // cancellation.
        DispatchQueue.main.asyncAfter(deadline: .now() + delaySeconds) { [weak self] in
            guard let self else {
                tosLog.notice("[vm] asyncAfter fired but self is nil — skipping")
                return
            }
            tosLog.notice(
                "[vm] asyncAfter fired, calling loadEmbed directly (no Task wrapper)"
            )
            Task { @MainActor in
                await self.syncYouTubeCookiesIntoWKWebView()
                tosLog.notice("[vm] cookies synced, calling loadEmbed")
                self.loadEmbed(videoId: self.videoId, startTime: self.startTime)
                tosLog.notice("[vm] loadEmbed returned")
            }
        }
    }

    // ScriptMessageProxy holds its target weakly, so the content controller
    // retaining the proxy creates no cycle to break. The reconnect
    // subscription task is cancelled here; its closure is [weak self], so
    // discarded SwiftUI-created instances (see init) die cleanly.
    deinit {
        networkReconnectObserverTask?.cancel()
    }

    // MARK: - Settings update

    /// Called from `TOSPlayerView.onAppear`. Mirrors `PlaybackViewModel.updateSettings(_:)`.
    func updateSettings(_ newSettings: AppSettings) {
        let previousEffectiveSpeed = settings.playbackSpeed
        var effective = newSettings
        effective.playbackSpeed = newSettings.playbackSpeed(forChannelId: channelId)
        settings = effective
        if abs(previousEffectiveSpeed - effective.playbackSpeed) > 0.001 {
            applyEffectivePlaybackRate()
        }
        refreshIdleTimerForPlayback()
    }

    /// Pushes the effective playback speed into the embed even while paused/
    /// ready — not only during active playback — so a resume keeps the chosen
    /// rate instead of falling back to 1×. Skips ended videos (next play/ready
    /// reapplies the saved preference).
    private func applyEffectivePlaybackRate() {
        guard playerState != .ended else { return }
        setPlaybackRate(settings.playbackSpeed)
    }

    /// Stores the cache-backed DeArrow branding for this video. `displayTitle`
    /// and `displayThumbnailURL` honor the live `deArrowEnabled` setting.
    func applyDeArrowBranding(_ branding: DeArrowService.BrandingInfo?) {
        guard let branding else { return }
        deArrowBranding = branding
    }

    /// Keeps the screen awake while playing when "Keep Screen On While Playing" is
    /// enabled (settings.keepScreenOnEnabled). No-op on platforms without UIKit.
    func refreshIdleTimerForPlayback() {
        #if os(iOS)
        let shouldKeepOn =
            settings.keepScreenOnEnabled && (playerState == .playing || playerState == .buffering)
        if UIApplication.shared.isIdleTimerDisabled != shouldKeepOn {
            UIApplication.shared.isIdleTimerDisabled = shouldKeepOn
        }
        // Central hook for keeping PiP auto-start eligibility in sync with playback
        // state and settings (called on stateChange, updateSettings, and ready).
        syncAutoStart()
        #endif
    }

    // MARK: - Lifecycle

    /// Cancels the in-flight sponsor-segments and related-videos fetch Tasks.
    /// Called from `TOSPlayerView.onDisappear` on full dismiss (not mini-player minimize)
    /// to prevent late `@Observable` property mutations after the view's environment chain
    /// is torn down — which would trigger a SwiftUI body re-evaluation crash (a013be1c).
    func cancel() {
        // Teardown ends any reconnect session: a retry scheduled before
        // stop()/session-replacement must never reload this (possibly
        // already-replaced) VM's embed or resurrect audio after dismiss.
        resetNetworkReconnectSession()
        sponsorTask?.cancel()
        navigationTask?.cancel()
        rydTask?.cancel()
        playlistTask?.cancel()
        endCardsTask?.cancel()
        #if os(iOS)
        // Never leave the idle timer disabled after the player is torn down.
        UIApplication.shared.isIdleTimerDisabled = false
        // Stop any active Picture-in-Picture window before this view model is released.
        exitPictureInPictureIfActive()
        #endif
    }

    // MARK: - Network reconnect recovery (PL-01)
    //
    // When connectivity returns while this session sits in a recoverable
    // error state (`webViewLoadFailed` / IFrame 153 — see
    // `TOSPlayerError.reconnectFailureKind`), spend one bounded
    // `PlaybackReconnectPolicy` attempt reloading the embed through the
    // existing load path. Permanent fatals never reach the reload: they
    // keep their banner/fallback routing. Success ("ready"/playing in
    // TOSPlayerViewModel+WebBridge) resets the budget; `cancel()` ends
    // the session outright. (PL-11 ad measurement protocol:
    // docs/how-to/tos-ad-measurement.md — its log markers include the
    // `[reconnect]` lines emitted below.)

    /// Subscribes to `.networkDidBecomeAvailable` for this VM's lifetime.
    func setupNetworkReconnectObserver() {
        let center = notificationCenter
        networkReconnectObserverTask = Task { @MainActor [weak self] in
            for await _ in center.notifications(named: .networkDidBecomeAvailable) {
                guard let self else { return }
                self.handleNetworkDidBecomeAvailable()
            }
        }
    }

    /// Ends the reconnect session: invalidates any scheduled retry
    /// (epoch bump + cancel) and restores the attempt budget.
    func resetNetworkReconnectSession() {
        networkReconnectEpoch &+= 1
        networkReconnectTask?.cancel()
        networkReconnectTask = nil
        networkReconnectTracker.reset()
    }

    /// Success variant used by the bridge's ready/playing hooks: only
    /// actually resets when a previous reconnect attempt was spent (or
    /// is scheduled), so per-tick playing reports don't churn the epoch.
    func resetNetworkReconnectSessionAfterSuccess() {
        guard networkReconnectTracker.attemptCount > 0 || networkReconnectTask != nil else { return }
        resetNetworkReconnectSession()
    }

    /// Records a WKWebView navigation failure as `webViewLoadFailed`
    /// when — and only when — it is a transient network error and no
    /// embed has reported ready yet. This is what gives the reconnect
    /// handler a recoverable state to act on after a true offline page
    /// load; post-ready subresource failures must not kill a playing
    /// session, and an already-set error (e.g. sign-in) always wins.
    func noteNavigationFailed(_ error: Error) {
        guard playerError == nil, !isReady else { return }
        guard PlaybackReconnectFailureKind.classify(error) == .transientNetwork else { return }
        tosLog.notice(
            "[nav] provisional load failed with transient network error — setting webViewLoadFailed for reconnect recovery"
        )
        playerError = .webViewLoadFailed
    }

    /// True while any PiP surface owns the video (iOS only): reloading
    /// the embed underneath the PiP window would tear down the very
    /// stream the user is watching, so reconnect preserves PiP instead.
    private var isPictureInPictureOwningVideo: Bool {
        #if os(iOS)
        return isPictureInPictureActive || isJavaScriptPictureInPictureActive
            || isJavaScriptPictureInPicturePending
            || (pictureInPictureController?.isActiveOrStarting ?? false)
        #else
        return false
        #endif
    }

    /// True when the app is backgrounded without PiP (iOS only): a
    /// background embed reload autoplays inside the iframe, which must
    /// not start audio the user isn't looking at. Foregrounding later
    /// leaves the error banner for a manual retry instead.
    private var isBackgroundedWithoutPictureInPicture: Bool {
        #if os(iOS)
        return UIApplication.shared.applicationState != .active && !isPictureInPictureOwningVideo
        #else
        return false
        #endif
    }

    /// Handles one connectivity-return notification. `now` is injectable
    /// so tests drive the policy with a fake monotonic clock.
    func handleNetworkDidBecomeAvailable(now: MonotonicInstant = MonotonicClock.system.now()) {
        guard let error = playerError else { return }
        let kind = error.reconnectFailureKind
        guard kind.isRecoverable else {
            tosLog.notice(
                "[reconnect] network returned but error \(String(describing: error)) is not recoverable — no reload")
            return
        }
        guard !isPictureInPictureOwningVideo, !isBackgroundedWithoutPictureInPicture else {
            tosLog.notice(
                "[reconnect] network returned but PiP/background owns playback — preserving it, no reload")
            return
        }
        guard networkReconnectTask == nil else {
            tosLog.notice("[reconnect] reload already scheduled for this flap — ignoring duplicate notification")
            return
        }
        claimAndScheduleNetworkReconnectReload(kind: kind, now: now)
    }

    private func claimAndScheduleNetworkReconnectReload(
        kind: PlaybackReconnectFailureKind,
        now: MonotonicInstant
    ) {
        let epoch = networkReconnectEpoch
        switch networkReconnectTracker.claim(failure: kind, now: now) {
        case .noRetry(let reason):
            tosLog.notice(
                "[reconnect] policy refused reload (\(reason)) — attempts=\(self.networkReconnectTracker.attemptCount) video=\(self.videoId, privacy: .public)"
            )
        case .retry(let attempt, let retryAfter):
            let delay = retryAfter.seconds
            tosLog.notice(
                "[reconnect] attempt \(attempt)/\(self.networkReconnectTracker.policy.maxAttempts) — delay=\(delay)s video=\(self.videoId, privacy: .public)"
            )
            if delay <= 0 {
                performNetworkReconnectReload(epoch: epoch)
            } else {
                networkReconnectTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(delay))
                    guard let self, !Task.isCancelled, self.networkReconnectEpoch == epoch else { return }
                    self.networkReconnectTask = nil
                    self.performNetworkReconnectReload(epoch: epoch)
                }
            }
        }
    }

    private func performNetworkReconnectReload(epoch: Int) {
        guard networkReconnectEpoch == epoch,
            let error = playerError,
            error.reconnectFailureKind.isRecoverable
        else {
            tosLog.notice("[reconnect] stale reload dropped — epoch=\(epoch) video=\(self.videoId, privacy: .public)")
            return
        }
        guard !isPictureInPictureOwningVideo, !isBackgroundedWithoutPictureInPicture else {
            tosLog.notice("[reconnect] PiP/background claimed the player — preserving it, reload dropped")
            return
        }
        // Clear the previous document's state so the reload starts clean:
        // the stale frame reference would target the old iframe document,
        // and isReady must not claim the new document is ready. Live/DVR
        // metadata (`isLiveHint`/`isLive`) is deliberately untouched.
        playerError = nil
        isReady = false
        embedFrameInfo = nil
        networkReconnectRetryCount += 1
        tosLog.notice(
            "[reconnect] reloading embed — attempt=\(self.networkReconnectTracker.attemptCount) video=\(self.videoId, privacy: .public)"
        )
        if let action = networkReconnectReloadAction {
            action()
        } else {
            reloadEmbedAfterReconnect(epoch: epoch)
        }
    }

    /// Reloads the embed for reconnect recovery, reusing the existing
    /// ordering: pause the old document's media first (mirrors
    /// `TOSPlayerStateStore`'s pause-before-replace in `play()`/`stop()`,
    /// so no duplicate audio/session can start), then re-sync cookies
    /// and `loadEmbed` at the last known position. Deliberately does NOT
    /// call `cancel()` — that tears down a dead VM's tasks/PiP; this VM
    /// is alive and reloading. `hasStartedLoading` stays true: the
    /// window-ready gate already fired for this session, and `loadEmbed`
    /// is invoked directly, once, under the epoch guard.
    private func reloadEmbedAfterReconnect(epoch: Int) {
        pause()
        let resumeTime = currentTime > 0.1 ? currentTime : startTime
        Task { @MainActor [weak self] in
            await self?.syncYouTubeCookiesIntoWKWebView()
            guard let self, self.networkReconnectEpoch == epoch else { return }
            self.loadEmbed(videoId: self.videoId, startTime: resumeTime)
        }
    }

    /// Called when the app returns to the foreground (TOSPlayerView's scenePhase observer).
    /// Lifts the OS-level media suspension so audio comes back without the user having
    /// to toggle mute. The stateDetectionJS `visibilitychange` + `_bgRemutePollRetries`
    /// loop handles the DOM-level `video.muted` reset from inside the iframe.
    /// Also resumes playback (play()) after unsuspending when the player is in a
    /// playing/buffering state — the resume intent never fights a user pause, since
    /// paused states are left alone.
    #if os(iOS)
    func handleForeground() {
        sleepTimer.refresh()
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.webView.setAllMediaPlaybackSuspended(false)
            guard self.playerState == .playing || self.playerState == .buffering else { return }
            self.play()
        }
    }
    #endif

    // MARK: - Background pause recovery (Unwatched BackgroundMonitor equivalent)

    /// Called from the bridge "stateChange" handler when YouTube reports paused.
    /// If the app is not active, PiP/background play is enabled, and the latest
    /// intent was play, re-issue play() once for this pause episode. The epoch
    /// guard prevents re-forcing on repeated paused events and never fights a user
    /// pause (pause() clears lastPlaybackIntentWasPlay).
    func forcePlayIfPausedInBackground() {
        #if os(iOS)
        guard UIApplication.shared.applicationState != .active else { return }
        guard settings.pipEnabled else { return }
        guard lastPlaybackIntentWasPlay else { return }
        let epochBefore = playPauseEpoch
        guard backgroundForcePlayEpoch != epochBefore else { return }
        tosLog.notice(
            "[pip] background paused — force play() (epoch=\(epochBefore, privacy: .public))"
        )
        play()
        backgroundForcePlayEpoch = playPauseEpoch
        #endif
    }

    /// Clears the background force-play guard once playback reports playing again,
    /// so a later pause episode can be forced once more.
    func notePlaybackPlayingForBackgroundForcePlay() {
        backgroundForcePlayEpoch = nil
    }

    // MARK: - JS Commands (operating on YouTube embed page's <video> element)

    func play() {
        playPauseEpoch &+= 1
        lastPlaybackIntentWasPlay = true
        let myEpoch = playPauseEpoch
        // Wait for any in-flight pauseAllMediaPlayback() from a just-prior pause()
        // to land before issuing play — otherwise it resolves after this eval and
        // re-pauses the video out from under it. Call sites stay synchronous-looking;
        // the awaited sequence runs inside this Task.
        let priorPause = pauseAllMediaTask
        Task { @MainActor [weak self] in
            await priorPause?.value
            guard let self, self.playPauseEpoch == myEpoch else { return }
            self.eval(
                "play",
                "(function(){var v=document.querySelector('video');var ifr=document.querySelectorAll('iframe').length;if(v){v.play();}return {found: !!v, iframes: ifr, paused: v ? v.paused : null};})();"
            )
            // Re-assert the user's effective speed on every resume, not just at
            // the initial "ready" event (the embed can reset/vary playbackRate).
            self.setPlaybackRate(self.settings.playbackSpeed)
            // Defense-in-depth: a late-landing pause (e.g. WebKit stall handling or a
            // delayed pauseAllMediaPlayback) can still clobber the resume a few
            // hundred ms later. Verify playback stuck and re-assert play only if this
            // play is still the latest intent (epoch unchanged), playback has not
            // ended, and the player should be playing.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, self.playPauseEpoch == myEpoch,
                self.playerState != .ended,
                self.shouldBePlaying
            else { return }
            self.eval(
                "verifyPlay",
                "(function(){var v=document.querySelector('video');if(v&&v.paused){v.play();}return {paused: v?v.paused:null};})();"
            )
        }
    }

    /// Latest playback intent: true after `play()`, false after `pause()`. Used by
    /// `play()`'s verifyPlay guard so a delayed re-assert never fights a pause.
    private var shouldBePlaying: Bool {
        playPauseEpoch != 0 && lastPlaybackIntentWasPlay
    }
    private var lastPlaybackIntentWasPlay = false

    /// Stops playback — including audio — regardless of which frame the `<video>`
    /// element actually lives in.
    ///
    /// ROOT CAUSE of "video can still be heard after pressing back" (the same defect
    /// that made `play/seekTo/setPlaybackRate` silent no-ops — see `embedFrameInfo`'s
    /// doc comment for the full story): `loadEmbed()` wraps the YouTube IFrame embed
    /// in a cross-origin `<iframe id="yt" src="https://www.youtube.com/embed/...">`
    /// inside a wrapper page loaded at `https://www.example.com`. `webView
    /// .evaluateJavaScript(_:)` with no frame parameter ALWAYS targets the wrapper's
    /// MAIN frame (Apple-documented behavior) — but the `<video>` element lives
    /// inside the iframe's own (different-origin) document, which the main frame's
    /// `document.querySelector` cannot see. Before `embedFrameInfo` was wired up, the
    /// eval-based "pause" below silently found nothing (`{found: false, iframes: 1}`
    /// — empirically confirmed via device log) and the JS `if (v) v.pause()` guard
    /// made it a no-op that "succeeded" with no error. `TOSPlayerView.onDisappear`'s
    /// `vm.pause()` therefore never actually paused anything, and the embed kept
    /// playing — and being heard — after the player UI was dismissed.
    ///
    /// Fix: `WKWebView.pauseAllMediaPlayback` is the OS-level API purpose-built for
    /// exactly this — it suspends media playback in EVERY frame of the web view,
    /// including cross-origin iframes, sidestepping the frame-targeting problem
    /// entirely (no `document.querySelector` / `WKFrameInfo` needed). This is what
    /// actually silences the audio on dismissal — kept even after `eval()` became
    /// frame-aware, because it's strictly stronger (works even before "ready" fires
    /// and `embedFrameInfo` is captured) and is the dedicated OS primitive for
    /// "stop everything" scenarios like onDisappear. The `eval("pause", …)` call
    /// below is now retained purely as ongoing diagnostic instrumentation — it will
    /// also report `found: true` once `embedFrameInfo` is captured (frame-targeted
    /// like every other command), confirming the fix from a second angle.
    func pause() {
        playPauseEpoch &+= 1
        lastPlaybackIntentWasPlay = false
        let stateBefore = playerState
        let timeBefore = currentTime
        let durationBefore = duration
        Task {
            guard !isIncognito, settings.historyState == .enabled, durationBefore > 0 else { return }
            await self.ensureTrackingSession()
            await self.tracker.checkpoint(position: timeBefore, duration: durationBefore)
        }
        tosLog.notice(
            "[pause] requested — playerState=\(String(describing: stateBefore), privacy: .public) currentTime=\(timeBefore, format: .fixed(precision: 1))s"
        )
        // Strong capture deliberate (mirrors saveProgress()/beginWatchtimeTracking()):
        // this fires from onDisappear, where SwiftUI may release `self` (and thus
        // `webView`) at any moment — [weak self] would race losing the webView
        // reference before pauseAllMediaPlayback() is even called, silently
        // reintroducing the exact bug this method exists to fix. Capture the webView
        // itself (not self) so storing the Task on self cannot retain-cycle self.
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = false
        // Disarm automatic PiP immediately: playerState is still .playing here
        // (it updates on the next tick), so syncAutoStart() would keep auto-start
        // armed. It re-arms on the next playing state change. Clear the early
        // page-visibility hold flag only when PiP is not active/starting.
        pictureInPictureController?.setAutoStart(false)
        let isPiPActiveOrStarting =
            isPictureInPictureActive || (pictureInPictureController?.isActiveOrStarting ?? false)
        if !isPiPActiveOrStarting {
            pictureInPictureController?.setVisibilityHold(false)
        }
        #endif
        let webView = self.webView
        pauseAllMediaTask = Task { @MainActor in
            await webView.pauseAllMediaPlayback()
            tosLog.notice(
                "[pause] pauseAllMediaPlayback completed (was playerState=\(String(describing: stateBefore), privacy: .public) currentTime=\(timeBefore, format: .fixed(precision: 1))s)"
            )
            // Cross-process signal for XCTest — lets a UI test `wait(for:)` confirmation
            // that the OS-level "stop everything" pause actually completed when the
            // player is dismissed, instead of guessing a sleep duration. Mirrors the
            // .loadstarted/.navfinished/.ready/.sponsorskip notifications above.
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName("com.void.smarttube.tosplayer.pausedAllMedia" as CFString),
                nil, nil, true
            )
        }
        // Diagnostic-only (kept for ongoing monitoring — see eval()'s comment): proves
        // empirically, on every pause() call, that the main-frame query keeps finding
        // nothing. Harmless no-op against the wrapper page's empty `document.querySelector`.
        eval(
            "pause",
            "(function(){var v=document.querySelector('video');var ifr=document.querySelectorAll('iframe').length;if(v){v.pause();}return {found: !!v, iframes: ifr, paused: v ? v.paused : null};})();"
        )
    }

    func seekTo(_ seconds: Double) {
        guard
            let target = LiveSeekPolicy.resolvedAbsoluteSeek(
                requested: seconds,
                currentTime: currentTime,
                duration: duration,
                liveState: liveMediaState)
        else {
            tosLog.notice(
                "[live] seekTo(\(seconds, format: .fixed(precision: 1))s) skipped — no finite DVR seekable window")
            return
        }
        recordSeek(to: target, from: currentTime)
        eval(
            "seekTo(\(target))",
            "(function(){var v=document.querySelector('video');var ifr=document.querySelectorAll('iframe').length;if(v){v.currentTime=\(target);}return {found: !!v, iframes: ifr, currentTime: v ? v.currentTime : null};})();"
        )
    }

    /// Seeks by `delta` seconds relative to `currentTime`, clamped to `[0, duration]`
    /// for VOD or into the finite DVR window for live streams. `delta` is negative
    /// for skip-back, positive for skip-forward (#140).
    func seekRelative(_ delta: Double) {
        guard
            let target = LiveSeekPolicy.resolvedRelativeSeek(
                currentTime: currentTime,
                delta: delta,
                duration: duration,
                liveState: liveMediaState)
        else {
            tosLog.notice(
                "[live] seekRelative(\(delta, format: .fixed(precision: 1))s) skipped — no finite DVR seekable window")
            return
        }
        seekTo(target)
    }

    /// Pure clamping logic behind `seekRelative`, pulled out so it's testable without a
    /// real WKWebView (`seekTo`'s `eval()` call needs one; this doesn't).
    nonisolated static func clampedSeekTarget(currentTime: Double, delta: Double, duration: Double) -> Double {
        let target = currentTime + delta
        return duration > 0 ? max(0, min(duration, target)) : max(0, target)
    }

    func setPlaybackRate(_ rate: Double) {
        lastRequestedPlaybackRate = rate
        eval(
            "setPlaybackRate(\(rate))",
            "(function(){var v=document.querySelector('video');var ifr=document.querySelectorAll('iframe').length;if(v){v.playbackRate=\(rate);}return {found: !!v, iframes: ifr, playbackRate: v ? v.playbackRate : null};})();"
        )
    }

    /// Applies a user-picked speed: updates the effective setting and the player rate.
    /// (Persisting the global + per-channel choice is the caller's SettingsStore write.)
    func applyPlaybackSpeed(_ speed: Double) {
        settings.playbackSpeed = speed
        setPlaybackRate(speed)
    }

    // MARK: - Private helpers

    // FRAME-TARGETED EVAL (the fix for the cross-origin-iframe defect described on
    // `embedFrameInfo`): `evaluateJavaScript(_:in:in:completionHandler:)` is the
    // frame-aware overload (macOS 11+ / iOS 14+) — passing `embedFrameInfo` runs
    // `js` inside the YouTube embed iframe's own document, where `document
    // .querySelector('video')` actually finds the `<video>` element, instead of the
    // wrapper page's empty main frame. Until the first "ready" message arrives,
    // `embedFrameInfo` is nil — `evaluateJavaScript(_:in: nil, ...)` then falls back
    // to the main frame (the historical, safely-no-op behavior), so commands issued
    // in the brief pre-ready window degrade gracefully instead of crashing.
    //
    // The {found, iframes, ...} diagnostic payload is kept (systematic-debugging
    // Phase 1 evidence gathering): it now flips to `found: true` once the frame
    // targeting is correct, which is the empirical proof the fix actually works —
    // see the device-log comparison in the "before"/"after" sections of this
    // session's investigation. Logged at .notice (not .debug) so it survives
    // xcresulttool diagnostic export.
    func eval(_ label: String, _ js: String) {
        webView.evaluateJavaScript(js, in: embedFrameInfo, in: .page) { result in
            switch result {
            case .success(let value):
                tosLog.notice(
                    "[eval] \(label, privacy: .public) result: \(String(describing: value), privacy: .public)")
            case .failure(let error):
                tosLog.notice("[eval] \(label, privacy: .public) ERROR: \(String(describing: error), privacy: .public)")
            }
        }
    }

    // MARK: - Embed URL loader

    /// Sync YouTube session cookies from `HTTPCookieStorage.shared` (where the
    /// YouTube TV device-code sign-in flow + `AuthService.fetchYouTubeWebCookies`
    /// land them) into `WKWebsiteDataStore.default()` (where the IFrame reads
    /// from). The two stores are SEPARATE in iOS — `URLSession` writes to
    /// `HTTPCookieStorage`, `WKWebView` reads from `WKWebsiteDataStore`, and
    /// `HTTPCookieStorage.setCookie(_:)` does NOT auto-propagate to the WebKit
    /// store. Without this sync, the IFrame sees an empty `youtube.com` cookie
    /// jar → YouTube's player-config check has no auth → error 153 within ~5s.
    ///
    /// ROOT CAUSE (2026-07-14, finally): the app's CookiePersistence policy for
    /// the YouTube TV device-code OAuth callback is `.allowed` (set by
    /// `ASWebAuthenticationSession`), which writes to the app's
    /// `binarycookies` (the on-disk form of `HTTPCookieStorage.shared`). The
    /// existing codebase syncs WKWebsiteDataStore → HTTPCookieStorage in
    /// `YouTubeWebViewHLSExtractor.swift:800` and `BotGuardWebViewRunner.swift:495`
    /// (for the reverse direction: capturing page-load cookies for the AVPlayer
    /// HLS proxy). Nobody syncs the other way, so the TOS IFrame — which uses
    /// `WKWebsiteDataStore.default()` — has been silently running without cookies
    /// since the TOS port landed (e4e7086). Confirmed on the test simulator:
    /// `Library/Cookies/com.void.smarttube.app.binarycookies` has 9 youtube.com
    /// cookies including `__Secure-YT_TVFAS` (12 chars) and `__Secure-YT_DERP`
    /// (16 chars), but `Library/WebKit/com.void.smarttube.app/WebsiteData/`
    /// has only the `origin` index files, zero cookie files.
    ///
    /// Implementation notes:
    /// - Only copies `*.youtube.com` and `*.google.com` cookies (the union of
    ///   domains the YouTube IFrame / BotGuard PoToken / player-config endpoints
    ///   actually request). Skips 3rd-party trackers, doubleclick, etc.
    /// - Sets cookies via `httpCookieStore.setCookie(_:completionHandler:)` per
    ///   Apple recommendation; awaited serially in the same continuation so
    ///   they all land before the IFrame is loaded (a single `TaskGroup` would
    ///   race the IFrame load).
    /// - Idempotent: safe to call on every `loadEmbed` (the set is overwrite-
    ///   semantics for the same name+domain+path).
    private func syncYouTubeCookiesIntoWKWebView() async {
        let yt = URL(string: "https://www.youtube.com")!
        let google = URL(string: "https://www.google.com")!
        let cookies =
            (HTTPCookieStorage.shared.cookies(for: yt) ?? []) + (HTTPCookieStorage.shared.cookies(for: google) ?? [])
        guard !cookies.isEmpty else {
            tosLog.notice(
                "[loadEmbed] syncYouTubeCookiesIntoWKWebView: no youtube/google cookies in HTTPCookieStorage — IFrame will run unauthenticated"
            )
            return
        }
        let names = cookies.map { "\($0.name)@\($0.domain)" }.joined(separator: " ")
        tosLog.notice(
            "[loadEmbed] syncYouTubeCookiesIntoWKWebView: copying \(cookies.count) cookies → WKWebsiteDataStore: \(names as NSString)"
        )
        let store = WKWebsiteDataStore.default().httpCookieStore
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let group = DispatchGroup()
            for cookie in cookies {
                group.enter()
                store.setCookie(cookie) { group.leave() }
            }
            group.notify(queue: .main) { cont.resume() }
        }
        tosLog.notice("[loadEmbed] syncYouTubeCookiesIntoWKWebView: done")
    }

    private func loadEmbed(videoId: String, startTime: Double) {
        // TOSPlayerViewModel never instantiates PlaybackViewModel (PlayerRouter
        // routes TOS and AVPlayer pipelines exclusively), so nothing else in the TOS
        // pipeline activates the audio session. Without this, WKWebView's media
        // engine can grab a brief moment of audio during init and then lose the
        // route — mirrors PlaybackViewModel+Loading's setActive(true) call.
        #if os(iOS)
        // Same .playback/.moviePlayback category PlaybackViewModel uses — more
        // correct than leaving the category unset, though confirmed (#283) this
        // alone does not make TOS audio survive backgrounding; see task-283.
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            tosLog.error("[audioSession] setCategory/setActive failed: \(error.localizedDescription, privacy: .public)")
        }
        #endif
        // Cookie sync happens in startIfNeeded() (the await syncYouTubeCookies
        // runs BEFORE this method is called). We cannot redo it here without
        // a second loadEmbed awaiting on something already awaited upstream —
        // and the WKWebsiteDataStore cookie set is overwrite-by-name+domain+path,
        // so redoing it is a harmless no-op, but it's a wasted ~10-20ms of
        // dispatch-group round-tripping for the IFrame.
        var comps = URLComponents(string: "https://www.youtube.com/embed/\(videoId)")!
        comps.queryItems = [
            URLQueryItem(name: "autoplay", value: "1"),
            URLQueryItem(name: "mute", value: "1"),
            URLQueryItem(name: "controls", value: "1"),
            URLQueryItem(name: "playsinline", value: "1"),
            URLQueryItem(name: "rel", value: "0"),
            URLQueryItem(name: "iv_load_policy", value: "3"),
            URLQueryItem(name: "start", value: "\(Int(startTime))"),
            URLQueryItem(name: "origin", value: "https://www.example.com"),
        ]
        let embedURL = comps.url!
        tosLog.notice("[loadEmbed] loading \(embedURL)")
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName("com.void.smarttube.tosplayer.loadstarted" as CFString),
            nil, nil, true
        )
        // Wrap the embed URL in a minimal HTML page so YouTube's JS sees
        // window.parent !== window (iframe context). Loading the embed URL
        // directly as the top-level document makes window.parent === window,
        // which causes YouTube to fire error 153 for all videos.
        let html = """
            <!DOCTYPE html>
            <html>
            <head>
                <meta name="viewport" content="width=device-width,initial-scale=1">
                <style>
                    html,body,iframe{margin:0;padding:0;border:0;width:100%;height:100%;background:#000}
                    iframe{position:absolute;top:0;left:0}
                </style>
            </head>
            <body>
                <iframe id="yt"
                    src="\(embedURL.absoluteString)"
                    frameborder="0"
                    allow="autoplay; encrypted-media; fullscreen; picture-in-picture"
                    allowfullscreen>
                </iframe>
            </body>
            </html>
            """
        // Use a real baseURL so the parent page has a non-null cross-origin origin.
        // This gives iframe HTTP requests a proper Referer and Sec-Fetch-Site: cross-site
        // header (matching a legitimate third-party embed). nil/about:blank produces
        // Sec-Fetch-Site: none which some YouTube CDN nodes reject.
        // Must not be youtube.com — that would trigger YouTube's self-embed detection.
        webView.loadHTMLString(html, baseURL: URL(string: "https://www.example.com")!)
    }

    // MARK: - WKUserScripts

    /// Injected at atDocumentStart into every frame BEFORE blockVisibilityChangeScript.
    /// Hides window.webkit before any page script runs so YouTube's player can't detect
    /// the WKWebView environment. Stores the native ytCallback reference as
    /// window.__nativeYTCallback for stateDetectionJS.
    ///
    /// Also captures the native `addEventListener` as
    /// `window.__tufeinNativeAddEventListener` BEFORE blockVisibilityChangeScript
    /// overrides `EventTarget.prototype.addEventListener`: stateDetectionJS's own
    /// visibilitychange handler (pageVisible recovery + _wasHidden bg-remute) must
    /// still register and fire even while page scripts are blocked from those events.
    private static let webkitHiderJS: String = """
        (function() {
            try {
                var nativeAdd = null;
                try {
                    if (typeof EventTarget !== 'undefined' && EventTarget
                        && EventTarget.prototype
                        && typeof EventTarget.prototype.addEventListener === 'function') {
                        nativeAdd = EventTarget.prototype.addEventListener;
                    }
                } catch (e0) {}
                if (!nativeAdd && typeof document !== 'undefined' && document
                    && typeof document.addEventListener === 'function') {
                    nativeAdd = document.addEventListener;
                }
                if (nativeAdd) {
                    window.__tufeinNativeAddEventListener = nativeAdd;
                }
            } catch(e) {}
            try {
                var wk = window.webkit;
                if (!wk) return;
                var mh = wk.messageHandlers;
                window.__nativeYTCallback = (mh && mh.ytCallback) ? mh.ytCallback : null;
                Object.defineProperty(window, 'webkit', {
                    get: function() { return undefined; },
                    set: function() {},
                    configurable: true,
                    enumerable: false
                });
            } catch(e) {}
        })();
        """

    /// Always-on Page Visibility masking adapted from Unwatched (github.com/fer0n/Unwatched,
    /// GPL-3.0) — `Unwatched/Unwatched/View/Player/PlayerWebView/PlayerWebView+Scripts.swift`
    /// (`blockVisibilityChangeScript`). Injected at atDocumentStart AFTER webkitHiderJS
    /// and forMainFrameOnly: false (the video lives in the cross-origin YouTube iframe).
    /// Replaces the old conditional getter patch: document.hidden/visibilityState are
    /// masked unconditionally, page addEventListener registrations for visibility/lifecycle
    /// events are dropped, and the inline handlers are neutralized. stateDetectionJS keeps
    /// its own visibilitychange handler via the saved native addEventListener.
    private static let blockVisibilityChangeScript: String = """
        (function() {
            try {
                Object.defineProperty(document, 'hidden', {
                    get: function() { return false; },
                    configurable: true
                });
                Object.defineProperty(document, 'visibilityState', {
                    get: function() { return 'visible'; },
                    configurable: true
                });
                try {
                    Object.defineProperty(document, 'webkitHidden', {
                        get: function() { return false; },
                        configurable: true
                    });
                    Object.defineProperty(document, 'webkitVisibilityState', {
                        get: function() { return 'visible'; },
                        configurable: true
                    });
                } catch (e) {}
                document.hasFocus = function() { return true; };

                var blockedTypes = ['visibilitychange', 'webkitvisibilitychange', 'pagehide', 'freeze'];
                if (typeof EventTarget !== 'undefined' && EventTarget && EventTarget.prototype
                    && typeof EventTarget.prototype.addEventListener === 'function') {
                    var originalAddEventListener = EventTarget.prototype.addEventListener;
                    EventTarget.prototype.addEventListener = function(type, listener, options) {
                        if (blockedTypes.indexOf(type) !== -1) {
                            return;
                        }
                        return originalAddEventListener.call(this, type, listener, options);
                    };
                }

                Object.defineProperty(document, 'onvisibilitychange', {
                    get: function() { return null; },
                    set: function() {},
                    configurable: true
                });
                Object.defineProperty(document, 'onwebkitvisibilitychange', {
                    get: function() { return null; },
                    set: function() {},
                    configurable: true
                });
            } catch (error) {
                // best-effort: leave visibility reporting untouched if anything throws
            }
        })();
        """

    /// JavaScript injected at document-end into the YouTube embed page.
    /// Polls the `<video>` element and relays state via window.__nativeYTCallback
    /// (saved by webkitHiderJS before window.webkit was hidden).
    static let stateDetectionJS: String = """
        (function() {
            try {
                var _cb = window.__nativeYTCallback;
                if (_cb) _cb.postMessage('{"type":"ping"}');
            } catch(e) {}

            var _prevState = -2;
            var _playAttempts = 0;
            var _autoUnmuted = false;
            var _pausedCandidate = false;
            var _prevMuted = null;
            // Set to true by visibilitychange when the page hides (app backgrounds).
            // Cleared when we detect a mute→true transition caused by the hide, so the
            // subsequent false→true mute is attributed to iOS, not to the user.
            var _wasHidden = false;
            // When > 0, pollVideo re-applies unmute each tick and decrements.
            // Started when we detect iOS re-muted the video after a background event.
            // Cap of 12 polls ≈ 3 seconds — enough for YouTube's player to finish
            // re-initialising after setAllMediaPlaybackSuspended(false), but short enough
            // that we don't fight a user-intentional mute forever.
            var _bgRemutePollRetries = 0;
            // Stuck-buffering recovery: if the reported state stays buffering (3)
            // while currentTime does not advance for ~6s (≈24 polls), the embed
            // has wedged (hidden-page config check, stalled MSE append, suspended
            // media). pollVideo then jogs the playhead and re-plays muted; if it
            // is STILL stuck after a second window, a single location.reload()
            // restarts the embed. Both steps are once-per-stall and re-armed by
            // any forward progress.
            var _stuckPolls = 0;
            var _stuckJogged = false;
            var _stuckReloaded = false;
            var _lastAdvanceT = 0;

            function postMsg(obj) {
                try {
                    var cb = window.__nativeYTCallback;
                    if (cb) cb.postMessage(JSON.stringify(obj));
                } catch(e) {}
            }

            // Live/DVR + finite-duration probe (PL-09). JSON.stringify turns
            // Infinity/NaN into null, so sanitise the media duration and report the
            // finite seekable range separately; Swift applies LiveSeekPolicy to
            // live seeks while VOD keeps its existing finite-duration seeking.
            function mediaState(video) {
                var rawDuration = video.duration;
                var hasFiniteDuration =
                    typeof rawDuration === 'number' && isFinite(rawDuration) && rawDuration > 0;
                var isInfiniteDuration =
                    typeof rawDuration === 'number' && rawDuration === Infinity;
                var seekableStart = 0;
                var seekableEnd = 0;
                try {
                    var seekable = video.seekable;
                    if (seekable && seekable.length > 0) {
                        var s0 = seekable.start(0);
                        var s1 = seekable.end(seekable.length - 1);
                        if (typeof s0 === 'number' && isFinite(s0) && s0 >= 0) seekableStart = s0;
                        if (typeof s1 === 'number' && isFinite(s1) && s1 >= seekableStart) seekableEnd = s1;
                    }
                } catch (e) {}
                return {
                    duration: hasFiniteDuration ? rawDuration : 0,
                    live: isInfiniteDuration,
                    seekableStart: seekableStart,
                    seekableEnd: seekableEnd
                };
            }

            // Uses the original addEventListener saved by webkitHiderJS before
            // blockVisibilityChangeScript replaced EventTarget.prototype.addEventListener,
            // so this internal handler still receives real visibilitychange events while
            // page listeners remain blocked.
            function addNativeEventListener(target, type, fn, options) {
                try {
                    var nativeAdd = window.__tufeinNativeAddEventListener;
                    if (typeof nativeAdd === 'function') {
                        nativeAdd.call(target, type, fn, options);
                        return;
                    }
                } catch (e) {}
                try { target.addEventListener(type, fn, options); } catch (e) {}
            }

            // Picture in Picture active-state reporting (JS PiP primary path).
            // enterpictureinpicture / leavepictureinpicture are the standard API events;
            // webkitpresentationmodechanged covers legacy webkitSetPresentationMode.
            // Adapted from Unwatched PlayerWebView+Initscript.swift (pip listeners).
            function reportPiPChange(mode) {
                postMsg({type: 'pipChange', mode: mode});
            }
            document.addEventListener('enterpictureinpicture', function(e) {
                if (e && e.target && e.target.tagName === 'VIDEO') reportPiPChange('enter');
            }, true);
            document.addEventListener('leavepictureinpicture', function(e) {
                if (e && e.target && e.target.tagName === 'VIDEO') reportPiPChange('exit');
            }, true);
            document.addEventListener('webkitpresentationmodechanged', function(event) {
                var video = event && event.target;
                if (!video || !video.webkitPresentationMode) return;
                reportPiPChange(video.webkitPresentationMode === 'picture-in-picture' ? 'enter' : 'exit');
            }, true);
            document.addEventListener('canplay', function(e) {
                if (e && e.target && e.target.tagName === 'VIDEO') {
                    try {
                        e.target.addEventListener('webkitpresentationmodechanged', function(ev) {
                            try { ev.stopPropagation(); } catch (err) {}
                        }, true);
                    } catch (err) {}
                }
            }, { capture: true, once: true, passive: true });

            // Picture in Picture: Swift sets `window.__tufeinPiPHold` while PiP is
            // armed/active; keep blur masking via _inPictureInPicture. Visibility events
            // are neutralized globally by blockVisibilityChangeScript.
            function _inPictureInPicture() {
                if (window.__tufeinPiPHold === true) return true;
                var v = document.querySelector('video');
                return !!(v && (v.webkitPresentationMode === 'picture-in-picture' || document.pictureInPictureElement === v));
            }

            // While the video is in the PiP window, mask the remaining page-lifecycle
            // events in the capture phase so YouTube does not pause playback on
            // backgrounding (visibilitychange/pagehide/freeze are already dropped by
            // blockVisibilityChangeScript). Window capture runs before page listeners.
            ['visibilitychange', 'webkitvisibilitychange', 'pagehide', 'freeze', 'blur'].forEach(function(type) {
                window.addEventListener(type, function(event) {
                    if ((event.target === window || event.target === document) && _inPictureInPicture()) {
                        event.stopImmediatePropagation();
                    }
                }, true);
            });

            // Page Visibility handler — registered through the saved native
            // addEventListener because blockVisibilityChangeScript drops page-level
            // registrations. Always-on masking makes document.hidden always false, so
            // the pageHidden/_wasHidden branch is effectively dead (kept harmless);
            // the visible branch still runs on visibilitychange and performs the
            // paused-video recovery play() when the page becomes visible again.
            addNativeEventListener(document, 'visibilitychange', function() {
                if (document.hidden) {
                    _wasHidden = true;
                    postMsg({type: 'pageHidden'});
                } else {
                    postMsg({type: 'pageVisible', wasHidden: _wasHidden});
                    // Page just became visible — reset the play-attempt counter so the
                    // poll loop's uncapped play() retries have a fresh budget. The cap
                    // was already removed (the test simulator's cover-present animation
                    // routinely takes >5s to finish), but resetting the counter here
                    // also ensures we don't keep trying to play forever after the page
                    // stabilised in a paused state.
                    _playAttempts = 0;
                    var v = document.querySelector('video');
                    if (v && v.paused) {
                        var p = v.play();
                        if (p && p['catch']) { p['catch'](function() {}); }
                    }
                }
            }, false);

            // Watch for YouTube's error overlay appearing in the DOM. This fires when
            // the player shows "Error 153 - Video player configuration error" (or similar)
            // instead of loading the video. MutationObserver is used so the check runs
            // asynchronously on DOM changes, not inside the pollVideo hot-path.
            var _errorReported = false;
            function checkErrorOverlay(node) {
                if (_errorReported || node.nodeType !== 1) return;
                var errEl = null;
                if (node.classList && node.classList.contains('ytp-error')) {
                    errEl = node;
                } else if (node.querySelector && node.querySelector('.ytp-error')) {
                    errEl = node.querySelector('.ytp-error');
                } else if (node.closest) {
                    // Content filled into an overlay that was already in the DOM (#158).
                    errEl = node.closest('.ytp-error');
                }
                if (!errEl) return;
                _errorReported = true;
                // Let the overlay finish filling in before reading its text.
                setTimeout(function() {
                    var txt = (errEl.textContent || '').trim();
                    var m = txt.match(/Error\\s+(\\d+)/i);
                    // -2 = sign-in / bot check (#158), handled as signInRequired natively.
                    var code = m ? parseInt(m[1], 10) : (/sign in|not a bot/i.test(txt) ? -2 : 153);
                    postMsg({type: 'error', code: code, text: txt.substring(0, 200)});
                }, 300);
            }
            var _observer = new MutationObserver(function(mutations) {
                for (var i = 0; i < mutations.length; i++) {
                    var added = mutations[i].addedNodes;
                    for (var j = 0; j < added.length; j++) { checkErrorOverlay(added[j]); }
                }
            });
            _observer.observe(document.documentElement, {childList: true, subtree: true});

            function pollVideo() {
                var video = document.querySelector('video');
                if (!video) return;

                // video.paused can flicker true→false within a single poll interval right
                // after a resume (confirmed via live device log on the Shorts copy of this
                // poll — see ShortsEmbedJS.swift's stateDetectionJS for the full story).
                // Debounce: only commit to the paused state on the 2nd consecutive poll
                // observing it after a playing state, so a transient blip doesn't get
                // broadcast as a real pause. Already-paused readings (and ended) report
                // immediately.
                var rawPaused = video.paused;
                var s;
                if (video.ended) {
                    s = 0;
                    _pausedCandidate = false;
                } else if (rawPaused) {
                    var wasActivelyPlaying = (_prevState === 1 || _prevState === 3);
                    if (wasActivelyPlaying && !_pausedCandidate) {
                        _pausedCandidate = true;
                        s = _prevState;
                    } else {
                        s = 2;
                    }
                } else {
                    _pausedCandidate = false;
                    s = (video.readyState >= 3) ? 1 : 3;
                }

                var t = video.currentTime || 0;

                if (_prevState === -2) {
                    _prevState = s;
                    var readyMedia = mediaState(video);
                    postMsg({type: 'ready', duration: readyMedia.duration,
                             live: readyMedia.live,
                             seekableStart: readyMedia.seekableStart,
                             seekableEnd: readyMedia.seekableEnd,
                             readyState: video.readyState, buffered: video.buffered.length});
                }

                // Kick off playback if YouTube's own autoplay didn't fire (common in WKWebView).
                // Retry every poll, no cap — when the WKWebView finally becomes visible
                // (cover-present animation completes, app returns from background, etc.)
                // the next play() will succeed. The 20-poll cap that used to be here was
                // removed because the test simulator's cover-present animation can take
                // >5s on the first run, leaving the page hidden long enough to exhaust
                // the old cap and leave the video stuck at t=0 indefinitely.
                if (video.paused && t === 0) {
                    _playAttempts++;
                    video.muted = true;
                    var p = video.play();
                    if (p && p['catch']) { p['catch'](function() {}); }
                }

                // Auto-unmute once playback is CONFIRMED actively progressing. Loading
                // muted (URL's mute=1 + the video.muted=true nudge above) exists solely
                // to satisfy WebKit's autoplay policy — autoplay is only ever guaranteed
                // to fire unmuted after a recent user gesture, so a muted start is the
                // only reliable way to avoid landing on a frozen first frame. Once we can
                // SEE forward progress (t advancing past startup), drop the mute exactly
                // once. Gated by _autoUnmuted so a later user-initiated mute (via
                // YouTube's own controls=1 chrome) is never fought/overridden.
                //
                // Both video.muted AND #movie_player.unMute() are needed: YouTube's
                // player object keeps its own internal mute flag (seeded true from the
                // mute=1 URL param) and periodically re-applies it onto video.muted,
                // undoing a DOM-only override ~250ms later. unMute() updates that
                // internal flag directly.
                if (!_autoUnmuted && !video.paused && t > 0.1 && s === 1) {
                    _autoUnmuted = true;
                    video.muted = false;
                    var ytPlayer = document.getElementById('movie_player');
                    if (ytPlayer && typeof ytPlayer.unMute === 'function') { ytPlayer.unMute(); }
                    postMsg({type: 'autoUnmuted', t: t, muted: video.muted});
                }

                // Track video.muted transitions. When we see false→true AFTER _autoUnmuted
                // and the page was recently hidden, iOS re-muted the video during background.
                // Start the retry cycle to fight it from inside the iframe (correct frame,
                // always has access to movie_player) rather than from a Swift eval.
                if (_prevMuted !== null && video.muted !== _prevMuted) {
                    if (video.muted && _autoUnmuted && _wasHidden) {
                        // iOS re-muted after background — arm the retry loop.
                        _wasHidden = false;
                        _bgRemutePollRetries = 12;
                        postMsg({type: 'bgRemute', t: t, retriesArmed: _bgRemutePollRetries});
                    } else if (video.muted && _autoUnmuted) {
                        // Muted without a preceding background event — treat as user action.
                        postMsg({type: 'userMute', t: t});
                    }
                    postMsg({type: 'muteChange', muted: video.muted, t: t, prevMuted: _prevMuted});
                }
                _prevMuted = video.muted;

                // Self-healing unmute: re-apply every poll tick until the counter runs out.
                // Runs entirely inside the iframe's document so movie_player is always
                // reachable — no embedFrameInfo needed, no cross-origin issues.
                if (_bgRemutePollRetries > 0) {
                    _bgRemutePollRetries--;
                    video.muted = false;
                    var ytp = document.getElementById('movie_player');
                    if (ytp && typeof ytp.unMute === 'function') { ytp.unMute(); }
                    postMsg({type: 'pollUnmuted', t: t, retriesLeft: _bgRemutePollRetries, muted: video.muted});
                }

                // Stuck-buffering watchdog (see _stuckPolls declaration): counts
                // buffering polls without forward progress; a user pause reports
                // state 2, so it never triggers this.
                if (s === 3) {
                    if (t > _lastAdvanceT + 0.05) {
                        _lastAdvanceT = t;
                        // Natural progress re-arms the watchdog — but a seek by
                        // our own jog also moves currentTime without unblocking
                        // playback. Once jogged, keep counting toward the reload
                        // instead of resetting on the seek-induced advance.
                        if (!_stuckJogged) {
                            _stuckPolls = 0;
                            _stuckReloaded = false;
                        } else {
                            _stuckPolls++;
                        }
                    } else {
                        _stuckPolls++;
                    }
                    if (_stuckPolls === 24 && !_stuckJogged) {
                        // ~6s stuck: jog + muted replay to unstall MSE appends.
                        // Re-arm auto-unmute so a successful recovery unmutes
                        // again (it already fired earlier in this session).
                        _stuckJogged = true;
                        _autoUnmuted = false;
                        try {
                            if (isFinite(video.duration) && video.duration > 1) {
                                video.currentTime = Math.min(t + 0.25, video.duration - 0.5);
                            }
                        } catch(e) {}
                        video.muted = true;
                        var pj = video.play();
                        if (pj && pj['catch']) { pj['catch'](function() {}); }
                        postMsg({type: 'stuckBuffering', stage: 'jog', t: t});
                    } else if (_stuckPolls === 48 && !_stuckReloaded) {
                        // ~12s still stuck: one reload restarts the embed (the
                        // page is visible by now, so the config check passes).
                        _stuckReloaded = true;
                        postMsg({type: 'stuckBuffering', stage: 'reload', t: t});
                        try { location.reload(); } catch(e) {}
                    }
                } else {
                    _stuckPolls = 0;
                    _stuckJogged = false;
                    _stuckReloaded = false;
                    _lastAdvanceT = t;
                }

                var tickMedia = mediaState(video);
                postMsg({type: 'tick', t: t, state: s, duration: tickMedia.duration,
                         live: tickMedia.live,
                         seekableStart: tickMedia.seekableStart,
                         seekableEnd: tickMedia.seekableEnd});

                if (s !== _prevState) {
                    _prevState = s;
                    postMsg({type: 'stateChange', state: s});
                }
            }

            setInterval(pollVideo, 250);
        })();
        """
}

// MARK: - Sign-in URL detection (#158)

extension TOSPlayerViewModel {
    /// Whether `url` is a Google / YouTube sign-in page — what the embed's bot-check
    /// "Sign in" button opens. Only sign-in paths count: YouTube pages also load hidden
    /// accounts.google.com / accounts.youtube.com frames (cookie rotation, connection
    /// checks) during normal playback.
    nonisolated static func isSignInURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let isGoogleOrYouTube =
            host == "youtube.com" || host.hasSuffix(".youtube.com")
            || host == "google.com" || host.hasSuffix(".google.com")
        guard isGoogleOrYouTube else { return false }
        let path = url.path.lowercased()
        if host.hasPrefix("accounts.") {
            return path.contains("signin") || path.contains("servicelogin")
        }
        return path.hasPrefix("/signin") || path.hasPrefix("/servicelogin")
    }
}

// MARK: - TOSNavigationDelegate

/// Separate NSObject navigation delegate to ensure Objective-C dispatch works correctly
/// when the view model is a `@MainActor @Observable` actor-isolated class.
/// WKWebView holds a weak reference — TOSPlayerViewModel retains this strongly.
private final class TOSNavigationDelegate: NSObject, WKNavigationDelegate, WKUIDelegate {

    /// Called when the embed tries to open a Google / YouTube sign-in page (#158).
    var onSignInRequested: (@MainActor (URL) -> Void)?

    /// Called when a navigation fails; the VM decides whether it is a
    /// transient network failure worth recording as `webViewLoadFailed`.
    var onNavigationFailed: (@MainActor (Error) -> Void)?

    private func routeSignIn(_ url: URL) -> Bool {
        guard TOSPlayerViewModel.isSignInURL(url) else { return false }
        MainActor.assumeIsolated { onSignInRequested?(url) }
        return true
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        // Only taps: background frames the page loads itself must never trigger a fallback.
        if navigationAction.navigationType == .linkActivated,
            let url = navigationAction.request.url, routeSignIn(url)
        {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    /// New-window requests (`target=_blank` / `window.open`) from the embed.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let url = navigationAction.request.url
        tosLog.notice("[nav] embed requested new window: \(url?.absoluteString ?? "nil", privacy: .public)")
        if let url { _ = routeSignIn(url) }
        return nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        // Post navfinished at didCommit (document committed, before resources load).
        // Using didFinish would delay the notification until all subframes (including
        // the YouTube iframe) have loaded, but with iframe wrapping the iframe often
        // finishes after an error fires and the navigation is cancelled. didCommit
        // fires as soon as the main document is ready — reliable for the test gate.
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName("com.void.smarttube.tosplayer.navfinished" as CFString),
            nil, nil, true
        )
        tosLog.notice("[nav] navigation committed (navfinished posted)")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        tosLog.notice("[nav] navigation finished")
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        tosLog.error("[nav] provisional navigation failed: \(error)")
        MainActor.assumeIsolated { onNavigationFailed?(error) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        tosLog.error("[nav] navigation failed: \(error)")
        MainActor.assumeIsolated { onNavigationFailed?(error) }
    }
}

// MARK: - ScriptMessageProxy

/// Breaks the retain cycle: `WKUserContentController` retains its handlers strongly.
/// This proxy holds a `weak` reference to the real handler target so
/// `TOSPlayerViewModel` is not kept alive by the web view's content controller.
private final class ScriptMessageProxy: NSObject, WKScriptMessageHandler, @unchecked Sendable {
    weak var target: TOSPlayerViewModel?

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let body = message.body as? String else { return }
        // `message.frameInfo` is the missing link for fixing play/seekTo/setPlaybackRate
        // (see `embedFrameInfo`'s doc comment) — it identifies exactly which frame this
        // message originated from, including the cross-origin YouTube embed iframe.
        //
        // We thread it through via `MainActor.assumeIsolated` rather than the previous
        // `Task { @MainActor in ... }` hop: WKScriptMessageHandler delivery is
        // documented by Apple to always occur on the main thread, so `assumeIsolated`
        // safely asserts that and calls straight into the @MainActor view model with
        // NO actor-boundary crossing. That matters because `WKFrameInfo` is a non-Sendable
        // Objective-C type — capturing it in the `@Sendable` closure a `Task { @MainActor
        // in ... }` requires is a Swift 6 concurrency error, whereas `assumeIsolated`'s
        // closure is plain `@MainActor`-isolated (no Sendable requirement at all).
        let frameInfo = message.frameInfo
        MainActor.assumeIsolated { [weak target] in
            target?.handleScriptMessage(body, frameInfo: frameInfo)
        }
    }
}

#endif  // !os(tvOS)
