import Foundation

// MARK: - AppSettings

/// Persisted app-wide preferences (mirrors Android `PlayerData`, `MainUIData`, `GeneralData`, etc.).
public struct AppSettings: Codable {
    // MARK: Player
    public var preferredQuality: VideoQuality
    public var playbackSpeed: Double
    /// Per-channel playback speeds (channelId → speed). Overrides `playbackSpeed`
    /// when set for the playing video's channel (TOS iOS player).
    public var channelPlaybackSpeeds: [String: Double]
    public var autoplayEnabled: Bool
    public var subtitlesLanguage: String?
    public var backgroundPlaybackEnabled: Bool
    /// When `true`, the player automatically rotates to landscape when a video starts on iPhone.
    public var landscapeAlwaysPlay: Bool
    /// When `true`, Picture-in-Picture is available and the PiP button is shown in the player.
    public var pipEnabled: Bool
    /// When `true` (default), pressing back or swiping down minimizes the player to the
    /// in-app mini-player bar instead of stopping playback. When `false`, the player is
    /// dismissed and playback stops — mirrors the behaviour of a standalone player app.
    public var miniPlayerEnabled: Bool
    /// Seconds to seek backward (configurable; default 10 mirrors Android's default).
    public var seekBackSeconds: Int
    /// Seconds to seek forward (configurable; default 30 mirrors Android's default).
    public var seekForwardSeconds: Int
    /// Seconds before the player controls auto-hide after the last interaction.
    /// Mirrors Android's `PlayerData.controlsHideTimeoutMs`. Default: 4.
    public var controlsHideTimeout: Int

    /// Video presentation mode: Fit keeps the black letterbox, Fill fills the
    /// screen area around the completely visible video with the ambient
    /// backdrop. Never crops the video frame (W14).
    public enum VideoGravityMode: String, Codable, CaseIterable, Sendable {
        case fit  // letterbox/pillarbox, black background
        case fill  // whole frame visible, ambient backdrop fills the rest

        /// "Fit" / "Fill" for "Video Fit: …" labels (W13 menu row, settings, stats).
        public var fillFitLabel: String {
            self == .fill ? "Fill" : "Fit"
        }

        /// The opposite mode, for tap-to-toggle affordances (W13).
        public var toggled: VideoGravityMode {
            self == .fit ? .fill : .fit
        }
    }
    public var videoGravityMode: VideoGravityMode {
        // W13 sync: `videoFitMode` below is the same preference under its
        // canonical name. The two stored properties are kept equal by these
        // didSets (equality-guarded, so the cross-assignment terminates), so
        // AVPlayer code reading `videoGravityMode` and TOS/settings code
        // reading `videoFitMode` can never diverge. `resetPlayer` resets
        // `videoGravityMode`, which syncs `videoFitMode` to `.fit` as well.
        didSet {
            if videoFitMode != videoGravityMode { videoFitMode = videoGravityMode }
        }
    }

    /// W13: canonical name for the persisted Video Fit preference, shared by the
    /// TOS embed player (CSS-transform fill) and the AVPlayer pipeline
    /// (`resizeAspect` / `resizeAspectFill`). This is deliberately a typealias
    /// for `VideoGravityMode`, not a second enum: the pre-W13
    /// `videoGravityMode` property (already persisted, already read by
    /// AVPlayer and by the Player-settings "Video Fit" picker) keeps working
    /// unchanged, and existing installs keep their stored value — decoding
    /// resolves one value (explicit `videoFitMode` key wins, else legacy
    /// `videoGravityMode`, else default `.fit`) into both properties.
    public typealias VideoFitMode = VideoGravityMode

    /// "Video Fit: Fit/Fill" (W13), same preference as `videoGravityMode`
    /// (see the sync note there). Default `.fit` preserves today's behaviour
    /// exactly. Both keys are written on encode with equal values; older app
    /// versions ignore the newer key in their per-field decoding.
    public var videoFitMode: VideoFitMode {
        didSet {
            if videoGravityMode != videoFitMode { videoGravityMode = videoFitMode }
        }
    }

    /// When `true`, the current video replays from the start instead of advancing.
    public var loopEnabled: Bool
    /// When `true`, autoplay picks a random video from the related-videos list.
    public var shuffleEnabled: Bool
    /// When `true`, playing from the Current Queue picks a random remaining video instead of the next sequential one.
    /// Independent from `shuffleEnabled` (which shuffles YouTube recommendations after non-queue playback).
    public var queueShuffleEnabled: Bool

    // MARK: Playback power-user / gestures / captions / queue / sleep

    /// Global incognito: suppress all watch-history writes (local + YouTube pings) while on.
    public var incognitoModeEnabled: Bool
    /// Master switch for keyword/channel content filters.
    public var contentFiltersEnabled: Bool
    /// Case-insensitive keywords matched against video title / channel title / description.
    public var blockedKeywords: [String]
    /// Separate switch to hide only the Shorts shelf on Home (while `hideShorts` hides Shorts everywhere).
    public var hideShortsRow: Bool
    /// Hide the native TOS top control cluster (back/speed/more/PiP/landscape).
    public var hidePlayerTopControls: Bool
    /// Hide SponsorBlock skip/undo toasts (skipping still works if enabled).
    public var hideSponsorToasts: Bool

    /// Return YouTube Dislike presentation options.
    public var rydShowExactCounts: Bool
    public var rydShowPercentage: Bool
    public var rydRatioStyle: RYDRatioStyle

    /// Gesture tuning (iOS player overlays).
    public var gestureSensitivity: GestureSensitivity
    /// Outer fraction of screen width used for brightness (left) / volume (right) drags.
    public var gestureEdgeZoneFraction: Double
    /// Double-tap left/right seek and hold-for-2x speed.
    public var doubleTapSeekEnabled: Bool
    /// Fraction of width at each edge that triggers seek on double-tap.
    public var doubleTapSeekZoneFraction: Double
    public var holdForSpeedEnabled: Bool
    public var holdForSpeedRate: Double
    public var gestureHUDStyle: GestureHUDStyle
    public var hapticsStrength: HapticsStrength
    /// Extra user-defined playback speeds merged with `availableSpeeds`.
    public var customPlaybackSpeeds: [Double]
    /// AVPlayer-path quality memory (TOS quality is controlled by the embed).
    public var rememberQualityPerChannel: Bool
    public var channelPreferredQualities: [String: String]
    public var captionStyle: CaptionStylePreference
    /// Queue repeat behavior; `loopEnabled` remains the current-video loop switch.
    public var queueRepeatMode: QueueRepeatMode
    public var sleepTimerFadeOutEnabled: Bool

