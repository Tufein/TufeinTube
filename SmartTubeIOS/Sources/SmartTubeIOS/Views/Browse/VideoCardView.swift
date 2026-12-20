import SmartTubeIOSCore
import SwiftUI
import os

private let focusLog = Logger(subsystem: appSubsystem, category: "focus")

// MARK: - Notification names

extension Notification.Name {
    /// Posted when the user selects "Open Channel" from a video's context menu.
    /// userInfo keys: "channelId", "channelTitle"
    static let openChannel = Notification.Name("com.smarttube.openChannel")
    /// Posted when a feature requests navigation to the Search tab (e.g. empty-state CTA).
    static let navigateToSearch = Notification.Name("com.smarttube.navigateToSearch")
    // hideVideoFromFeed and hideChannelFromFeed are defined in SmartTubeIOSCore/FeedFeedbackNotifications.swift
}

/// Which field of the local DeArrow editor (below) was invoked from the card
/// menu — it only seeds initial focus; the sheet edits both fields.
private enum DeArrowLocalOverrideEditorMode: String, Identifiable {
    case title
    case thumbnail

    var id: String { rawValue }
}

// MARK: - Pointer hover polish (UX-07)

extension View {
    /// Pointer hover highlight for iPad mouse/trackpad use. `.highlight` only
    /// responds to pointer input, so touch (iPhone) is unaffected and no
    /// layout shifts occur; compiled out on tvOS/macOS, where D-pad focus
    /// scaling and native button hover must stay untouched.
    @ViewBuilder
    func pointerHoverHighlight() -> some View {
        #if os(iOS)
        hoverEffect(.highlight)
        #else
        self
        #endif
    }
}

// MARK: - VideoCardView
//
// A card showing a video thumbnail, title, channel and metadata.
// Adapts its layout for list (compact) and grid (default) modes.

public struct VideoCardView: View {
    public let video: Video
    public var compact: Bool = false
    /// When set, this is the `playlistId` of the list the user is currently browsing.
    /// Pass `"WL"` when inside the Watch Later playlist so the context menu shows
    /// "Remove from Watch Later" instead of "Save to Watch Later".
    public var currentPlaylistId: String? = nil
    /// Called when the user taps/selects the card on tvOS (via `.onTapGesture`).
    /// iOS call sites continue using their own tap handlers; this is only invoked
    /// from the `#else` (tvOS) modifier block below.
    public var onSelect: (() -> Void)? = nil
    /// Playlist reorder actions shown in the card menu when set (PlaylistView passes
    /// these only for editable playlists and stops at the list boundaries).
    public var onMoveUp: (() -> Void)? = nil
    public var onMoveDown: (() -> Void)? = nil
    /// When set (Library > History), adds a destructive "Remove from History"
    /// action to the card's context menu.
    public var onRemoveFromHistory: (() -> Void)? = nil

    @Environment(AuthService.self) private var authService
    @Environment(SettingsStore.self) private var store
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Large decorative placeholder glyph: no Typography role at this size,
    // so it stays @ScaledMetric (Dynamic Type-scaled, look unchanged).
    @ScaledMetric(relativeTo: .largeTitle) private var systemPlaylistIconSize: CGFloat = 36
    #if os(iOS)
    @Environment(PlayerRouter.self) private var playerRouter
    #endif
    @State private var localProgress: Double?
    /// Cached local DeArrow override + its resolved title/thumbnail, refreshed
    /// in `refreshLocalOverrideCache()` on appear and whenever the observable
    /// store changes for this video — so card rendering never touches
    /// UserDefaults and only re-resolves when the override actually changes.
    @State private var localOverride: DeArrowLocalOverride?
    @State private var resolvedLocalTitle: String?
    @State private var resolvedLocalThumbnailURL: URL?
    @State private var deArrowEditorMode: DeArrowLocalOverrideEditorMode?
    @State private var watchLaterAlert: DownloadAlertItem?
    @State private var playlistPickerMode: PlaylistPickerSheet.Mode?
    /// Index into `video.thumbnailFallbackURLs`. -1 = use primary `thumbnailURL`.
    @State private var thumbnailFallbackIndex: Int = -1
    #if !os(tvOS)
    #if ENABLE_DOWNLOADS
    @Environment(VideoDownloadService.self) private var downloadService
    @State private var showDownloadFormatPicker = false
    #endif
    #endif
    #if os(tvOS)
    @FocusState private var isFocused: Bool
    #endif

    private var effectiveProgress: Double? {
        localProgress ?? video.watchProgress
    }

    /// #125: falls back to `video.playlistId` when the caller doesn't explicitly pass
    /// `currentPlaylistId` (e.g. the "Watch Later" home tab, which renders through the
    /// generic BrowseView grid that has no per-card playlist context of its own) — lets
    /// Remove/Move-to-Playlist actions work there too, not just from PlaylistView.
    private var effectivePlaylistId: String? {
        currentPlaylistId ?? video.playlistId
    }

    /// Live store value for this video, read in the view builder so
    /// `.onChange(of:)` below re-runs the cache refresh when any card (or the
    /// editor sheet) saves/removes this video's local override.
    private var liveLocalOverride: DeArrowLocalOverride? {
        DeArrowLocalOverrideStore.shared.override(for: video.id)
    }