    // MARK: UI
    public var defaultSection: String
    public var compactThumbnails: Bool
    /// Loads 1280×720 CDN thumbnails instead of the smaller API-provided ones.
    public var highResThumbnails: Bool
    /// #121: hides videos from Home/Subscriptions once their watched fraction
    /// (`Video.watchProgress`, YouTube's own resume-progress signal) reaches
    /// `hideWatchedThreshold`. History is deliberately never filtered by this —
    /// watched videos are the entire point of that section.
    public var hideWatchedVideos: Bool
    /// Removes videos marked as most relevant from the Subscriptions feed.
    public var hideMostRelevantSection: Bool
    /// 0.0...1.0 — how far into a video counts as "watched" for `hideWatchedVideos`.
    public var hideWatchedThreshold: Double
    /// #107/#143: opts the app out of iOS 26's Liquid Glass tab bar. Apple's documented
    /// mechanism (`UIDesignRequiresCompatibility` in Info.plist) is build-time only and
    /// can't back a live, per-user toggle — see `TabBarLiquidGlassConfigurator`, which
    /// instead restyles the actual on-screen `UITabBar` instance directly. Takes effect
    /// immediately, no restart needed.
    public var disableLiquidGlass: Bool
    /// #92: when `true`, AppEntry.swift's init() skips `FirebaseApp.configure()` entirely
    /// so the SDK makes no network calls at launch (fixes a reported startup delay when
    /// analytics domains are DNS-blocked). Read once at process launch like
    /// `disableLiquidGlass` above — takes effect on the *next* launch, not live.
    public var disableAnalytics: Bool
    /// #126: SHA256 hex digest of the Settings-screen parental-control PIN (see
    /// `SettingsPINHasher`). `nil` means no PIN is configured and Settings behaves as
    /// today with no lock. Never stores the raw PIN.
    public var settingsPINHash: String?
    /// Alternate app icon name chosen by the user (`nil` = primary app icon).
    /// Requires matching `CFBundleAlternateIcons` entries in Info.plist and alternate
    /// icon sets in the asset catalog; builds without them disable the picker.
    public var appIconName: String?
    public var hideShorts: Bool
    public var hideLiveShorts: Bool
    public var hideVideoPremieres: Bool
    /// S2/W4: persisted feed focus mode for Home/Subscriptions-style feeds.
    /// `HomeViewModel` and `BrowseViewModel` (Home/Recommended/Subscriptions
    /// sections only) filter with this mode alongside — never instead of —
    /// `HiddenVideoStore` and `ContentFilterPolicy`, so blocked channels,
    /// keyword filters and "Not interested" hides keep applying unchanged.
    /// Search, Library, Channel, History, Watch Later and the dedicated
    /// Shorts/Live sections are deliberately unaffected.
    public var feedFocusMode: FeedFocusMode
    /// Whether to show the "Continue watching" shelf on Home (default true).
    public var showContinueWatchingShelf: Bool
    /// When `true` (default), a per-device `visitorData` token is included in home-feed
    /// requests so YouTube tailors recommendations to this device.
    /// When `false`, the token is cleared and YouTube returns its default shared feed.
    public var perDeviceRecommendationsEnabled: Bool
    /// Search/browse region+language (W12): a `"<language>-<REGION>"` preset
    /// (see `searchRegionPresets`), or `"system"` to follow the device locale.
    /// Drives the `hl`/`gl` fields of the web/TV InnerTube client contexts used
    /// for search and browse requests; player-only clients (iOS/Android/MWEB/…)
    /// are unchanged. The default `"en-US"` exactly preserves the pre-W12
    /// hardcoded `hl=en`/`gl=US` contexts, so untouched installs are unaffected.
    public var searchRegion: String
    public var themeName: ThemeName
    public var accentColor: AccentColorChoice
    /// Video grid column count when the window is taller than wide (ignored on tvOS).
    public var gridColumnsPortrait: Int
    /// Video grid column count when the window is wider than tall (ignored on tvOS).
    public var gridColumnsLandscape: Int
    /// Ordered list of section types visible in the sidebar/tab bar.
    /// When empty, all default sections are shown.
    public var enabledSections: [BrowseSection.SectionType]
    /// When `true` (default), shows the action buttons below the player on the watch page.
    public var watchPageShowActions: Bool
    /// User-ordered watch-page action bar (YT-04). Always a permutation of
    /// `WatchPageAction.defaultOrder` after decoding (see `normalizedOrder`):
    /// duplicates are dropped and any missing actions are appended in default
    /// relative order, so older/newer persisted data can never break the row.
    public var watchPageActionOrder: [WatchPageAction]
    /// Actions hidden from the watch-page action bar (YT-04). Order in this list
    /// is irrelevant; membership is what matters. The master
    /// `watchPageShowActions` toggle still gates the whole row.
    public var watchPageHiddenActions: [WatchPageAction]
    /// When `true` (default), shows chapters on the watch page.
    public var watchPageShowChapters: Bool
    /// When `true` (default), shows comments on the watch page.
    public var watchPageShowComments: Bool
    /// When `true` (default), shows related videos on the watch page.
    public var watchPageShowRelated: Bool
    /// When `true` (default), shows the SponsorBlock badge on the watch page.
    public var watchPageShowSponsorInfo: Bool
    /// When `true` (default), shows the video description block on the watch page.
    public var watchPageShowDescription: Bool

    /// One action in the watch-page action bar (YT-04). Case order is the
    /// pre-configurability left-to-right order in `TOSWatchPageView.actionRow`:
    /// like · dislike · share · save · queue · playlist · watch-on-YouTube.
    public enum WatchPageAction: String, Codable, CaseIterable, Sendable {
        case like
        case dislike
        case share
        case save
        case queue
        case playlist
        case watchOnYouTube

        /// Today's (default) action order; `allCases` in declaration order.
        public static var defaultOrder: [WatchPageAction] { allCases }

        /// Human-readable title used by Settings and accessibility labels.
        public var title: String {
            switch self {
            case .like: return "Like"
            case .dislike: return "Dislike"
            case .share: return "Share"
            case .save: return "Save"
            case .queue: return "Queue"
            case .playlist: return "Playlist"
            case .watchOnYouTube: return "Watch on YouTube"
            }
        }

        /// Drops duplicates, keeping the first occurrence of each action.
        public static func deduplicated(_ actions: [WatchPageAction]) -> [WatchPageAction] {
            var result: [WatchPageAction] = []
            for action in actions where !result.contains(action) { result.append(action) }
            return result
        }

        /// Normalizes a persisted/requested order into a full permutation:
        /// duplicates dropped (first wins), then any missing known actions
        /// appended in default relative order. Unknown IDs cannot exist in
        /// this typed list; a persisted array containing an unknown raw value
        /// fails decoding wholesale and falls back to `defaultOrder` via
        /// `safeDecode` in `AppSettings.init(from:)`.
        public static func normalizedOrder(_ order: [WatchPageAction]) -> [WatchPageAction] {
            var result = deduplicated(order)
            for action in allCases where !result.contains(action) { result.append(action) }
            return result
        }
    }

    /// Visible actions in their configured order: `watchPageActionOrder`
    /// normalized, minus `watchPageHiddenActions`.
    public var visibleWatchPageActions: [WatchPageAction] {
        let hidden = Set(watchPageHiddenActions)
        return WatchPageAction.normalizedOrder(watchPageActionOrder)
            .filter { !hidden.contains($0) }
    }

    /// Render items for the action bar. An immediately-adjacent like→dislike
    /// pair collapses into the original combined pill group; every other
    /// action renders standalone at its configured position, so reordering
    /// like and dislike apart (or hiding one) still honours the order.
    public var watchPageActionRenderItems: [WatchPageActionRenderItem] {
        Self.renderItems(forVisibleActions: visibleWatchPageActions)
    }

    public static func renderItems(
        forVisibleActions visible: [WatchPageAction]
    ) -> [WatchPageActionRenderItem] {
        var items: [WatchPageActionRenderItem] = []
        var index = 0
        while index < visible.count {
            if visible[index] == .like, index + 1 < visible.count, visible[index + 1] == .dislike {
                items.append(.likeDislikeGroup)
                index += 2
            } else {
                items.append(.action(visible[index]))
                index += 1
            }
        }
        return items
    }
    /// When `true` (default), action buttons and chapter selections provide haptic feedback.
    public var hapticsEnabled: Bool
    /// When `true` (default), fetches community dislike estimates from Return YouTube
    /// Dislike and shows dislike counts + a like/dislike ratio bar on the watch page.
    public var returnYouTubeDislikeEnabled: Bool
    /// When `true`, the app checks subscribed/followed channels for new uploads while
    /// in the foreground and posts local notifications (opt-in; no background polling).
    public var channelNotificationsEnabled: Bool
    /// When `true` (default), keeps the screen awake while a TOS video is playing.
    public var keepScreenOnEnabled: Bool
    /// First-run onboarding completion flag.
    public var hasCompletedOnboarding: Bool
    /// Optional app-level lock (PIN, with biometrics when available).
    public var appLockEnabled: Bool
    public var useBiometricsForAppLock: Bool
    public var useBiometricsForSettingsLock: Bool
    /// Hide/restrict mature or live content for a safer feed.
    public var safeModeEnabled: Bool
    /// Card density preference (comfortable vs compact list).
    public var density: UIDensity