    /// Re-resolves the cached local title/thumbnail strings from the store via
    /// the pure `DeArrowPresentation` helpers. `resetThumbnailFallback` rewinds
    /// the thumbnail fallback chain so a newly saved/removed override URL is
    /// tried from the primary slot instead of a stale fallback index.
    private func refreshLocalOverrideCache(resetThumbnailFallback: Bool = false) {
        let current = DeArrowLocalOverrideStore.shared.override(for: video.id)
        localOverride = current
        resolvedLocalTitle = DeArrowPresentation.localTitle(from: current)
        resolvedLocalThumbnailURL = DeArrowPresentation.thumbnailURL(override: current)
        if resetThumbnailFallback {
            thumbnailFallbackIndex = -1
        }
    }

    public init(
        video: Video, compact: Bool = false, currentPlaylistId: String? = nil, onSelect: (() -> Void)? = nil,
        onMoveUp: (() -> Void)? = nil, onMoveDown: (() -> Void)? = nil,
        onRemoveFromHistory: (() -> Void)? = nil
    ) {
        self.video = video
        self.compact = compact
        self.currentPlaylistId = currentPlaylistId
        self.onSelect = onSelect
        self.onMoveUp = onMoveUp
        self.onMoveDown = onMoveDown
        self.onRemoveFromHistory = onRemoveFromHistory
    }

    // MARK: - Shared card content (tasks + context menu)
    // Extracted so the tvOS body can wrap it in a Button (which handles the
    // Select button press natively) while iOS continues using the bare view.

    private var cardContent: some View {
        Group {
            if compact {
                compactLayout
            } else {
                gridLayout
            }
        }
        .task {
            localProgress = await VideoStateStore.shared.state(for: video.id)?.watchedFraction
        }
        .onAppear {
            refreshLocalOverrideCache()
        }
        .onChange(of: liveLocalOverride) { _, _ in
            refreshLocalOverrideCache(resetThumbnailFallback: true)
        }
        .task(id: video.id) {
            #if os(iOS)
            // Debounced lightweight TOS warm-up: only cards that stay on screen
            // for ~0.7s (user dwelling on a title, not fast scrolling) enqueue a
            // nextInfo+SponsorBlock prefetch, so opening the video is a cache
            // hit instead of a cold fetch. Task cancellation on scroll-away
            // drops transient cards before they ever hit the network. The full
            // five-fetch prefetch stays off on iOS (scroll perf); macOS/tvOS
            // (AVPlayer) still need it below.
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            await VideoPreloadCache.shared.prefetch(
                videoId: video.id,
                sponsorCategories: store.settings.activeSponsorCategories,
                authToken: authService.accessToken,
                priority: .visible,
                includePlayerInfo: false,
                includeDeArrow: store.settings.deArrowEnabled
            )
            #else
            await VideoPreloadCache.shared.prefetch(
                videoId: video.id,
                sponsorCategories: store.settings.activeSponsorCategories,
                authToken: authService.accessToken,
                priority: .visible
            )
            // Pre-warm BotGuardWebViewRunner when cards scroll into view so the
            // WKWebView youtube.com context is ready before the user taps. Only
            // runs once — isReady short-circuits all subsequent calls (~0ms).
            // fix16: Await BotGuard BEFORE preWarm so its SOCS cookie is in the shared
            // .default() WKWebView data store before extractHLSURL creates its WKWebView.
            // Without this, uN7uKLsGRWw (rqh=1) hits a GDPR redirect on a cold data store
            // and times out at 40 s. With the SOCS cookie already set, extraction is ~2 s.
            // BotGuard.prepare() is idempotent (no-op if already ready, or coalescences with
            // an ongoing task), so all card tasks joining the same prepare() call pay ≤8 s
            // total — not per-card.
            #if canImport(WebKit)
            await BotGuardWebViewRunner.shared.prepare()
            // iOS uses TOS player (WKWebView embed) by default — HLS URLs are never
            // consumed there, so pre-warming the HLS extractor is pure waste and the
            // primary source of the SlowLoad NON_FATAL (4497ms per card on scroll).
            // Mac/tvOS still use AVPlayer and need the pre-warm.
            #if !os(iOS)
            if !video.isShort
                && YouTubeWebViewHLSExtractor.activePreWarmLoops < YouTubeWebViewHLSExtractor.maxPreWarmLoops
            {
                YouTubeWebViewHLSExtractor.activePreWarmLoops += 1
                defer { YouTubeWebViewHLSExtractor.activePreWarmLoops -= 1 }
                let videoId = video.id
                outer: while !Task.isCancelled {
                    if await VideoPreloadCache.shared.cachedWKHLSURL(for: videoId) == nil {
                        await YouTubeWebViewHLSExtractor.preWarm(videoId: videoId)
                    }
                    let hasCachedURL = await VideoPreloadCache.shared.cachedWKHLSURL(for: videoId) != nil
                    let hasCachedPot = await VideoPreloadCache.shared.cachedPoToken(for: videoId) != nil
                    if hasCachedURL && !hasCachedPot && !YouTubeWebViewHLSExtractor.isPreWarming {
                        YouTubeWebViewHLSExtractor.isPreWarming = true
                        if let freshURL = await YouTubeWebViewHLSExtractor.shared.serialExtract(videoId: videoId) {
                            let freshPot = YouTubeWebViewHLSExtractor.shared.extractedPoToken
                            await VideoPreloadCache.shared.store(
                                wkHLSManifestURL: freshURL, for: videoId, isPreWarm: true)
                            if let pot = freshPot {
                                await VideoPreloadCache.shared.store(wkHLSPoToken: pot, for: videoId)
                            }
                        }
                        YouTubeWebViewHLSExtractor.isPreWarming = false
                    }
                    CFNotificationCenterPostNotification(
                        CFNotificationCenterGetDarwinNotifyCenter(),
                        CFNotificationName("com.void.smarttube.player.prewarm.done.\(videoId)" as CFString),
                        nil, nil, true
                    )
                    do {
                        try await Task.sleep(nanoseconds: 30_000_000_000)
                    } catch {
                        break outer
                    }
                    let stillCached = await VideoPreloadCache.shared.cachedWKHLSURL(for: videoId) != nil
                    if stillCached { break outer }
                }
            }
            #endif
            #endif
            #endif
        }
        .contextMenu {
            cardMenuItems
        } preview: {
            Group {
                if compact {
                    compactLayout
                } else {
                    gridLayout
                }
            }
            .padding(12)
            .frame(width: 300)
            .background(.background)
        }
    }