    // MARK: General

    /// Controls whether watch history is recorded locally and fetched from YouTube.
    /// Mirrors Android's `GeneralData.historyEnabled`.
    public enum HistoryState: String, Codable, CaseIterable, Sendable {
        /// Default — history is fetched from YouTube and local positions are saved.
        case enabled = "enabled"
        /// History section shows nothing and local watch positions are not saved.
        case disabled = "disabled"
    }
    public var historyState: HistoryState

    // MARK: SponsorBlock

    /// Per-segment action that controls how each SponsorBlock category is handled.
    /// Mirrors Android's per-category action setting in `SponsorBlockData`.
    public enum SponsorBlockAction: String, Codable, CaseIterable, Sendable {
        /// Automatically skip the segment without user interaction.
        case skip = "skip"
        /// Show a dismissible toast and let the user manually skip.
        case showToast = "showToast"
        /// Play the segment silently (volume 0), restoring volume afterwards.
        case mute
        /// Take no action — segment plays through normally.
        case nothing = "nothing"
    }

    public var sponsorBlockEnabled: Bool
    /// Per-category action. Categories absent from this dict are treated as `.nothing`.
    public var sponsorBlockActions: [SponsorSegment.Category: SponsorBlockAction]
    /// Minimum segment length (seconds). Segments shorter than this value are ignored.
    /// 0 means "accept all" (no filtering). Mirrors Android's `SponsorBlockData.minSegmentDuration`.
    public var sponsorBlockMinSegmentDuration: Double
    /// Channels where SponsorBlock is disabled. Key = channelId, value = display title.
    /// Mirrors Android's `SponsorBlockData.excludedChannels`.
    public var sponsorBlockExcludedChannels: [String: String]
    /// Channels hidden from the feed via "Don't Recommend Channel". Key = channelId, value = channel title.
    /// Persists across sessions and syncs via iCloud when `iCloudSyncEnabled` is true.
    public var blockedChannels: [String: String]

    /// Convenience: the set of categories whose action is not `.nothing`.
    /// Passed to `SponsorBlockService.fetchSegments` so we only fetch relevant segments.
    public var activeSponsorCategories: Set<SponsorSegment.Category> {
        Set(sponsorBlockActions.compactMap { $0.value != .nothing ? $0.key : nil })
    }

    /// Returns the action for a given category (`.nothing` if not configured).
    public func sponsorAction(for category: SponsorSegment.Category) -> SponsorBlockAction {
        sponsorBlockActions[category] ?? .nothing
    }

    /// Effective playback speed for a channel: the per-channel override when set,
    /// otherwise the global preference.
    public func playbackSpeed(forChannelId channelId: String?) -> Double {
        if let channelId, let speed = channelPlaybackSpeeds[channelId],
            allAvailableSpeeds.contains(speed)
        {
            return speed
        }
        return playbackSpeed
    }

    /// Sets both the global speed and the per-channel override (when a channel is known).
    public mutating func setPlaybackSpeed(_ speed: Double, forChannelId channelId: String?) {
        playbackSpeed = speed
        if let channelId, !channelId.isEmpty {
            channelPlaybackSpeeds[channelId] = speed
        }
    }

    // MARK: Audio
    /// BCP 47 language code of the user's preferred audio track (e.g. "es", "fr", "pt-BR").
    /// `nil` means use the HLS default. Set implicitly when the user picks a track in the player.
    public var preferredAudioLanguage: String?

    /// BCP 47 language code of the user's last selected caption track (e.g. "en", "es").
    /// `nil` means captions are off. Set implicitly when the user picks a caption track in the player.
    /// Applied automatically to each new video on load.
    public var preferredCaptionLanguage: String?

    /// BCP 47 language code of the user's chosen transcript language (W18, e.g. "en", "es", "pt-BR").
    /// `nil` means follow the preferred caption language, then the device language (the V5
    /// defaulting rules in `TranscriptView.defaultTranscriptTrack`). Set when the user picks a
    /// language in the transcript sheet's picker (including an auto-translated `tlang` variant,
    /// whose `languageCode` is its target); cleared by the picker's "Follow preferred/device"
    /// option or by resetting the Captions settings section. A stored code that matches no
    /// available track on a video degrades to the V5 defaults for that video — it never crashes
    /// and is never cleared merely because one video lacks it. Blank/whitespace values normalize
    /// to `nil` (see `normalizedTranscriptLanguageCode`).
    public var transcriptLanguageCode: String? {
        didSet {
            let normalized = Self.normalizedTranscriptLanguageCode(transcriptLanguageCode)
            if transcriptLanguageCode != normalized { transcriptLanguageCode = normalized }
        }
    }

    /// Trims whitespace and maps empty results to `nil` — the minimal validation for a stored
    /// transcript language code. Unknown codes are kept verbatim (they degrade to the V5
    /// defaulting rules at resolution time in `TranscriptView`); they are never rejected here.
    public static func normalizedTranscriptLanguageCode(_ code: String?) -> String? {
        guard let code else { return nil }
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: DeArrow
    public var deArrowEnabled: Bool

    // MARK: Network
    /// Optional URL of a self-hosted poToken microservice (e.g. youtube-trusted-session-generator).
    /// When set, `ServerPoTokenProvider` is wired up to `InnerTubeAPI` so poToken is injected
    /// into every `/player` request. Nil by default — no token is sent until the user configures
    /// a server URL (see docs/potoken.md §Step 5).
    public var poTokenServiceURL: URL?

    // MARK: Audio-only mode
    /// When `true`, videos load only the audio stream and display the thumbnail.
    /// ~90% data reduction vs 1080p. Live streams are excluded automatically.
    public var audioOnlyMode: Bool

    // MARK: Codec preference (V5 playback intelligence)

    /// Preferred video codec for adaptive format selection. Replaces the
    /// legacy `preferH264` Bool (V5): legacy `true` migrates to `.h264`,
    /// `false` to `.auto`; an explicit `codecPreference` key always wins
    /// over the legacy key when both are present (see `init(from:)`).
    ///
    /// Synced with the legacy `preferH264` Bool below via equality-guarded
    /// didSets (the same pattern as `videoGravityMode`/`videoFitMode`), so
    /// read-only call sites that still read the old Bool (e.g.
    /// `PlaybackViewModel+Fallback`, which this wave must not edit) can
    /// never diverge from the canonical preference. Both keys are written
    /// on encode; older app versions ignore the newer key in their
    /// per-field decoding and honour the legacy Bool.
    public var codecPreference: CodecPreference {
        didSet {
            let synced = codecPreference == .h264
            if preferH264 != synced { preferH264 = synced }
        }
    }

    /// Legacy `preferH264` Bool, kept in sync with `codecPreference`
    /// (`true` exactly when `.h264`; setting it maps `true` → `.h264`,
    /// `false` → `.auto`). Persisted for downgrade compatibility; new
    /// code reads `codecPreference`.
    public var preferH264: Bool {
        didSet {
            let synced = CodecPreference(preferH264: preferH264)
            if codecPreference != synced { codecPreference = synced }
        }
    }

    /// Preferred video codec for adaptive selection (V5). `.auto` keeps
    /// today's height → bitrate ranking with no codec priority.
    public enum CodecPreference: String, Codable, CaseIterable, Sendable {
        case auto
        case av1
        case vp9
        case h264

        /// Picker label ("Auto" / "AV1" / "VP9" / "H.264").
        public var title: String {
            switch self {
            case .auto: return "Auto"
            case .av1: return "AV1"
            case .vp9: return "VP9"
            case .h264: return "H.264"
            }
        }

        /// Whether a format's `mimeType`/codecs string denotes this codec.
        /// Matching follows the strings `VideoFormat` already exposes:
        /// `avc1` (H.264), `av01` (AV1), `vp09`/`vp9` (VP9). `.auto` matches
        /// nothing (no codec priority).
        public func matches(mimeType: String) -> Bool {
            switch self {
            case .auto: return false
            case .av1: return mimeType.contains("av01")
            case .vp9: return mimeType.contains("vp09") || mimeType.contains("vp9")
            case .h264: return mimeType.contains("avc1")
            }
        }

        /// `true` only for `.h264` — the exact legacy `preferH264` meaning.
        public var prefersH264: Bool { self == .h264 }

        /// Migrates the legacy Bool dimension: `true` → `.h264`, `false` → `.auto`.
        public init(preferH264: Bool) {
            self = preferH264 ? .h264 : .auto
        }
    }

    // MARK: Cellular quality cap (V5 playback intelligence)

    /// On cellular (WWAN) only, caps automatic/default quality at this level.
    /// `.off` (the default) is byte-identical to pre-V5 behaviour. Manual
    /// per-video picks — including an explicit Auto pick — always win.
    public var cellularQualityCap: CellularQualityCap

    /// Cellular-interface kind the cap resolution runs against. The Core
    /// policy layer only sees this pure value; the `NWPathMonitor` mapping
    /// that produces it lives in the `SmartTubeIOS` target.
    public enum PlaybackInterfaceKind: String, CaseIterable, Sendable {
        case wifi
        case cellular
        case unknown
    }

    public enum CellularQualityCap: String, Codable, CaseIterable, Sendable {
        case off
        case q480 = "480p"
        case q720 = "720p"
        case q1080 = "1080p"

        /// Picker label ("Off" / "480p" / "720p" / "1080p").
        public var title: String {
            switch self {
            case .off: return "Off"
            case .q480: return "480p"
            case .q720: return "720p"
            case .q1080: return "1080p"
            }
        }

        /// Height cap in pixels; `nil` when `.off` (no cap).
        public var maxHeight: Int? {
            switch self {
            case .off: return nil
            case .q480: return 480
            case .q720: return 720
            case .q1080: return 1080
            }
        }

        /// The cap as a `VideoQuality`; `nil` when `.off`.
        public var videoQuality: VideoQuality? {
            guard let maxHeight else { return nil }
            return VideoQuality.from(height: maxHeight)
        }

        /// Resolves the effective automatic quality:
        /// `min(preferredQuality, cap)` on cellular only. Wi-Fi, unknown
        /// interfaces and `.off` return `preferredQuality` unchanged, and a
        /// manual per-video pick (`hasManualOverride`) always wins verbatim.
        public func resolvedQuality(
            preferredQuality: VideoQuality,
            interfaceKind: PlaybackInterfaceKind,
            hasManualOverride: Bool
        ) -> VideoQuality {
            guard !hasManualOverride, interfaceKind == .cellular,
                let capHeight = maxHeight, let capQuality = videoQuality
            else { return preferredQuality }
            guard let preferredHeight = preferredQuality.maxHeight else { return capQuality }
            return preferredHeight <= capHeight ? preferredQuality : capQuality
        }
    }

    /// `preferredQuality` resolved against the cellular cap for the given
    /// interface (see `CellularQualityCap.resolvedQuality`).
    public func resolvedPreferredQuality(
        interfaceKind: PlaybackInterfaceKind,
        hasManualOverride: Bool
    ) -> VideoQuality {
        cellularQualityCap.resolvedQuality(
            preferredQuality: preferredQuality,
            interfaceKind: interfaceKind,
            hasManualOverride: hasManualOverride)
    }

    // MARK: Downloads

    /// Maximum number of downloads running at the same time (W15); further
    /// downloads wait in FIFO order and start automatically as slots free up.
    /// Valid range is `Self.downloadMaxConcurrentDownloadsRange` (1...4);
    /// the value is clamped at decode time and again at every use site
    /// (`clampedDownloadMaxConcurrentDownloads`), so a hand-edited or
    /// imported payload can never exceed the range. Default 2.
    public var downloadMaxConcurrentDownloads: Int

    /// Default for `downloadMaxConcurrentDownloads`.
    public static let defaultDownloadMaxConcurrentDownloads = 2
    /// Valid range for `downloadMaxConcurrentDownloads`.
    public static let downloadMaxConcurrentDownloadsRange: ClosedRange<Int> = 1...4

    /// `downloadMaxConcurrentDownloads` clamped into
    /// `downloadMaxConcurrentDownloadsRange` — the value use sites (the
    /// download queue scheduler) must read instead of the raw property.
    public var clampedDownloadMaxConcurrentDownloads: Int {
        Self.clampedDownloadMaxConcurrentDownloads(downloadMaxConcurrentDownloads)
    }

    /// Clamps an arbitrary value into `downloadMaxConcurrentDownloadsRange`.
    public static func clampedDownloadMaxConcurrentDownloads(_ value: Int) -> Int {
        min(max(value, downloadMaxConcurrentDownloadsRange.lowerBound), downloadMaxConcurrentDownloadsRange.upperBound)
    }

    // MARK: iCloud sync
    /// When `true`, local user data (subscriptions, RSS feeds, video state, queue) is
    /// synced to iCloud via `NSUbiquitousKeyValueStore`. Defaults to `false` (opt-in).
    public var iCloudSyncEnabled: Bool

    // MARK: Experimental (macOS / iOS)
    /// When `true` on macOS, the YouTube IFrame-based TOS-compliant player is used
    /// instead of the AVPlayer-based pipeline. Ads will play. Quality control is unavailable.
    /// Opt-in experiment — has no effect on tvOS.
    public var useTOSPlayerOnMac: Bool

    // Note: there is no `useTOSPlayerOnIOS` setting. The TOS-compliant player is
    // always used on iOS (PlayerRouter.open(), gated #if os(iOS)) — see
    // SettingsStore.useTOSPlayerOnIOS, which is a non-persisted, hardcoded-true
    // property (overridable only by UI test launch arguments). It has no effect
    // on macOS or tvOS. Automatically falls back to the AVPlayer pipeline for a
    // given video if the embed reports a fatal error (TOSPlayerStateStore.markFallback
    // — see TOSPlayerView.onFallback).

    // MARK: Schema version
    /// Persisted schema version. Starts at 1 for newly stored settings.
    /// Old JSON lacking this key decodes as 0, signalling a pre-migration store.
    /// Increment when a breaking schema change requires a migration step.
    public var settingsVersion: Int

    /// UserDefaults key storing the JSON-encoded AppSettings. Shared with
    /// background launch code (AppDelegate) that must read settings without a
    /// SettingsStore instance.
    public static let storageKey = "smarttube_app_settings"

    /// Decodes persisted settings (or returns defaults when absent/corrupt).
    public static func load(from defaults: UserDefaults = .standard) -> AppSettings {
        guard let data = defaults.data(forKey: storageKey),
            let decoded = try? JSONDecoder().decode(AppSettings.self, from: data)
        else { return AppSettings() }
        return decoded
    }

    // MARK: Types

    /// Persisted preset meaning "follow the device locale" for `searchRegion`.
    public static let systemSearchRegion = "system"

    /// Default `searchRegion`. Matches the pre-W12 hardcoded `hl=en`/`gl=US`
    /// InnerTube contexts exactly, so existing installs see no change.
    public static let defaultSearchRegion = "en-US"

    /// Curated `searchRegion` presets shown in Settings (≤12 by design):
    /// system locale first, then common `"<language>-<REGION>"` pairs.
    /// `"zh-Hans"` carries a script, not a region — its `gl` falls back to
    /// `"US"` in `InnerTubeClients.searchLocale(forSearchRegion:)`.
    public static let searchRegionPresets: [String] = [
        "system", "en-US", "nl-NL", "de-DE", "fr-FR", "es-ES",
        "pt-BR", "it-IT", "ja-JP", "ko-KR", "zh-Hans", "ru-RU",
    ]

    /// Canonical ordered list of selectable playback speeds — single source of truth.
    public static let availableSpeeds: [Double] = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]