    // MARK: - Body

    public var body: some View {
        #if os(tvOS)
        // Modifier order is critical on tvOS:
        //
        //   cardContent  (contains .contextMenu — handles long press)
        //       .focusable()          — registers view with focus engine (D-pad navigation)
        //       .onTapGesture { }     — fires on Select press (outermost → receives event first)
        //       .focused($isFocused)  — tracks focus state (does not consume events)
        //
        // Why this order works:
        // • .onTapGesture outermost → Select button press fires the action.
        //   (.focusable() outermost broke Select because the focus engine intercepted
        //    the primary-action event before the inner tap gesture could see it.)
        // • .contextMenu innermost, co-located in the same modifier chain as
        //   .onTapGesture → SwiftUI's gesture arbiter can cancel the pending tap
        //   recogniser when it detects a long press, so long press shows the menu
        //   without also playing the video.
        // • .focusable() between contextMenu and onTapGesture keeps the view in the
        //   focus engine so D-pad UP/DOWN can reach it.
        cardContent
            .focusable()
            .onTapGesture { onSelect?() }
            .focused($isFocused)
            .onChange(of: isFocused) { _, newValue in
                focusLog.info("[VideoCard] isFocused=\(newValue) id=\(self.video.id)")
                #if canImport(WebKit)
                if newValue, !video.isShort {
                    let videoId = video.id
                    Task(priority: .background) {
                        await YouTubeWebViewHLSExtractor.preWarm(videoId: videoId)
                    }
                }
                #endif
            }
            .shadow(
                color: isFocused ? DesignTokens.Overlay.onMediaText(opacity: 0.9) : .clear, radius: 18, x: 0, y: 0
            )
            .scaleEffect(
                DesignTokens.Motion.shouldAnimate(reduceMotion: reduceMotion) && isFocused ? 1.08 : 1.0
            )
            .zIndex(isFocused ? 1 : 0)
            .animation(
                DesignTokens.Motion.animation(reduceMotion: reduceMotion, DesignTokens.Motion.focus),
                value: isFocused
            )
            .alert(item: $watchLaterAlert) { item in
                Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("OK")))
            }
            .sheet(item: $playlistPickerMode) { mode in
                PlaylistPickerSheet(
                    mode: mode, video: video, sourcePlaylistId: effectivePlaylistId, api: api,
                    onFinished: handlePlaylistPickerResult
                )
            }
            .sheet(item: $deArrowEditorMode) { mode in
                DeArrowLocalOverrideEditorView(
                    video: video, mode: mode, existing: localOverride
                ) {
                    refreshLocalOverrideCache(resetThumbnailFallback: true)
                }
            }
        #else
        cardContent
            .pointerHoverHighlight()
            .alert(item: $watchLaterAlert) { item in
                Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("OK")))
            }
            .sheet(item: $playlistPickerMode) { mode in
                PlaylistPickerSheet(
                    mode: mode, video: video, sourcePlaylistId: effectivePlaylistId, api: api,
                    onFinished: handlePlaylistPickerResult
                )
            }
            #if ENABLE_DOWNLOADS
        .sheet(isPresented: $showDownloadFormatPicker) {
            DownloadFormatPickerView(video: video, downloadService: downloadService)
        }
            #endif
            .sheet(item: $deArrowEditorMode) { mode in
                DeArrowLocalOverrideEditorView(
                    video: video, mode: mode, existing: localOverride
                ) {
                    refreshLocalOverrideCache(resetThumbnailFallback: true)
                }
            }
        #endif
    }

    private func handlePlaylistPickerResult(_ result: Result<PlaylistInfo, Error>) {
        switch result {
        case .success(let playlist):
            watchLaterAlert = DownloadAlertItem(
                title: String(localized: "Added to Playlist", bundle: .module),
                message: String(
                    localized: "\"\(video.title)\" was added to \"\(playlist.title)\".", bundle: .module)
            )
        case .failure(let error):
            watchLaterAlert = DownloadAlertItem(
                title: String(localized: "Could Not Update Playlist", bundle: .module),
                message: error.localizedDescription
            )
        }
    }

    // MARK: - Menu items (shared between long-press contextMenu and 3-dot button)

    @ViewBuilder
    private var cardMenuItems: some View {
        #if !os(tvOS)
        if let shareURL = video.shareURL {
            ShareLink(item: shareURL) {
                Label("Share", systemImage: AppSymbol.share)
            }
        }
        #endif
        if let channelId = video.channelId, !channelId.isEmpty {
            Button {
                NotificationCenter.default.post(
                    name: .openChannel,
                    object: nil,
                    userInfo: ["channelId": channelId, "channelTitle": video.channelTitle]
                )
            } label: {
                Label("Open Channel", systemImage: AppSymbol.personRectangle)
            }
        }
        if authService.isSignedIn {
            if effectivePlaylistId == "WL" {
                Button(role: .destructive) {
                    guard
                        let setVideoId = video.setVideoId
                            ?? WatchLaterMembershipStore.shared.setVideoId(for: video.id)
                    else {
                        watchLaterAlert = DownloadAlertItem(
                            title: String(localized: "Could Not Remove", bundle: .module),
                            message: String(
                                localized: "Missing playlist entry information for \"\(video.title)\".",
                                bundle: .module)
                        )
                        return
                    }
                    Task {
                        do {
                            try await api.removeFromWatchLater(setVideoId: setVideoId)
                            WatchLaterMembershipStore.shared.markRemoved(video.id)
                            watchLaterAlert = DownloadAlertItem(
                                title: String(localized: "Removed from Watch Later", bundle: .module),
                                message: String(
                                    localized: "\"\(video.title)\" was removed from your Watch Later playlist.",
                                    bundle: .module)
                            )
                        } catch {
                            watchLaterAlert = DownloadAlertItem(
                                title: String(localized: "Could Not Remove", bundle: .module),
                                message: error.localizedDescription
                            )
                        }
                    }
                } label: {
                    Label("Remove from Watch Later", systemImage: AppSymbol.watchLater)
                }
            } else {
                Button {
                    Task {
                        do {
                            let setVideoId = try await api.addToWatchLater(videoId: video.id)
                            WatchLaterMembershipStore.shared.markSaved(video, setVideoId: setVideoId)
                            watchLaterAlert = DownloadAlertItem(
                                title: String(localized: "Saved to Watch Later", bundle: .module),
                                message: String(
                                    localized: "\"\(video.title)\" was added to your Watch Later playlist.",
                                    bundle: .module)
                            )
                        } catch {
                            watchLaterAlert = DownloadAlertItem(
                                title: String(localized: "Could Not Save", bundle: .module),
                                message: error.localizedDescription
                            )
                        }
                    }
                } label: {
                    Label("Save to Watch Later", systemImage: AppSymbol.watchLater)
                }
            }
            Button {
                playlistPickerMode = .copy
            } label: {
                Label("Copy to Playlist", systemImage: "rectangle.stack.badge.plus")
            }
            if effectivePlaylistId != nil {
                Button {
                    playlistPickerMode = .move
                } label: {
                    Label("Move to Playlist", systemImage: "arrow.right.circle")
                }
            }
        }
        if let onMoveUp {
            Button {
                onMoveUp()
            } label: {
                Label("Move Up", systemImage: "arrow.up")
            }
        }
        if let onMoveDown {
            Button {
                onMoveDown()
            } label: {
                Label("Move Down", systemImage: "arrow.down")
            }
        }
        if let onRemoveFromHistory {
            Button(role: .destructive) {
                onRemoveFromHistory()
            } label: {
                Label("Remove from History", systemImage: "trash")
            }
            .accessibilityIdentifier("video.menu.removeFromHistory")
        }
        Button {
            Task { await CurrentQueueStore.shared.append(video) }
        } label: {
            Label("Add to Queue", systemImage: "text.badge.plus")
        }
        Button {
            Task {
                let count = await CurrentQueueStore.shared.videos.count
                await CurrentQueueStore.shared.insertNext(video, afterIndex: count - 1)
            }
        } label: {
            Label("Play Next", systemImage: "text.insert")
        }
        // Local DeArrow overrides (V2): editing is part of the DeArrow feature
        // area, so it is gated on the same `deArrowEnabled` setting as the
        // community branding below. Removal stays available whenever an
        // override exists — a local override keeps applying (see
        // `DeArrowPresentation`) even if community DeArrow is later disabled,
        // and it must remain removable in that state.
        if store.settings.deArrowEnabled {
            Button {
                deArrowEditorMode = .title
            } label: {
                Label("Custom Title…", systemImage: "textformat")
            }
            .accessibilityIdentifier(AccessibilityID.DeArrowLocal.customTitleMenuItem)
            Button {
                deArrowEditorMode = .thumbnail
            } label: {
                Label("Custom Thumbnail…", systemImage: "photo")
            }
            .accessibilityIdentifier(AccessibilityID.DeArrowLocal.customThumbnailMenuItem)
        }
        if localOverride != nil {
            Button(role: .destructive) {
                DeArrowLocalOverrideStore.shared.remove(for: video.id)
                refreshLocalOverrideCache(resetThumbnailFallback: true)
            } label: {
                Label("Remove customizations", systemImage: "xmark.circle")
            }
            .accessibilityIdentifier(AccessibilityID.DeArrowLocal.removeCustomizationsMenuItem)
        }
        #if os(iOS)
        Button {
            playerRouter.open(video: video, api: api, incognito: true)
        } label: {
            Label("Play Incognito", systemImage: "eyeglasses")
        }
        #endif
        if authService.isSignedIn {
            Button(role: .destructive) {
                hideVideoFromFeed(video, token: video.notInterestedToken, iconType: "NOT_INTERESTED")
            } label: {
                Label("Not Interested", systemImage: AppSymbol.handRaised)
            }
            Button(role: .destructive) {
                hideVideoFromFeed(video, token: video.dontLikeToken, iconType: "DISLIKE")
            } label: {
                Label("Don't Like This Video", systemImage: AppSymbol.thumbsDown)
            }
            if let channelId = video.channelId, !channelId.isEmpty {
                Button(role: .destructive) {
                    hideChannelFromFeed(video, channelId: channelId)
                } label: {
                    Label("Don't Recommend Channel", systemImage: AppSymbol.personSlash)
                }
            }
        }
        #if !os(tvOS) && ENABLE_DOWNLOADS
        Button {
            downloadService.download(video: video)
        } label: {
            if downloadService.state.isActive {
                Label("Downloading…", systemImage: AppSymbol.download)
            } else {
                Label("Download to Gallery", systemImage: AppSymbol.download)
            }
        }
        .disabled(downloadService.state.isActive)
        Button {
            showDownloadFormatPicker = true
        } label: {
            Label("Download…", systemImage: AppSymbol.download)
        }
        .disabled(downloadService.state.isActive)
        // Literal flagged: integrator to register in AccessibilityID.
        .accessibilityIdentifier(AccessibilityID.VideoCard.downloadFormats)
        Button {
            downloadService.download(video: video, mode: .audioOnly)
        } label: {
            Label("Download Audio Only", systemImage: AppSymbol.audioOnly)
        }
        .disabled(downloadService.state.isActive)
        Button {
            Task {
                switch await downloadService.saveThumbnailToPhotos(video: video) {
                case .saved:
                    watchLaterAlert = DownloadAlertItem(
                        title: String(localized: "Thumbnail Saved", bundle: .module),
                        message: String(
                            localized: "\"\(video.title)\" thumbnail was saved to Photos.", bundle: .module)
                    )
                case .failed(let message):
                    watchLaterAlert = DownloadAlertItem(
                        title: String(localized: "Could Not Save Thumbnail", bundle: .module),
                        message: message
                    )
                }
            }
        } label: {
            Label("Save Thumbnail", systemImage: "photo")
        }
        // Literal flagged: integrator to register in AccessibilityID.
        .accessibilityIdentifier(AccessibilityID.VideoCard.saveThumbnail)
        #endif
    }

    /// Hides a video immediately (local persistence + feed notification) and sends
    /// the best-effort YouTube feedback signal afterwards so offline/failed network
    /// calls don't delay the UI hide.
    @MainActor
    private func hideVideoFromFeed(_ video: Video, token: String?, iconType: String) {
        HiddenVideoStore.shared.hide(video.id)
        NotificationCenter.default.post(
            name: .hideVideoFromFeed,
            object: nil,
            userInfo: ["videoId": video.id]
        )
        Task {
            if let token {
                try? await api.sendFeedback(token: token)
            } else {
                try? await api.sendFeedbackForVideo(videoId: video.id, iconType: iconType)
            }
        }
    }

    /// Persists the blocked channel immediately, updates local views via notification,
    /// then sends the best-effort feedback signal.
    @MainActor
    private func hideChannelFromFeed(_ video: Video, channelId: String) {
        store.settings.blockedChannels[channelId] = video.channelTitle
        NotificationCenter.default.post(
            name: .hideChannelFromFeed,
            object: nil,
            userInfo: ["channelId": channelId]
        )
        Task {
            if let token = video.hideChannelToken {
                try? await api.sendFeedback(token: token)
            } else {
                try? await api.sendFeedbackForVideo(videoId: video.id, iconType: "BLOCK_CHANNEL")
            }
        }
    }

    // MARK: Grid layout (YouTube 2026 + Liquid Glass)

    private var gridLayout: some View {
        VStack(alignment: .leading, spacing: 11) {
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay(thumbnailView.clipped())
                .overlay(alignment: .bottom) {
                    if let progress = effectiveProgress, progress > 0 {
                        watchProgressBar(progress)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(DesignTokens.Surface.border(opacity: 0.12), lineWidth: 1)
                )
                // Media shadow over the thumbnail: on-media scrim token, every theme.
                .shadow(color: DesignTokens.Overlay.mediaScrim(opacity: 0.42), radius: 12, x: 0, y: 6)
                .overlay(alignment: .bottomTrailing) {
                    let dur = video.formattedDuration
                    if !dur.isEmpty { durationBadge(dur) }
                }
                .overlay(alignment: .topLeading) {
                    if video.isLive { liveBadge }
                }
                .overlay(alignment: .topTrailing) {
                    if WatchLaterMembershipStore.shared.contains(video.id) { watchLaterSavedBadge }
                }

            HStack(alignment: .top, spacing: 12) {
                #if !os(tvOS)
                if !video.channelTitle.isEmpty {
                    channelAvatarView(size: 38)
                        .onTapGesture { openChannelIfAvailable() }
                }
                #endif

                VStack(alignment: .leading, spacing: 4) {
                    Text(displayTitle)
                        .font(DesignTokens.Typography.subheadlineSemibold)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .accessibilityIdentifier("video.card.title")

                    // Channel name and metadata each get their own line (YouTube style)
                    // so a long channel name can never squeeze the views/upload date away.
                    if !video.channelTitle.isEmpty {
                        Text(video.channelTitle)
                            .font(DesignTokens.Typography.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .onTapGesture { openChannelIfAvailable() }
                            .accessibilityIdentifier("video.card.channelName")
                    }
                    if !secondaryMetadataLine.isEmpty {
                        Text(secondaryMetadataLine)
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .accessibilityIdentifier("video.card.metadata")
                    }
                }

                Spacer(minLength: 0)

                #if !os(tvOS)
                Menu {
                    cardMenuItems
                } label: {
                    Image(systemName: "ellipsis")
                        .rotationEffect(.degrees(90))
                        .font(DesignTokens.Typography.subheadlineSemibold)
                        .foregroundStyle(.secondary)
                        // 15pt glyph, 44pt transparent hit target (row is taller).
                        .frame(
                            width: DesignTokens.Layout.minTapTarget,
                            height: DesignTokens.Layout.minTapTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("More options for \(displayTitle)"))
                #endif
            }
            .padding(.horizontal, 4)
        }
        .contentShape(Rectangle())
    }

    // MARK: Compact (list) layout

    private var compactLayout: some View {
        HStack(alignment: .top, spacing: 12) {
            thumbnailView
                .frame(width: 148, height: 83)
                .overlay(alignment: .bottom) {
                    if let progress = effectiveProgress, progress > 0 {
                        watchProgressBar(progress)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(DesignTokens.Surface.border(opacity: 0.11), lineWidth: 1)
                )
                .overlay(alignment: .bottomTrailing) {
                    let dur = video.formattedDuration
                    if !dur.isEmpty { durationBadge(dur) }
                }
                .overlay(alignment: .topLeading) {
                    if video.isLive { liveBadge }
                }
                .overlay(alignment: .topTrailing) {
                    if WatchLaterMembershipStore.shared.contains(video.id) { watchLaterSavedBadge }
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(displayTitle)
                    .font(DesignTokens.Typography.subheadlineSemibold)
                    .lineLimit(2)
                    .accessibilityIdentifier("video.card.title")
                if !video.channelTitle.isEmpty {
                    Text(video.channelTitle)
                        .font(DesignTokens.Typography.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .onTapGesture { openChannelIfAvailable() }
                        .accessibilityIdentifier("video.card.channelName")
                }
                if !secondaryMetadataLine.isEmpty {
                    Text(secondaryMetadataLine)
                        .font(DesignTokens.Typography.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .accessibilityIdentifier("video.card.metadata")
                }
            }
            Spacer(minLength: 0)
            #if !os(tvOS)
            Menu {
                cardMenuItems
            } label: {
                Image(systemName: "ellipsis")
                    .rotationEffect(.degrees(90))
                    .font(DesignTokens.Typography.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    // 13pt glyph, 44pt transparent hit target (row is taller).
                    .frame(
                        width: DesignTokens.Layout.minTapTarget,
                        height: DesignTokens.Layout.minTapTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("More options for \(displayTitle)"))
            #endif
        }
        .contentShape(Rectangle())
    }

    private func openChannelIfAvailable() {
        guard let channelId = video.channelId, !channelId.isEmpty else { return }
        NotificationCenter.default.post(
            name: .openChannel,
            object: nil,
            userInfo: ["channelId": channelId, "channelTitle": video.channelTitle]
        )
    }

    private var secondaryMetadataLine: String {
        var parts: [String] = []
        let vc = video.formattedViewCount
        if !vc.isEmpty { parts.append(vc) }
        if let dateLabel = video.relativeUploadLabel, !dateLabel.isEmpty { parts.append(dateLabel) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func channelAvatarView(size: CGFloat) -> some View {
        let fallbackMonogram = ChannelMonogramView(name: video.channelTitle, size: size)

        Group {
            if let avatarURL = video.channelAvatarURL {
                AsyncImage(url: avatarURL) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        fallbackMonogram
                    }
                }
            } else {
                fallbackMonogram
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle()
                .strokeBorder(DesignTokens.Surface.border(opacity: 0.18), lineWidth: 1)
        )
        // Decorative: the channel-name text below carries the same meaning/action.
        .accessibilityHidden(true)
    }

    // MARK: Shared

    /// Returns the DeArrow thumbnail URL if the feature is enabled and a timestamp is available.
    private var deArrowThumbnailURL: URL? {
        guard store.settings.deArrowEnabled,
            let ts = video.deArrowThumbnailTimestamp
        else { return nil }
        return URL(string: "https://i.ytimg.com/vi/\(video.id)/\(Int(ts)).jpg")
    }

    /// The title to show — local override first, then the community de-arrow
    /// title when enabled, then the raw title (or the "Short" placeholder).
    /// The local value comes from the cached resolved string, which
    /// `refreshLocalOverrideCache()` derives through `DeArrowPresentation`.
    private var displayTitle: String {
        if let resolvedLocalTitle { return resolvedLocalTitle }
        if store.settings.deArrowEnabled, let t = video.deArrowTitle, !t.isEmpty { return t }
        if video.title.isEmpty, video.isShort { return "Short" }
        return video.title
    }

    @ViewBuilder
    private var thumbnailView: some View {
        if video.thumbnailURL == nil,
            video.id == "WL" || video.id == "LL" || video.playlistId == video.id
        {
            systemPlaylistThumbnail
        } else {
            // Walk a fallback chain on each successive failure:
            //   -1 → resolvedLocalThumbnailURL (local override), else
            //        deArrowThumbnailURL (community thumbnail), else maxresdefault.jpg when
            //        High Resolution is on, else thumbnailURL (API-provided)
            //    (High Resolution only: hq720.jpg, then the standard chain below)
            //    0 → sddefault.jpg  (640×480, available for most videos)
            //    1 → hqdefault.jpg  (480×360, always available)
            //    2 → mqdefault.jpg  (320×180, always available — last resort)
            // High-res URLs are built from `/vi/<id>/`, so they only make sense for real
            // videos: playlist placeholder cards (Playlists section: id == playlistId) would
            // walk the whole chain against a playlist ID and end on a grey placeholder, and
            // Shorts would swap their portrait thumbnail for a landscape one.
            let highRes =
                store.settings.highResThumbnails && video.playlistId != video.id && !video.isShort
            let fallbacks = highRes ? video.highResThumbnailFallbackURLs : video.thumbnailFallbackURLs
            let url: URL? =
                thumbnailFallbackIndex < 0
                ? (resolvedLocalThumbnailURL ?? deArrowThumbnailURL
                    ?? (highRes ? video.maxResThumbnailURL : video.thumbnailURL) ?? fallbacks.first)
                : (thumbnailFallbackIndex < fallbacks.count ? fallbacks[thumbnailFallbackIndex] : nil)
            // GeometryReader gives the actual on-screen thumbnail size so the
            // decode can be bucketed to the display instead of the 1080px cap.
            GeometryReader { geo in
                CachedAsyncImage(
                    url: url,
                    targetPixelSize: Int(
                        (max(geo.size.width, geo.size.height) * displayScale).rounded(.up)),
                    onFailure: {
                        let nextIndex = thumbnailFallbackIndex + 1
                        if nextIndex < fallbacks.count {
                            thumbnailFallbackIndex = nextIndex
                        }
                    }
                ) {
                    placeholderThumbnail
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .task(id: video.id) {
                // Reset so a reused card slot always tries the primary URL for the new video.
                thumbnailFallbackIndex = -1
                #if canImport(WebKit) && !os(iOS)
                await BotGuardWebViewRunner.shared.prepare()
                #if !os(iOS)
                if !video.isShort {
                    let videoId = video.id
                    while !Task.isCancelled {
                        await YouTubeWebViewHLSExtractor.preWarm(videoId: videoId)
                        if await VideoPreloadCache.shared.cachedWKHLSURL(for: videoId) != nil { break }
                        try? await Task.sleep(nanoseconds: 4_000_000_000)
                    }
                }
                #endif
                #endif
            }
        }
    }

    private var systemPlaylistThumbnail: some View {
        let icon: String
        switch video.id {
        case "WL": icon = "clock.fill"
        case "LL": icon = "hand.thumbsup.fill"
        default: icon = "rectangle.stack.fill"
        }
        return ZStack {
            Rectangle().fill(Color.secondary.opacity(0.15))
            Image(systemName: icon)
                .font(.system(size: systemPlaylistIconSize, weight: .light))
                .foregroundStyle(Color.secondary)
        }
    }

    private var placeholderThumbnail: some View {
        Rectangle().fill(Color.secondary.opacity(0.2))
    }

    private func watchProgressBar(_ fraction: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(DesignTokens.Overlay.mediaScrim(opacity: DesignTokens.Overlay.progressTrackOpacity))
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [
                                DesignTokens.Brand.progressGradientStart,
                                DesignTokens.Brand.progressGradientEnd,
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: geo.size.width * fraction)
            }
        }
        .frame(height: 3.5)
    }

    // On-thumbnail badges keep dark scrims + light text in every theme
    // (Overlay tokens); only the token source changes, not the look.
    private func durationBadge(_ text: String) -> some View {
        Text(text)
            .font(DesignTokens.Typography.durationBadge)
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(.ultraThinMaterial, in: Capsule())
            .background(DesignTokens.Overlay.mediaScrim(opacity: 0.55), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(DesignTokens.Overlay.onMediaText(opacity: 0.16), lineWidth: 0.75)
            )
            .foregroundStyle(DesignTokens.Overlay.onMediaText)
            .padding(8)
    }

    private var liveBadge: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(DesignTokens.Overlay.onMediaText)
                .frame(width: 5, height: 5)
            Text("LIVE")
                .font(DesignTokens.Typography.caption2.weight(.heavy))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(Color(red: 1.0, green: 0.0, blue: 0.2), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(DesignTokens.Overlay.onMediaText(opacity: 0.25), lineWidth: 0.75)
        )
        .foregroundStyle(DesignTokens.Overlay.onMediaText)
        .shadow(color: Color.red.opacity(0.5), radius: 6, y: 2)
        .padding(8)
        .accessibilityLabel("LIVE")
        .accessibilityIdentifier(AccessibilityID.VideoCard.liveBadge)
    }

    /// #39: shown when this video was saved to Watch Later via this app. See
    /// WatchLaterMembershipStore's doc comment for why this can't reflect Watch
    /// Later state from other clients.
    private var watchLaterSavedBadge: some View {
        Image(systemName: "bookmark.fill")
            .font(DesignTokens.Typography.caption2)
            .padding(6)
            .background(.ultraThinMaterial, in: Circle())
            .background(DesignTokens.Overlay.mediaScrim(opacity: 0.55), in: Circle())
            .overlay(
                Circle()
                    .strokeBorder(DesignTokens.Overlay.onMediaText(opacity: 0.18), lineWidth: 0.75)
            )
            .foregroundStyle(DesignTokens.Brand.accentOnMedia)
            .padding(8)
            .accessibilityLabel(Text("Saved to Watch Later", bundle: .module))
    }
}

// MARK: - DeArrowLocalOverrideEditorView (V2)
//
// Sheet behind the card menu's "Custom Title…" / "Custom Thumbnail…" items.
// Edits both fields of the video's local override (seeded from `existing`);
// the menu mode only picks which field receives initial focus. Saving writes
// through `DeArrowLocalOverrideStore` (pure normalization there decides the
// stored value; saving two empty fields clears the override), then `onSave`
// lets the card refresh its cached display strings. An invalid thumbnail URL
// keeps the sheet open with an inline error instead of saving nothing silently.

private struct DeArrowLocalOverrideEditorView: View {
    private enum Field: Hashable {
        case title
        case thumbnail
    }

    let video: Video
    let mode: DeArrowLocalOverrideEditorMode
    let existing: DeArrowLocalOverride?
    var onSave: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var titleText: String
    @State private var thumbnailURLText: String
    @State private var showInvalidThumbnailURL = false
    @FocusState private var focusedField: Field?

    init(
        video: Video,
        mode: DeArrowLocalOverrideEditorMode,
        existing: DeArrowLocalOverride?,
        onSave: @escaping () -> Void = {}
    ) {
        self.video = video
        self.mode = mode
        self.existing = existing
        self.onSave = onSave
        _titleText = State(initialValue: existing?.title ?? "")
        _thumbnailURLText = State(initialValue: existing?.thumbnailURL?.absoluteString ?? "")
    }

    /// A non-empty thumbnail field that does not normalize to an http/https
    /// URL with a host blocks saving (with an inline error) rather than being
    /// silently dropped.
    private var thumbnailURLIsInvalid: Bool {
        !thumbnailURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && DeArrowLocalOverride.thumbnailURL(fromString: thumbnailURLText) == nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Custom Title") {
                    TextField("Custom title", text: $titleText)
                        .focused($focusedField, equals: .title)
                        .accessibilityLabel(Text("Custom title"))
                        .accessibilityIdentifier(AccessibilityID.DeArrowLocal.titleField)
                }
                Section("Custom Thumbnail") {
                    TextField("Thumbnail URL", text: $thumbnailURLText)
                        .textContentType(.URL)
                        .autocorrectionDisabled()
                        #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                        #endif
                        .focused($focusedField, equals: .thumbnail)
                        .accessibilityLabel(Text("Thumbnail URL"))
                        .accessibilityIdentifier(AccessibilityID.DeArrowLocal.thumbnailURLField)
                    if thumbnailURLIsInvalid || showInvalidThumbnailURL {
                        Text("Enter a valid http or https image URL, or leave this empty.")
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    Text(
                        "Saved only on this device. Leave both fields empty and save to remove the customizations for this video."
                    )
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                }
                if existing != nil {
                    Section {
                        Button(role: .destructive) {
                            DeArrowLocalOverrideStore.shared.remove(for: video.id)
                            onSave()
                            dismiss()
                        } label: {
                            Text("Remove customizations")
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                        .accessibilityIdentifier(AccessibilityID.DeArrowLocal.removeButton)
                    }
                }
            }
            .navigationTitle("Custom Title & Thumbnail")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .frame(minHeight: DesignTokens.Layout.minTapTarget)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .frame(minHeight: DesignTokens.Layout.minTapTarget)
                        .accessibilityIdentifier(AccessibilityID.DeArrowLocal.saveButton)
                }
            }
        }
        .accessibilityIdentifier(AccessibilityID.DeArrowLocal.editor)
        .onAppear {
            focusedField = mode == .title ? .title : .thumbnail
        }
    }

    private func save() {
        if thumbnailURLIsInvalid {
            showInvalidThumbnailURL = true
            focusedField = .thumbnail
            return
        }
        showInvalidThumbnailURL = false
        // Pure editor→store mapping lives in Core (`make` + `set`): both fields
        // empty removes any existing override for this video.
        if let override = DeArrowLocalOverride.make(
            videoId: video.id, titleText: titleText, thumbnailURLText: thumbnailURLText)
        {
            DeArrowLocalOverrideStore.shared.set(
                videoId: override.videoId, title: override.title,
                thumbnailURL: override.thumbnailURL, now: override.updatedAt)
        } else {
            DeArrowLocalOverrideStore.shared.remove(for: video.id)
        }
        onSave()
        dismiss()
    }
}

// MARK: - Preview

#if DEBUG
#Preview {
    VideoCardView(
        video: Video(
            id: "dQw4w9WgXcQ",
            title: "Rick Astley – Never Gonna Give You Up",
            channelTitle: "Rick Astley",
            duration: 213,
            viewCount: 1_400_000_000
        )
    )
    .frame(width: 320)
    .padding()
}
#endif