    /// Canonical ordered list of selectable seek-interval values (seconds) — used by Stepper on iOS and Picker on tvOS.
    public static let availableSeekOptions: [Int] = [5, 10, 15, 20, 30, 45, 60]

    public static let availableGridColumnCounts: ClosedRange<Int> = 1...3

    /// `.system` keeps the `AccentColor` asset from the app bundle.
    public enum AccentColorChoice: String, Codable, CaseIterable, Sendable {
        case system, red, orange, yellow, green, mint, teal, blue, indigo, purple, pink
    }

    public enum VideoQuality: String, Codable, CaseIterable, Sendable {
        case auto = "auto"
        case q2160 = "2160p"
        case q1440 = "1440p"
        case q1080 = "1080p"
        case q720 = "720p"
        case q480 = "480p"
        case q360 = "360p"
        case q240 = "240p"
        case q144 = "144p"

        /// The maximum pixel height corresponding to this quality level.
        /// Returns `nil` for `.auto` (no cap).
        public var maxHeight: Int? {
            switch self {
            case .auto: return nil
            case .q144: return 144
            case .q240: return 240
            case .q360: return 360
            case .q480: return 480
            case .q720: return 720
            case .q1080: return 1080
            case .q1440: return 1440
            case .q2160: return 2160
            }
        }

        /// Returns the `VideoQuality` matching an exact pixel height, or `nil` if none matches.
        public static func from(height: Int) -> VideoQuality? {
            allCases.first { $0.maxHeight == height }
        }
    }

    public enum ThemeName: String, Codable, CaseIterable, Sendable {
        case system = "System"
        case dark = "Dark"
        case light = "Light"
        case oled = "OLED"
    }

    public enum RYDRatioStyle: String, Codable, CaseIterable, Sendable {
        case bar, pill, hidden
    }

    public enum GestureSensitivity: String, Codable, CaseIterable, Sendable {
        case tight, normal, loose
    }

    public enum GestureHUDStyle: String, Codable, CaseIterable, Sendable {
        case full, compact, off
    }

    public enum HapticsStrength: String, Codable, CaseIterable, Sendable {
        case off, light, medium, heavy
    }

    public enum QueueRepeatMode: String, Codable, CaseIterable, Sendable {
        case off, one, all
    }

    public enum UIDensity: String, Codable, CaseIterable, Sendable {
        case comfortable, compact
    }

    /// S2/W4: which feed content a focus mode hides in Home/Subscriptions feeds.
    ///
    /// Each mode is a simple predicate over existing `Video` flags; premieres
    /// have no dedicated flag on `Video` — the parser maps scheduled/upcoming
    /// premieres (upcoming-event data, `PREMIERE`/`SCHEDULED`/`UPCOMING`
    /// badges, "Premiering …" text) onto `isUpcoming`, which is the same
    /// signal the existing `hideVideoPremieres` toggle filters on.
    ///
    /// - `all`: identity — shows everything (focus filtering is a no-op).
    /// - `noShorts`: hides Shorts (`isShort`).
    /// - `noLive`: hides live streams and upcoming/scheduled premieres
    ///   (`isLive` or `isUpcoming`).
    /// - `calm`: hides Shorts, live/upcoming premieres, and videos already
    ///   watched at or past the caller's watched threshold (YouTube's
    ///   `watchProgress` signal via `Video.isWatched(threshold:)`; a missing
    ///   progress value is never treated as watched).
    public enum FeedFocusMode: String, Codable, CaseIterable, Sendable {
        case all
        case noShorts
        case noLive
        case calm

        /// `true` when this mode hides Shorts (used to skip Shorts paging).
        public var hidesShorts: Bool {
            self == .noShorts || self == .calm
        }

        /// Whether `video` survives this focus mode. `watchedThreshold` is
        /// only consulted by `.calm` (see `AppSettings.hideWatchedThreshold`).
        public func shouldShow(_ video: Video, watchedThreshold: Double) -> Bool {
            switch self {
            case .all:
                return true
            case .noShorts:
                return !video.isShort
            case .noLive:
                return !video.isLive && !video.isUpcoming
            case .calm:
                return !video.isShort && !video.isLive && !video.isUpcoming
                    && !video.isWatched(threshold: watchedThreshold)
            }
        }

        /// Removes videos this mode hides, preserving order. `.all` is identity.
        public func filter(_ videos: [Video], watchedThreshold: Double) -> [Video] {
            guard self != .all else { return videos }
            return videos.filter { shouldShow($0, watchedThreshold: watchedThreshold) }
        }
    }

    /// One row of the watch-page action bar after ordering/visibility is
    /// applied (YT-04). `.likeDislikeGroup` preserves today's combined
    /// like/dislike capsule when those two are adjacent in that order.
    public enum WatchPageActionRenderItem: Equatable, Sendable {
        case likeDislikeGroup
        case action(WatchPageAction)
    }

    public struct CaptionStylePreference: Codable, Equatable, Sendable {
        public var size: CaptionSize
        public var backgroundOpacity: Double
        public var highContrast: Bool

        public enum CaptionSize: String, Codable, CaseIterable, Sendable {
            case small, medium, large
        }

        public static let `default` = CaptionStylePreference()

        public init(
            size: CaptionSize = .medium,
            backgroundOpacity: Double = 0.78,
            highContrast: Bool = false
        ) {
            self.size = size
            self.backgroundOpacity = backgroundOpacity
            self.highContrast = highContrast
        }
    }

    /// All selectable speeds: canonical built-ins plus user-defined speeds (0.25...3.0).
    public var allAvailableSpeeds: [Double] {
        let extra = customPlaybackSpeeds.filter { $0 >= 0.25 && $0 <= 3.0 }
        return Array(Set(Self.availableSpeeds + extra)).sorted()
    }

    // MARK: Defaults

    // swiftlint:disable:next function_body_length
    public init() {
        preferredQuality = .auto
        playbackSpeed = 1.0
        channelPlaybackSpeeds = [:]
        autoplayEnabled = true
        subtitlesLanguage = nil
        backgroundPlaybackEnabled = false
        landscapeAlwaysPlay = false
        pipEnabled = true
        miniPlayerEnabled = true
        seekBackSeconds = 10
        seekForwardSeconds = 30
        controlsHideTimeout = 4
        videoGravityMode = .fit
        videoFitMode = .fit
        loopEnabled = false
        shuffleEnabled = false
        queueShuffleEnabled = false
        incognitoModeEnabled = false
        contentFiltersEnabled = false
        blockedKeywords = []
        hideShortsRow = false
        hidePlayerTopControls = false
        hideSponsorToasts = false
        rydShowExactCounts = false
        rydShowPercentage = true
        rydRatioStyle = .bar
        gestureSensitivity = .normal
        gestureEdgeZoneFraction = 0.2
        doubleTapSeekEnabled = true
        doubleTapSeekZoneFraction = 0.33
        holdForSpeedEnabled = true
        holdForSpeedRate = 2.0
        gestureHUDStyle = .full
        hapticsStrength = .medium
        customPlaybackSpeeds = []
        rememberQualityPerChannel = false
        channelPreferredQualities = [:]
        captionStyle = .default
        queueRepeatMode = .off
        sleepTimerFadeOutEnabled = true
        defaultSection = BrowseSection.SectionType.home.rawValue
        compactThumbnails = false
        highResThumbnails = true
        hideWatchedVideos = false
        hideMostRelevantSection = false
        hideWatchedThreshold = 0.9
        disableLiquidGlass = false
        // TufeinTube: analytics/crash reporting standaard uit, zodat de app zonder Firebase-plist start.
        disableAnalytics = true
        settingsPINHash = nil
        appIconName = nil
        hideShorts = false
        hideLiveShorts = false
        hideVideoPremieres = false
        feedFocusMode = .all
        showContinueWatchingShelf = true
        perDeviceRecommendationsEnabled = true
        searchRegion = Self.defaultSearchRegion
        themeName = .dark
        accentColor = .system
        gridColumnsPortrait = 1
        gridColumnsLandscape = 2
        enabledSections = BrowseSection.defaultSections.map(\.type)
        watchPageShowActions = true
        watchPageActionOrder = WatchPageAction.defaultOrder
        watchPageHiddenActions = []
        watchPageShowChapters = true
        watchPageShowComments = true
        watchPageShowRelated = true
        watchPageShowSponsorInfo = true
        watchPageShowDescription = true
        hapticsEnabled = true
        returnYouTubeDislikeEnabled = true
        channelNotificationsEnabled = false
        keepScreenOnEnabled = true
        hasCompletedOnboarding = false
        appLockEnabled = false
        useBiometricsForAppLock = true
        useBiometricsForSettingsLock = true
        safeModeEnabled = false
        density = .comfortable
        historyState = .enabled
        sponsorBlockEnabled = true
        // Default actions mirror Android's SponsorBlockData defaults:
        //   sponsor / selfPromo → auto-skip; interaction / intro / preview / musicOfftopic → show toast; others → nothing
        sponsorBlockActions = [
            .sponsor: .skip,
            .selfPromo: .skip,
            .interaction: .showToast,
            .intro: .showToast,
            .outro: .nothing,
            .preview: .showToast,
            .filler: .nothing,
            .musicOfftopic: .showToast,
            .poiHighlight: .nothing,
        ]
        sponsorBlockMinSegmentDuration = 0
        sponsorBlockExcludedChannels = [:]
        blockedChannels = [:]
        preferredAudioLanguage = nil
        preferredCaptionLanguage = nil
        transcriptLanguageCode = nil
        deArrowEnabled = false
        poTokenServiceURL = nil
        audioOnlyMode = false
        codecPreference = .auto
        preferH264 = false
        cellularQualityCap = .off
        downloadMaxConcurrentDownloads = Self.defaultDownloadMaxConcurrentDownloads
        iCloudSyncEnabled = false
        #if os(macOS)
        useTOSPlayerOnMac = true
        #else
        useTOSPlayerOnMac = false
        #endif
        settingsVersion = 2
    }
}

/// W13 top-level spelling of `AppSettings.VideoFitMode` (itself an alias of
/// `AppSettings.VideoGravityMode` — see `videoFitMode` in `AppSettings`).
/// Both spellings denote the same enum and the same persisted preference.
public typealias VideoFitMode = AppSettings.VideoFitMode

// MARK: - Feed focus mode change notification

extension Notification.Name {
    /// Posted on `NotificationCenter.default` by the Interface settings
    /// Focus Mode picker after `SettingsStore` has persisted the new value,
    /// so an open Home/Subscriptions feed can reload under the new mode
    /// without the settings UI reaching into view-model instances.
    /// userInfo key: "feedFocusMode" (`AppSettings.FeedFocusMode.rawValue`).
    public static let feedFocusModeDidChange = Notification.Name("com.smarttube.feedFocusModeDidChange")

    /// Posted on `NotificationCenter.default` by the General settings
    /// Search Region & Language picker after `SettingsStore` has persisted
    /// the new value (same pattern as `feedFocusModeDidChange`). No view
    /// model observes it yet — it is the seam a future reload trigger can
    /// subscribe to; until then the new region applies passively to the
    /// next search/browse request. userInfo key: "searchRegion" (the
    /// persisted `searchRegion` string).
    public static let searchRegionDidChange = Notification.Name("com.smarttube.searchRegionDidChange")
}

// MARK: - Forward-compatible Codable

// The synthesized init(from:) requires ALL non-Optional properties to be present in the
// stored JSON. If any property is added, renamed, or type-changed in a new app version,
// the decode throws and SettingsStore silently resets all settings to defaults (bug #181).
//
// This custom init(from:) uses decodeIfPresent with per-field defaults so that:
//  - New fields get their default value when absent from old JSON (forward compatibility).
//  - Renamed/type-changed fields fall back to defaults rather than wiping everything.
//  - settingsVersion = 0 in old JSON signals a pre-migration store for future use.

private extension KeyedDecodingContainer {
    /// Decodes T if the key exists and the value is the right type; returns `defaultValue`
    /// for absent keys, null values, or type mismatches — never throws.
    func safeDecode<T: Decodable>(_ type: T.Type, forKey key: Key, default defaultValue: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? defaultValue
    }
}

extension AppSettings {
    // Explicit CodingKeys keep JSON key names stable even if Swift property names change.
    enum CodingKeys: String, CodingKey {
        case settingsVersion
        case preferredQuality
        case playbackSpeed
        case channelPlaybackSpeeds
        case autoplayEnabled
        case subtitlesLanguage
        case backgroundPlaybackEnabled
        case landscapeAlwaysPlay
        case pipEnabled
        case miniPlayerEnabled
        case seekBackSeconds
        case seekForwardSeconds
        case controlsHideTimeout
        case videoGravityMode
        case videoFitMode
        case loopEnabled
        case shuffleEnabled
        case queueShuffleEnabled
        case incognitoModeEnabled
        case contentFiltersEnabled
        case blockedKeywords
        case hideShortsRow
        case hidePlayerTopControls
        case hideSponsorToasts
        case rydShowExactCounts
        case rydShowPercentage
        case rydRatioStyle
        case gestureSensitivity
        case gestureEdgeZoneFraction
        case doubleTapSeekEnabled
        case doubleTapSeekZoneFraction
        case holdForSpeedEnabled
        case holdForSpeedRate
        case gestureHUDStyle
        case hapticsStrength
        case customPlaybackSpeeds
        case rememberQualityPerChannel
        case channelPreferredQualities
        case captionStyle
        case queueRepeatMode
        case sleepTimerFadeOutEnabled
        case defaultSection
        case compactThumbnails
        case highResThumbnails
        case hideWatchedVideos
        case hideMostRelevantSection
        case hideWatchedThreshold
        case disableLiquidGlass
        case disableAnalytics
        case settingsPINHash
        case appIconName
        case hideShorts
        case hideLiveShorts
        case hideVideoPremieres
        case feedFocusMode
        case showContinueWatchingShelf
        case perDeviceRecommendationsEnabled
        case searchRegion
        case themeName
        case accentColor
        case gridColumnsPortrait
        case gridColumnsLandscape
        case enabledSections
        case watchPageShowActions
        case watchPageActionOrder
        case watchPageHiddenActions
        case watchPageShowChapters
        case watchPageShowComments
        case watchPageShowRelated
        case watchPageShowSponsorInfo
        case watchPageShowDescription
        case hapticsEnabled
        case returnYouTubeDislikeEnabled
        case channelNotificationsEnabled
        case keepScreenOnEnabled
        case hasCompletedOnboarding
        case appLockEnabled
        case useBiometricsForAppLock
        case useBiometricsForSettingsLock
        case safeModeEnabled
        case density
        case historyState
        case sponsorBlockEnabled
        case sponsorBlockActions
        case sponsorBlockMinSegmentDuration
        case sponsorBlockExcludedChannels
        case blockedChannels
        case preferredAudioLanguage
        case preferredCaptionLanguage
        case transcriptLanguageCode
        case deArrowEnabled
        case poTokenServiceURL
        case audioOnlyMode
        case preferH264
        case codecPreference
        case cellularQualityCap
        case downloadMaxConcurrentDownloads
        case iCloudSyncEnabled
        case useTOSPlayerOnMac
    }

    // swiftlint:disable:next function_body_length
    public init(from decoder: Decoder) throws {
        let d = AppSettings()  // defaults for any missing/mismatched field
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = c.safeDecode(Int.self, forKey: .settingsVersion, default: 0)
        settingsVersion = 2
        preferredQuality = c.safeDecode(VideoQuality.self, forKey: .preferredQuality, default: d.preferredQuality)
        playbackSpeed = c.safeDecode(Double.self, forKey: .playbackSpeed, default: d.playbackSpeed)
        channelPlaybackSpeeds = c.safeDecode(
            [String: Double].self, forKey: .channelPlaybackSpeeds, default: d.channelPlaybackSpeeds)
        autoplayEnabled = c.safeDecode(Bool.self, forKey: .autoplayEnabled, default: d.autoplayEnabled)
        subtitlesLanguage = c.safeDecode(String?.self, forKey: .subtitlesLanguage, default: d.subtitlesLanguage)
        backgroundPlaybackEnabled = c.safeDecode(
            Bool.self, forKey: .backgroundPlaybackEnabled, default: d.backgroundPlaybackEnabled)
        landscapeAlwaysPlay = c.safeDecode(Bool.self, forKey: .landscapeAlwaysPlay, default: d.landscapeAlwaysPlay)
        pipEnabled = c.safeDecode(Bool.self, forKey: .pipEnabled, default: d.pipEnabled)
        miniPlayerEnabled = c.safeDecode(Bool.self, forKey: .miniPlayerEnabled, default: d.miniPlayerEnabled)
        seekBackSeconds = c.safeDecode(Int.self, forKey: .seekBackSeconds, default: d.seekBackSeconds)
        seekForwardSeconds = c.safeDecode(Int.self, forKey: .seekForwardSeconds, default: d.seekForwardSeconds)
        controlsHideTimeout = c.safeDecode(Int.self, forKey: .controlsHideTimeout, default: d.controlsHideTimeout)
        // W13: one resolved Video Fit value feeds both synced properties
        // (property observers don't run during init, so assign both here).
        // An explicit `videoFitMode` key wins; legacy payloads carrying only
        // `videoGravityMode` resolve from it; absent both, default `.fit`.
        let gravityMode = c.safeDecode(
            VideoGravityMode.self, forKey: .videoGravityMode, default: d.videoGravityMode)
        let resolvedVideoFitMode =
            c.contains(.videoFitMode)
            ? c.safeDecode(VideoFitMode.self, forKey: .videoFitMode, default: gravityMode)
            : gravityMode
        videoGravityMode = resolvedVideoFitMode
        videoFitMode = resolvedVideoFitMode
        loopEnabled = c.safeDecode(Bool.self, forKey: .loopEnabled, default: d.loopEnabled)
        shuffleEnabled = c.safeDecode(Bool.self, forKey: .shuffleEnabled, default: d.shuffleEnabled)
        queueShuffleEnabled = c.safeDecode(Bool.self, forKey: .queueShuffleEnabled, default: d.queueShuffleEnabled)
        incognitoModeEnabled = c.safeDecode(
            Bool.self, forKey: .incognitoModeEnabled, default: d.incognitoModeEnabled)
        contentFiltersEnabled = c.safeDecode(
            Bool.self, forKey: .contentFiltersEnabled, default: d.contentFiltersEnabled)
        blockedKeywords = c.safeDecode([String].self, forKey: .blockedKeywords, default: d.blockedKeywords)
        hideShortsRow = c.safeDecode(Bool.self, forKey: .hideShortsRow, default: d.hideShortsRow)
        hidePlayerTopControls = c.safeDecode(
            Bool.self, forKey: .hidePlayerTopControls, default: d.hidePlayerTopControls)
        hideSponsorToasts = c.safeDecode(Bool.self, forKey: .hideSponsorToasts, default: d.hideSponsorToasts)
        rydShowExactCounts = c.safeDecode(
            Bool.self, forKey: .rydShowExactCounts, default: d.rydShowExactCounts)
        rydShowPercentage = c.safeDecode(
            Bool.self, forKey: .rydShowPercentage, default: d.rydShowPercentage)
        rydRatioStyle = c.safeDecode(RYDRatioStyle.self, forKey: .rydRatioStyle, default: d.rydRatioStyle)
        gestureSensitivity = c.safeDecode(
            GestureSensitivity.self, forKey: .gestureSensitivity, default: d.gestureSensitivity)
        gestureEdgeZoneFraction = c.safeDecode(
            Double.self, forKey: .gestureEdgeZoneFraction, default: d.gestureEdgeZoneFraction)
        doubleTapSeekEnabled = c.safeDecode(
            Bool.self, forKey: .doubleTapSeekEnabled, default: d.doubleTapSeekEnabled)
        doubleTapSeekZoneFraction = c.safeDecode(
            Double.self, forKey: .doubleTapSeekZoneFraction, default: d.doubleTapSeekZoneFraction)
        holdForSpeedEnabled = c.safeDecode(
            Bool.self, forKey: .holdForSpeedEnabled, default: d.holdForSpeedEnabled)
        holdForSpeedRate = c.safeDecode(
            Double.self, forKey: .holdForSpeedRate, default: d.holdForSpeedRate)
        gestureHUDStyle = c.safeDecode(
            GestureHUDStyle.self, forKey: .gestureHUDStyle, default: d.gestureHUDStyle)
        hapticsStrength = c.safeDecode(
            HapticsStrength.self, forKey: .hapticsStrength, default: d.hapticsStrength)
        customPlaybackSpeeds = c.safeDecode(
            [Double].self, forKey: .customPlaybackSpeeds, default: d.customPlaybackSpeeds)
        rememberQualityPerChannel = c.safeDecode(
            Bool.self, forKey: .rememberQualityPerChannel, default: d.rememberQualityPerChannel)
        channelPreferredQualities = c.safeDecode(
            [String: String].self, forKey: .channelPreferredQualities, default: d.channelPreferredQualities)
        captionStyle = c.safeDecode(
            CaptionStylePreference.self, forKey: .captionStyle, default: d.captionStyle)
        queueRepeatMode = c.safeDecode(
            QueueRepeatMode.self, forKey: .queueRepeatMode, default: d.queueRepeatMode)
        sleepTimerFadeOutEnabled = c.safeDecode(
            Bool.self, forKey: .sleepTimerFadeOutEnabled, default: d.sleepTimerFadeOutEnabled)
        defaultSection = c.safeDecode(String.self, forKey: .defaultSection, default: d.defaultSection)
        compactThumbnails = c.safeDecode(Bool.self, forKey: .compactThumbnails, default: d.compactThumbnails)
        highResThumbnails = c.safeDecode(Bool.self, forKey: .highResThumbnails, default: d.highResThumbnails)
        hideWatchedVideos = c.safeDecode(Bool.self, forKey: .hideWatchedVideos, default: d.hideWatchedVideos)
        hideMostRelevantSection = c.safeDecode(
            Bool.self, forKey: .hideMostRelevantSection, default: d.hideMostRelevantSection)
        hideWatchedThreshold = c.safeDecode(
            Double.self, forKey: .hideWatchedThreshold, default: d.hideWatchedThreshold)
        disableLiquidGlass = c.safeDecode(Bool.self, forKey: .disableLiquidGlass, default: d.disableLiquidGlass)
        disableAnalytics = c.safeDecode(Bool.self, forKey: .disableAnalytics, default: d.disableAnalytics)
        settingsPINHash = c.safeDecode(String?.self, forKey: .settingsPINHash, default: d.settingsPINHash)
        appIconName = c.safeDecode(String?.self, forKey: .appIconName, default: d.appIconName)
        hideShorts = c.safeDecode(Bool.self, forKey: .hideShorts, default: d.hideShorts)
        hideLiveShorts = c.safeDecode(Bool.self, forKey: .hideLiveShorts, default: d.hideLiveShorts)
        hideVideoPremieres = c.safeDecode(Bool.self, forKey: .hideVideoPremieres, default: d.hideVideoPremieres)
        feedFocusMode = c.safeDecode(FeedFocusMode.self, forKey: .feedFocusMode, default: d.feedFocusMode)
        showContinueWatchingShelf = c.safeDecode(
            Bool.self, forKey: .showContinueWatchingShelf, default: d.showContinueWatchingShelf)
        perDeviceRecommendationsEnabled = c.safeDecode(
            Bool.self, forKey: .perDeviceRecommendationsEnabled, default: d.perDeviceRecommendationsEnabled)
        searchRegion = c.safeDecode(String.self, forKey: .searchRegion, default: d.searchRegion)
        themeName = c.safeDecode(ThemeName.self, forKey: .themeName, default: d.themeName)
        accentColor = c.safeDecode(AccentColorChoice.self, forKey: .accentColor, default: d.accentColor)
        let columns = Self.availableGridColumnCounts
        let rawPortrait = min(
            max(
                c.safeDecode(Int.self, forKey: .gridColumnsPortrait, default: d.gridColumnsPortrait), columns.lowerBound
            ),
            columns.upperBound)
        let rawLandscape = min(
            max(
                c.safeDecode(Int.self, forKey: .gridColumnsLandscape, default: d.gridColumnsLandscape),
                columns.lowerBound),
            columns.upperBound)
        // Migrate legacy v1 SmartTube 2-column cramped phone grid to 1-column YouTube layout
        if decodedVersion < 2 && rawPortrait == 2 {
            gridColumnsPortrait = 1
            gridColumnsLandscape = 2
            highResThumbnails = true
        } else {
            gridColumnsPortrait = rawPortrait
            gridColumnsLandscape = rawLandscape
        }
        enabledSections = c.safeDecode(
            [BrowseSection.SectionType].self, forKey: .enabledSections, default: d.enabledSections)
        watchPageShowActions = c.safeDecode(
            Bool.self, forKey: .watchPageShowActions, default: d.watchPageShowActions)
        // YT-04: absent/legacy data gets today's order; partial/duplicated
        // persisted orders are normalized into a full permutation.
        watchPageActionOrder = WatchPageAction.normalizedOrder(
            c.safeDecode(
                [WatchPageAction].self, forKey: .watchPageActionOrder, default: d.watchPageActionOrder))
        watchPageHiddenActions = WatchPageAction.deduplicated(
            c.safeDecode(
                [WatchPageAction].self, forKey: .watchPageHiddenActions, default: d.watchPageHiddenActions))
        watchPageShowChapters = c.safeDecode(
            Bool.self, forKey: .watchPageShowChapters, default: d.watchPageShowChapters)
        watchPageShowComments = c.safeDecode(
            Bool.self, forKey: .watchPageShowComments, default: d.watchPageShowComments)
        watchPageShowRelated = c.safeDecode(
            Bool.self, forKey: .watchPageShowRelated, default: d.watchPageShowRelated)
        watchPageShowSponsorInfo = c.safeDecode(
            Bool.self, forKey: .watchPageShowSponsorInfo, default: d.watchPageShowSponsorInfo)
        watchPageShowDescription = c.safeDecode(
            Bool.self, forKey: .watchPageShowDescription, default: d.watchPageShowDescription)
        hapticsEnabled = c.safeDecode(Bool.self, forKey: .hapticsEnabled, default: d.hapticsEnabled)
        returnYouTubeDislikeEnabled = c.safeDecode(
            Bool.self, forKey: .returnYouTubeDislikeEnabled, default: d.returnYouTubeDislikeEnabled)
        channelNotificationsEnabled = c.safeDecode(
            Bool.self, forKey: .channelNotificationsEnabled, default: d.channelNotificationsEnabled)
        keepScreenOnEnabled = c.safeDecode(
            Bool.self, forKey: .keepScreenOnEnabled, default: d.keepScreenOnEnabled)
        hasCompletedOnboarding = c.safeDecode(
            Bool.self, forKey: .hasCompletedOnboarding, default: d.hasCompletedOnboarding)
        appLockEnabled = c.safeDecode(Bool.self, forKey: .appLockEnabled, default: d.appLockEnabled)
        useBiometricsForAppLock = c.safeDecode(
            Bool.self, forKey: .useBiometricsForAppLock, default: d.useBiometricsForAppLock)
        useBiometricsForSettingsLock = c.safeDecode(
            Bool.self, forKey: .useBiometricsForSettingsLock, default: d.useBiometricsForSettingsLock)
        safeModeEnabled = c.safeDecode(Bool.self, forKey: .safeModeEnabled, default: d.safeModeEnabled)
        density = c.safeDecode(UIDensity.self, forKey: .density, default: d.density)
        historyState = c.safeDecode(HistoryState.self, forKey: .historyState, default: d.historyState)
        sponsorBlockEnabled = c.safeDecode(Bool.self, forKey: .sponsorBlockEnabled, default: d.sponsorBlockEnabled)
        sponsorBlockActions = c.safeDecode(
            [SponsorSegment.Category: SponsorBlockAction].self, forKey: .sponsorBlockActions,
            default: d.sponsorBlockActions)
        sponsorBlockMinSegmentDuration = c.safeDecode(
            Double.self, forKey: .sponsorBlockMinSegmentDuration, default: d.sponsorBlockMinSegmentDuration)
        sponsorBlockExcludedChannels = c.safeDecode(
            [String: String].self, forKey: .sponsorBlockExcludedChannels, default: d.sponsorBlockExcludedChannels)
        blockedChannels = c.safeDecode([String: String].self, forKey: .blockedChannels, default: d.blockedChannels)
        preferredAudioLanguage = c.safeDecode(
            String?.self, forKey: .preferredAudioLanguage, default: d.preferredAudioLanguage)
        preferredCaptionLanguage = c.safeDecode(
            String?.self, forKey: .preferredCaptionLanguage, default: d.preferredCaptionLanguage)
        transcriptLanguageCode = Self.normalizedTranscriptLanguageCode(
            c.safeDecode(String?.self, forKey: .transcriptLanguageCode, default: d.transcriptLanguageCode))
        deArrowEnabled = c.safeDecode(Bool.self, forKey: .deArrowEnabled, default: d.deArrowEnabled)
        poTokenServiceURL = c.safeDecode(URL?.self, forKey: .poTokenServiceURL, default: d.poTokenServiceURL)
        audioOnlyMode = c.safeDecode(Bool.self, forKey: .audioOnlyMode, default: d.audioOnlyMode)
        // V5 codec migration: an explicit `codecPreference` key wins; legacy
        // payloads carrying only the `preferH264` Bool resolve from it
        // (true → .h264, false/absent → .auto). A present-but-invalid
        // `codecPreference` falls back to the legacy-derived value, matching
        // the `videoFitMode`/`videoGravityMode` resolution above.
        let legacyPreferH264 = c.safeDecode(Bool.self, forKey: .preferH264, default: d.preferH264)
        let legacyCodecPreference = CodecPreference(preferH264: legacyPreferH264)
        if c.contains(.codecPreference) {
            codecPreference = c.safeDecode(
                CodecPreference.self, forKey: .codecPreference, default: legacyCodecPreference)
        } else {
            codecPreference = legacyCodecPreference
        }
        // Property observers don't run during init — assign the synced
        // legacy Bool explicitly (see `codecPreference` sync note).
        preferH264 = codecPreference == .h264
        cellularQualityCap = c.safeDecode(
            CellularQualityCap.self, forKey: .cellularQualityCap, default: d.cellularQualityCap)
        downloadMaxConcurrentDownloads = Self.clampedDownloadMaxConcurrentDownloads(
            c.safeDecode(
                Int.self, forKey: .downloadMaxConcurrentDownloads,
                default: d.downloadMaxConcurrentDownloads))
        iCloudSyncEnabled = c.safeDecode(Bool.self, forKey: .iCloudSyncEnabled, default: d.iCloudSyncEnabled)
        useTOSPlayerOnMac = c.safeDecode(Bool.self, forKey: .useTOSPlayerOnMac, default: d.useTOSPlayerOnMac)
    }
}
