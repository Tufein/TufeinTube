// This file also hosts LikedVideosContent; the W11 queue row pushed it over
// the file-length threshold (605/600). Splitting the file is follow-up work.
// swiftlint:disable file_length
import SmartTubeIOSCore
import SwiftUI

#if !os(tvOS)
import UniformTypeIdentifiers
#endif

// MARK: - LibraryView
//
// Shows subscriptions, playlists, watch history and liked videos for the
// signed-in account.  Mirrors the Android launcher activities for
// Subscriptions, Playlists, History and Channels.

public struct LibraryView: View {  // swiftlint:disable:this type_body_length
    @Environment(AuthService.self) private var auth
    @Environment(BrowseViewModel.self) private var browseVM
    @Environment(\.innerTubeAPI) private var api
    @Environment(SettingsStore.self) private var store
    @Environment(\.appTheme) private var appTheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.isLandscapeLayout) private var isLandscapeLayout
    @State private var selectedSection: LibrarySection = .subscriptions
    @State private var selectedVideo: Video?
    @State private var selectedPlaylist: Video?
    @State private var channelDestination: ChannelDestination?
    @State private var scrollStore = ScrollOffsetStore()
    @State private var savedScrollOffset: CGFloat? = nil
    @State private var restoreOffset: CGFloat? = nil
    @State private var queueVideosCount: Int = 0
    @State private var showQueueManagement = false
    @State private var showCreatePlaylist = false
    @State private var newPlaylistTitle = ""
    @State private var isCreatingPlaylist = false
    @State private var createPlaylistError: String?
    @State private var showClearHistoryConfirm = false
    @State private var historySearchQuery = ""
    @State private var historyDateBucket: LocalWatchHistoryDateBucket = .all
    @State private var showDeleteFilteredHistoryConfirm = false
    #if !os(tvOS)
    // V3 subscription import/export (subscriptions section only). The
    // accessibility identifiers for these controls are string literals —
    // integrator: centralize them in `AccessibilityID.Library`
    // (this change must not edit `AccessibilityID.swift`).
    @State private var showSubscriptionImporter = false
    @State private var subscriptionImportPreview: SubscriptionTransfer.Preview?
    @State private var subscriptionExportOPMLURL: URL?
    @State private var subscriptionExportCSVURL: URL?
    @State private var subscriptionTransferError: String?
    #endif
    @State private var networkMonitor = NetworkStatusMonitor.shared
    @State private var reconnectRetryPolicy = ReconnectRetryPolicy()
    @ScaledMetric(relativeTo: .largeTitle) private var emptyStateIconSize: CGFloat = 56
    @ScaledMetric(relativeTo: .body) private var newPlaylistGlyphSize: CGFloat = 16
    @ScaledMetric(relativeTo: .title2) private var currentQueueIconSize: CGFloat = 22
    #if os(iOS)
    @Environment(PlayerRouter.self) private var playerRouter
    #endif
    #if os(tvOS)
    @FocusState private var focusedSection: LibrarySection?
    #endif

    enum LibrarySection: String, CaseIterable, Identifiable {
        case subscriptions = "Subs"
        case history = "History"
        case liked = "Liked"
        case playlists = "Playlists"
        case bookmarks = "Bookmarks"
        case rss = "RSS Feeds"
        case downloads = "Downloads"

        #if os(tvOS) || !ENABLE_DOWNLOADS
        // Downloads saves to Photos library — not supported on tvOS, and compiled out of
        // App Store builds (guideline 5.2.3). Exclude the chip by hiding it from allCases.
        static var allCases: [LibrarySection] {
            [.subscriptions, .history, .liked, .playlists, .bookmarks, .rss]
        }
        #endif

        var id: String { rawValue }
        var browseSectionType: BrowseSection.SectionType {
            switch self {
            case .subscriptions: return .subscriptions
            case .history: return .history
            case .liked: return .history  // not used — LikedVideosContent loads LL directly
            case .playlists: return .playlists
            case .bookmarks: return .history  // not used — Bookmarks renders its own view
            case .rss: return .history  // not used — RSS renders its own view
            case .downloads: return .history  // not used — DownloadsView renders its own content
            }
        }
    }

    public init() {}

    public var body: some View {
        Group {
            libraryContent
        }
        #if os(iOS) || os(tvOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        #if !os(iOS)
        .navigationDestination(item: $selectedVideo) { video in
            PlayerView(video: video, api: api)
        }
        #endif
        .navigationDestination(item: $selectedPlaylist) { stub in
            PlaylistView(playlistId: stub.id, playlistTitle: stub.title, api: api)
        }
        .navigationDestination(item: $channelDestination) { dest in
            ChannelView(channelId: dest.channelId)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openChannel)) { note in
            guard let channelId = note.userInfo?["channelId"] as? String, !channelId.isEmpty else { return }
            channelDestination = ChannelDestination(channelId: channelId)
        }
        .alert("New Playlist", isPresented: $showCreatePlaylist) {
            TextField("Playlist Name", text: $newPlaylistTitle)
            Button("Create") { createEmptyPlaylist() }
            Button("Cancel", role: .cancel) {}
        }
        .alert(
            "Could Not Update Playlist",
            isPresented: Binding(
                get: { createPlaylistError != nil },
                set: { if !$0 { createPlaylistError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { createPlaylistError = nil }
        } message: {
            Text(createPlaylistError ?? "")
        }
        .alert("Clear Watch History?", isPresented: $showClearHistoryConfirm) {
            Button("Clear", role: .destructive) {
                browseVM.clearHistory()
                resetHistoryFilter()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes your on-device watch history and saved resume positions from Continue watching.")
        }
        .alert("Delete Matching History?", isPresented: $showDeleteFilteredHistoryConfirm) {
            Button("Delete", role: .destructive) { deleteFilteredHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            let count = filteredHistoryCount
            Text(
                "This removes \(count) matching video\(count == 1 ? "" : "s") from your on-device watch history and saved resume positions."
            )
        }
        .sheet(isPresented: $showQueueManagement) { QueueManagementView(onQueueChanged: { refreshQueueCount() }) }
        .onChange(of: showQueueManagement) { _, isShown in if !isShown { refreshQueueCount() } }
        #if !os(tvOS)
        .modifier(
            SubscriptionTransferModifier(
                showImporter: $showSubscriptionImporter,
                preview: $subscriptionImportPreview,
                transferError: $subscriptionTransferError,
                onImportResult: handleSubscriptionImportResult,
                onApplied: {
                    subscriptionImportPreview = nil
                    browseVM.loadContent(for: currentBrowseSection, refresh: true)
                    refreshSubscriptionExportFiles()
                }))
        #endif
    }

    private var libraryContent: some View {
        // Cached flatten from BrowseViewModel (rebuilt on groups change) —
        // no flatMap allocation per body evaluation, and none at all while
        // RSS/Downloads/Liked sections are showing.
        let hasBrowseVideos = !browseVM.flattenedVideos.isEmpty
        return VStack(spacing: 0) {
            #if os(tvOS)
            HStack(spacing: 8) {
                ForEach(LibrarySection.allCases) { sec in
                    let isSelected = selectedSection == sec
                    Button {
                        guard selectedSection != sec else { return }
                        selectedSection = sec
                    } label: {
                        Text(LocalizedStringKey(sec.rawValue), bundle: .module)
                            .font(DesignTokens.Typography.headline)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 12)
                            .background(
                                (isSelected || focusedSection == sec) ? Color.primary : Color.secondary.opacity(0.15),
                                in: Capsule()
                            )
                            .foregroundStyle(
                                (isSelected || focusedSection == sec) ? appTheme.background : Color.primary
                            )
                    }
                    .buttonStyle(.borderless)
                    .scaleEffect(
                        DesignTokens.Motion.focusScale(
                            isFocused: focusedSection == sec, reduceMotion: reduceMotion)
                    )
                    .animation(
                        DesignTokens.Motion.animation(
                            reduceMotion: reduceMotion, DesignTokens.Motion.focus),
                        value: focusedSection
                    )
                    .animation(
                        DesignTokens.Motion.animation(
                            reduceMotion: reduceMotion, DesignTokens.Motion.focus),
                        value: selectedSection
                    )
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                    .accessibilityLabel(Text(LocalizedStringKey(sec.rawValue), bundle: .module))
                    .accessibilityIdentifier(AccessibilityID.Library.chip(sec.rawValue))
                    .focused($focusedSection, equals: sec)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)
            .focusSection()
            .defaultFocus($focusedSection, selectedSection)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AccessibilityID.Library.tvChipBar)
            #else
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Library", bundle: .module)
                        .font(DesignTokens.Typography.screenTitle)
                    Spacer()
                    if selectedSection == .playlists, auth.isSignedIn {
                        Button {
                            newPlaylistTitle = ""
                            showCreatePlaylist = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: newPlaylistGlyphSize, weight: .semibold))
                                .frame(
                                    width: DesignTokens.Layout.compactIconSize,
                                    height: DesignTokens.Layout.compactIconSize
                                )
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(
                                    Circle().strokeBorder(DesignTokens.Surface.border(opacity: 0.14), lineWidth: 0.8)
                                )
                                .frame(
                                    width: DesignTokens.Layout.minTapTarget,
                                    height: DesignTokens.Layout.minTapTarget
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isCreatingPlaylist)
                        .accessibilityLabel(Text("New Playlist", bundle: .module))
                        .accessibilityIdentifier(AccessibilityID.Library.newPlaylistButton)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)

                Picker("Library Section", selection: $selectedSection) {
                    ForEach(LibrarySection.allCases) { sec in
                        Text(LocalizedStringKey(sec.rawValue), bundle: .module).tag(sec)
                            .accessibilityIdentifier(AccessibilityID.Library.picker(sec.rawValue))
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier(AccessibilityID.Library.sectionPicker)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .background(.ultraThinMaterial)
            Rectangle()
                .fill(DesignTokens.Surface.border(opacity: 0.08))
                .frame(height: 0.75)
            #endif

            NetworkStatusBanner(monitor: networkMonitor)

            Group {
                if selectedSection == .bookmarks {
                    // Account-free: reachable signed-out, unlike Playlists below.
                    LibraryBookmarksContent()
                } else if selectedSection == .rss {
                    RSSFeedsView()
                } else if selectedSection == .downloads {
                    downloadsContent
                } else if selectedSection == .liked {
                    if auth.isSignedIn {
                        LikedVideosContent(api: api, onSelect: openVideo)
                    } else {
                        segmentSignInPrompt
                    }
                } else if !auth.isSignedIn && selectedSection != .subscriptions {
                    segmentSignInPrompt
                } else if browseVM.isLoading && !hasBrowseVideos {
                    LoadingStateView(accessibilityID: AccessibilityID.Library.loadingIndicator)
                } else if let error = browseVM.error, !hasBrowseVideos {
                    LoadStateView(
                        title: "Couldn't Load Library",
                        systemImage: AppSymbol.warning,
                        message: error.localizedDescription,
                        onRetry: { retryCurrentSection() },
                        onDismiss: { browseVM.error = nil },
                        accessibilityID: AccessibilityID.Library.errorState
                    )
                } else if !hasBrowseVideos && !browseVM.isLoading {
                    emptyLibraryView
                } else {
                    let applyHideShorts = store.settings.hideShorts && selectedSection != .history
                    let filterPolicy = ContentFilterPolicy(settings: store.settings)
                    let videos = filterPolicy.filter(
                        browseVM.flattenedVideos.filter { !applyHideShorts || !$0.isShort })
                    // W15: History grid shows the search/bucket-filtered list.
                    let displayedVideos = selectedSection == .history ? historyVideos(from: videos) : videos
                    ScrollView {
                        // KVO reader — always present; writes to ScrollOffsetStore
                        // without triggering SwiftUI re-renders on every scroll tick.
                        #if os(iOS) || os(tvOS)
                        ScrollOffsetReader(store: scrollStore)
                            .frame(width: 0, height: 0)
                        #endif

                        if let error = browseVM.error {
                            InlineErrorView(
                                title: "Couldn't Update Library",
                                message: error.localizedDescription,
                                onRetry: { retryCurrentSection() },
                                onDismiss: { browseVM.error = nil },
                                accessibilityID: AccessibilityID.Library.errorBanner
                            )
                            .padding(.horizontal, DesignTokens.Spacing.lg)
                            .padding(.top, DesignTokens.Spacing.sm)
                        }
                        if selectedSection == .playlists, queueVideosCount > 0 {
                            currentQueueRow
                        }
                        if selectedSection == .subscriptions {
                            subscriptionTransferControls
                        }
                        if selectedSection == .history, !videos.isEmpty {
                            historySearchControls
                        }
                        if selectedSection == .history && isHistoryFilterActive && displayedVideos.isEmpty {
                            historyNoMatchesState
                        } else {
                            VideoGridSection(
                                videos: displayedVideos,
                                onSelect: { video in
                                    if video.playlistId == video.id {
                                        selectedPlaylist = video
                                    } else {
                                        openVideo(video)
                                    }
                                },
                                loadMore: {
                                    if let last = videos.last {
                                        browseVM.loadMoreIfNeeded(lastVideo: last)
                                    }
                                },
                                onRemoveFromHistory: selectedSection == .history
                                    ? { video in browseVM.removeHistoryItem(videoId: video.id) }
                                    : nil
                            )
                            .environment(\.isLandscapeLayout, usesLandscapeVideoGrid)
                        }
                        // Offset restorer — always present; no-op when restoreOffset is nil.
                        #if os(iOS) || os(tvOS)
                        ScrollOffsetRestorer(targetOffset: restoreOffset) {
                            restoreOffset = nil
                        }
                        .frame(width: 0, height: 0)
                        #endif

                        if browseVM.isLoading && !videos.isEmpty {
                            ProgressView {
                                Text("Loading…", bundle: .module)
                                    .font(DesignTokens.Typography.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(DesignTokens.Spacing.lg)
                            .accessibilityIdentifier(AccessibilityID.Library.loadingIndicator)
                        }
                    }
                    .refreshable {
                        browseVM.error = nil
                        browseVM.loadContent(for: currentBrowseSection, refresh: true)
                    }
                }
            }
        }
        .onChange(of: selectedSection) { _, section in
            guard section != .rss && section != .downloads && section != .liked && section != .bookmarks else { return }
            let target = currentBrowseSection
            guard browseVM.currentSection != target else { return }
            browseVM.error = nil
            browseVM.select(section: target)
        }
        .onChange(of: store.settings.hideMostRelevantSection) { _, _ in
            guard selectedSection == .subscriptions else { return }
            browseVM.error = nil
            browseVM.reload(section: currentBrowseSection)
        }
        .onChange(of: networkMonitor.isOnline) { wasOnline, isOnline in
            guard !wasOnline, isOnline else { return }
            retryMainLoadAfterReconnect()
        }
        #if os(tvOS)
        // tvOS: player is opened via navigationDestination(item: $selectedVideo).
        // Save offset when selectedVideo is set; restore when it clears.
        .onChange(of: selectedVideo) { old, new in
            if old == nil, new != nil {
                savedScrollOffset = scrollStore.scrollView?.contentOffset.y ?? 0
            } else if old != nil, new == nil, let saved = savedScrollOffset {
                restoreOffset = saved
                savedScrollOffset = nil
            }
        }
        #endif
        .onDisappear {
            networkMonitor.stop()
            // Snapshot scroll position whenever the Library view leaves the screen
            // (player opening, tab switch, navigation push). At onDisappear time the
            // UIScrollView is still in memory and contentOffset is accurate.
            #if os(iOS) || os(tvOS)
            if let offset = scrollStore.scrollView?.contentOffset.y, offset > 0 {
                savedScrollOffset = offset
            }
            #endif
        }
        .onAppear {
            networkMonitor.start()
            browseVM.setSettingsProvider(store)
            guard
                selectedSection != .rss && selectedSection != .downloads && selectedSection != .liked
                    && selectedSection != .bookmarks
            else { return }
            let target = currentBrowseSection
            if browseVM.currentSection != target {
                browseVM.error = nil
                browseVM.select(section: target)
            }
            // Restore scroll position when returning from the player, another tab,
            // or any navigation that caused onDisappear to fire.
            #if os(iOS) || os(tvOS)
            if let saved = savedScrollOffset {
                restoreOffset = saved
                savedScrollOffset = nil
            }
            #endif
        }
        .task(id: selectedSection) {
            guard selectedSection == .playlists else { return }
            queueVideosCount = await CurrentQueueStore.shared.videos.count
        }
    }

}

extension LibraryView {
    /// UX-07: in regular width the Library video grid uses the landscape
    /// column count (two columns by default) even in a portrait window; in
    /// compact width this is the ambient flag, so iPhone layout is unchanged.
    ///
    /// Deliberately the two-column *grid* variant, not a sections-list +
    /// content split: a split would swap the whole content subtree whenever
    /// the size class flips (rotation, Stage Manager), recreating the
    /// `ScrollView` (breaking its scroll-restoration reader/restorer pair) and the
    /// Liked/RSS/Downloads subviews with their internal `@State`. The grid
    /// variant keeps one `ScrollView`, the segmented-picker selection, and
    /// every accessibility identifier in place; `VideoGridSection` already
    /// resets its identity when the column flag changes (issue #82).
    private var usesLandscapeVideoGrid: Bool {
        RegularWidthLayout.usesLandscapeVideoGrid(
            isRegularWidth: horizontalSizeClass == .regular,
            isLandscapeLayout: isLandscapeLayout
        )
    }

    private var currentBrowseSection: BrowseSection {
        BrowseSection(
            id: selectedSection.id,
            title: selectedSection.rawValue,
            type: selectedSection.browseSectionType)
    }

    private func retryCurrentSection() {
        browseVM.error = nil
        browseVM.reload(section: currentBrowseSection)
    }

    private func createEmptyPlaylist() {
        let title = newPlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard auth.isSignedIn, !title.isEmpty, !isCreatingPlaylist else { return }
        isCreatingPlaylist = true
        Task {
            defer { isCreatingPlaylist = false }
            do {
                _ = try await api.createPlaylist(title: title, videoIds: [])
                browseVM.loadContent(
                    for: BrowseSection(
                        id: LibrarySection.playlists.id,
                        title: LibrarySection.playlists.rawValue,
                        type: .playlists
                    ),
                    refresh: true
                )
            } catch {
                createPlaylistError = error.localizedDescription
            }
        }
    }

    /// Auto-retry the main browse load exactly once per offline → online
    /// transition. RSS/Downloads/Liked render their own content (not the shared
    /// browse load), so they are skipped. An errored/empty section reloads via
    /// the normal retry path; with content on screen the retry preserves it
    /// until the fetch succeeds (refresh: false).
    private func retryMainLoadAfterReconnect() {
        guard
            selectedSection != .rss && selectedSection != .downloads && selectedSection != .liked
                && selectedSection != .bookmarks
        else { return }
        let canRetry = !browseVM.isLoading && (browseVM.error != nil || browseVM.videoGroups.isEmpty)
        guard
            reconnectRetryPolicy.consume(
                transitionID: networkMonitor.onlineTransitionCount,
                canRetry: canRetry
            )
        else { return }
        if browseVM.videoGroups.isEmpty {
            retryCurrentSection()
        } else {
            browseVM.error = nil
            browseVM.loadContent(for: currentBrowseSection, refresh: false)
        }
    }

    private func refreshQueueCount() { Task { queueVideosCount = await CurrentQueueStore.shared.videos.count } }

    @ViewBuilder private var currentQueueRow: some View {
        HStack(spacing: 12) {
            // Primary tap keeps its existing behavior: open the queue playlist.
            Button {
                selectedPlaylist = Video(id: CurrentQueueStore.playlistID, title: "Current Queue", channelTitle: "")
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "list.number").font(.system(size: currentQueueIconSize))
                        .frame(width: 44, height: 44).foregroundStyle(appTheme.brandAccent).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Current Queue").font(DesignTokens.Typography.subheadlineSemibold).foregroundStyle(
                            .primary)
                        Text("\(queueVideosCount) video\(queueVideosCount == 1 ? "" : "s")")
                            .font(DesignTokens.Typography.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(DesignTokens.Typography.caption).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityElement(children: .combine)
            .accessibilityIdentifier(AccessibilityID.Library.currentQueueRow)

            // Secondary action: manage (reorder/remove/clear-played/shuffle) the queue.
            QueueManageButton { showQueueManagement = true }
        }
        .padding(.horizontal).padding(.vertical, 10)
        .frame(minHeight: DesignTokens.Layout.minTapTarget).contentShape(Rectangle())
        .pointerHoverHighlight()
        Divider().padding(.horizontal)
    }

    // MARK: - Subscription import/export (V3)
    //
    // Import applies through the exact paths `ChannelView` uses for a manual
    // subscribe: signed-in → `InnerTubeAPI.subscribe(channelId:)`; signed-out
    // → `LocalSubscriptionStore.follow`. Export is the union of local follows
    // and account subscriptions as displayed, written to temp files once and
    // handed to the share sheet (`ShareLink`), mirroring the Diagnostics and
    // player share patterns. Accessibility identifiers below are literals —
    // integrator: centralize them in `AccessibilityID.Library`.

    // swiftlint:disable raw_accessibility_identifier
    @ViewBuilder private var subscriptionTransferControls: some View {
        #if !os(tvOS)
        if selectedSection == .subscriptions {
            HStack(spacing: DesignTokens.Spacing.sm) {
                Button {
                    showSubscriptionImporter = true
                } label: {
                    Label("Import", systemImage: "square.and.arrow.down")
                        .font(DesignTokens.Typography.captionSemibold)
                        .frame(minHeight: DesignTokens.Layout.minTapTarget)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(Text("Import Subscriptions", bundle: .module))
                .accessibilityIdentifier(AccessibilityID.Library.subscriptionsImportButton)

                if let opmlURL = subscriptionExportOPMLURL {
                    ShareLink(item: opmlURL) {
                        Label("Export OPML", systemImage: AppSymbol.share)
                            .font(DesignTokens.Typography.captionSemibold)
                            .frame(minHeight: DesignTokens.Layout.minTapTarget)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(Text("Export Subscriptions as OPML", bundle: .module))
                    .accessibilityIdentifier(AccessibilityID.Library.subscriptionsExportOPMLButton)
                }
                if let csvURL = subscriptionExportCSVURL {
                    ShareLink(item: csvURL) {
                        Label("Export CSV", systemImage: AppSymbol.share)
                            .font(DesignTokens.Typography.captionSemibold)
                            .frame(minHeight: DesignTokens.Layout.minTapTarget)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(Text("Export Subscriptions as CSV", bundle: .module))
                    .accessibilityIdentifier(AccessibilityID.Library.subscriptionsExportCSVButton)
                }
                if subscriptionExportOPMLURL == nil {
                    Text("No subscriptions to export yet")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, DesignTokens.Spacing.sm)
            .task { refreshSubscriptionExportFiles() }
        }
        #endif
    }
    // swiftlint:enable raw_accessibility_identifier

    #if !os(tvOS)
    /// Union of local follows and account subscriptions (as displayed):
    /// local store first, then the already-loaded subscribed list, then a
    /// fresh account fetch when signed in, then the persisted notification
    /// snapshot. Titles prefer a real name over a bare channel id.
    private func currentSubscriptionExportEntries() async -> [SubscriptionTransfer.ExportEntry] {
        var byID: [String: SubscriptionTransfer.ExportEntry] = [:]
        func add(_ channelId: String, _ title: String) {
            let id = channelId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard SubscriptionTransfer.isValidChannelID(id) else { return }
            let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if let existing = byID[id] {
                if existing.title == id || existing.title.isEmpty, !name.isEmpty, name != id {
                    byID[id] = SubscriptionTransfer.ExportEntry(channelId: id, title: name)
                }
            } else {
                byID[id] = SubscriptionTransfer.ExportEntry(channelId: id, title: name.isEmpty ? id : name)
            }
        }
        for channel in await LocalSubscriptionStore.shared.allChannels() {
            add(channel.id, channel.title)
        }
        for channel in browseVM.subscribedChannels {
            add(channel.id, channel.title)
        }
        if auth.isSignedIn, let accountChannels = try? await api.fetchSubscribedChannels() {
            for channel in accountChannels {
                add(channel.id, channel.title)
            }
        }
        for channel in ChannelNotificationSubscriptionStore.load() {
            add(channel.id, channel.title)
        }
        return byID.values.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    private func refreshSubscriptionExportFiles() {
        Task { @MainActor in
            let entries = await currentSubscriptionExportEntries()
            guard !entries.isEmpty else {
                subscriptionExportOPMLURL = nil
                subscriptionExportCSVURL = nil
                return
            }
            let directory = FileManager.default.temporaryDirectory
            let opmlURL = directory.appendingPathComponent("TufeinTube-Subscriptions.opml")
            let csvURL = directory.appendingPathComponent("TufeinTube-Subscriptions.csv")
            try? SubscriptionTransfer.exportOPML(entries: entries)
                .write(to: opmlURL, atomically: true, encoding: .utf8)
            try? SubscriptionTransfer.exportCSV(entries: entries)
                .write(to: csvURL, atomically: true, encoding: .utf8)
            subscriptionExportOPMLURL = opmlURL
            subscriptionExportCSVURL = csvURL
        }
    }

    private func handleSubscriptionImportResult(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let didStart = url.startAccessingSecurityScopedResource()
            defer {
                if didStart { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try Data(contentsOf: url)
                Task { @MainActor in
                    do {
                        let parsed = try SubscriptionTransfer.parse(data: data)
                        let existingIDs = await existingSubscriptionChannelIDs()
                        subscriptionImportPreview = SubscriptionTransfer.preview(
                            parsed, existingChannelIDs: existingIDs)
                    } catch {
                        subscriptionTransferError = error.localizedDescription
                    }
                }
            } catch {
                subscriptionTransferError = error.localizedDescription
            }
        case .failure(let error):
            if (error as? CocoaError)?.code == .userCancelled { return }
            subscriptionTransferError = error.localizedDescription
        }
    }

    private func existingSubscriptionChannelIDs() async -> Set<String> {
        var ids = Set<String>()
        for channel in await LocalSubscriptionStore.shared.allChannels() {
            ids.insert(channel.id)
        }
        for channel in browseVM.subscribedChannels {
            ids.insert(channel.id)
        }
        if auth.isSignedIn, let accountChannels = try? await api.fetchSubscribedChannels() {
            for channel in accountChannels {
                ids.insert(channel.id)
            }
        }
        for channel in ChannelNotificationSubscriptionStore.load() {
            ids.insert(channel.id)
        }
        return ids
    }
    #endif

    @ViewBuilder private var emptyLibraryView: some View {
        if !auth.isSignedIn && selectedSection == .subscriptions {
            VStack(spacing: 16) {
                Image(systemName: "person.badge.plus")
                    .font(.system(size: emptyStateIconSize))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("Follow channels to see their latest videos here", bundle: .module)
                    .font(DesignTokens.Typography.headline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button {
                    NotificationCenter.default.post(name: .navigateToSearch, object: nil)
                } label: {
                    Text("Search", bundle: .module)
                        .font(DesignTokens.Typography.buttonLabel)
                        .frame(minHeight: DesignTokens.Layout.minTapTarget)
                }
                .buttonStyle(.borderedProminent)
                subscriptionTransferControls
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AccessibilityID.Library.signedOutSubscriptionsPrompt)
        } else {
            VStack(spacing: 16) {
                LoadStateView(
                    title: "Nothing here yet",
                    systemImage: AppSymbol.stackLayers,
                    tone: .neutral,
                    accessibilityID: AccessibilityID.Library.emptyState
                )
                subscriptionTransferControls
            }
        }
    }

    @ViewBuilder fileprivate var downloadsContent: some View {
        #if ENABLE_DOWNLOADS
        DownloadsView()
            .environment(DownloadStore.shared)
        #endif
    }

    private func openVideo(_ video: Video) {
        #if os(iOS)
        playerRouter.open(video: video, api: api)
        #else
        selectedVideo = video
        #endif
    }

    // MARK: - History search/filter (W15)

    /// Whether the History list is currently narrowed by the search query
    /// and/or the date bucket.
    private var isHistoryFilterActive: Bool {
        historyDateBucket != .all || !ContentFilterPolicy.normalize(historySearchQuery).isEmpty
    }

    /// Applies the history search query (normalized with the same
    /// case/diacritic folding the store query uses) and date bucket to the
    /// displayed History list. Buckets match on the local entry's
    /// `watchedAt`; videos with no local entry (account-only rows appended
    /// by `BrowseViewModel`) carry no timestamp and only match `.all`.
    private func historyVideos(from videos: [Video]) -> [Video] {
        guard isHistoryFilterActive else { return videos }
        let normalizedQuery = ContentFilterPolicy.normalize(historySearchQuery)
        let watchedAtByID = Dictionary(
            LocalWatchHistoryStore.shared.entries.map { ($0.video.id, $0.watchedAt) },
            uniquingKeysWith: { first, _ in first })
        let referenceDate = Date()
        let calendar = Calendar.current
        return videos.filter { video in
            if !normalizedQuery.isEmpty {
                let matchesTitle = ContentFilterPolicy.normalize(video.title).contains(normalizedQuery)
                let matchesChannel =
                    ContentFilterPolicy.normalize(video.channelTitle).contains(normalizedQuery)
                guard matchesTitle || matchesChannel else { return false }
            }
            if historyDateBucket != .all {
                guard let watchedAt = watchedAtByID[video.id],
                    historyDateBucket.contains(
                        watchedAt, referenceDate: referenceDate, calendar: calendar)
                else { return false }
            }
            return true
        }
    }

    /// The History list as displayed before search/bucket filtering,
    /// recomputed for the bulk-delete confirmation scope.
    private var displayedHistoryVideos: [Video] {
        ContentFilterPolicy(settings: store.settings).filter(browseVM.flattenedVideos)
    }

    private var filteredHistoryCount: Int {
        historyVideos(from: displayedHistoryVideos).count
    }

    private func resetHistoryFilter() {
        historySearchQuery = ""
        historyDateBucket = .all
    }

    /// Filtered-to-empty state, distinct from no history at all (the latter
    /// renders `emptyLibraryView`). The identifier is a W15 literal —
    /// integrator: centralize it in `AccessibilityID.Library`.
    private var historyNoMatchesState: some View {
        LoadStateView(
            title: "No History Matches",
            systemImage: AppSymbol.search,
            message: "Try a different search or date range.",
            tone: .neutral,
            accessibilityID: AccessibilityID.Library.historyNoMatchesState
        )
        .padding(.top, DesignTokens.Spacing.lg)
    }

    /// Deletes exactly the videos currently shown under the active filter,
    /// through the existing per-item history delete path (local entry +
    /// open-list drop + resume-position cleanup), then resets the filter
    /// so the remaining unfiltered list is what the user sees next.
    /// Account-only rows have no local entry to delete and only leave this
    /// list until the next account refresh.
    private func deleteFilteredHistory() {
        for video in historyVideos(from: displayedHistoryVideos) {
            browseVM.removeHistoryItem(videoId: video.id)
        }
        resetHistoryFilter()
    }

    @ViewBuilder private func historyBucketTitle(_ bucket: LocalWatchHistoryDateBucket) -> some View {
        switch bucket {
        case .all:
            Text("All Dates", bundle: .module)
        case .today:
            Text("Today", bundle: .module)
        case .thisWeek:
            Text("This Week", bundle: .module)
        case .thisMonth:
            Text("This Month", bundle: .module)
        }
    }

    /// Search field + date-bucket picker + bulk-delete/clear actions for
    /// the History section. Accessibility identifiers below are W15
    /// literals — integrator: centralize them in `AccessibilityID.Library`
    /// (this change must not edit `AccessibilityID.swift`).
    @ViewBuilder private var historySearchControls: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                Image(systemName: AppSymbol.search)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Search history", text: $historySearchQuery)
                    #if !os(tvOS)
                .textFieldStyle(.roundedBorder)
                    #endif
                    #if os(iOS)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                #endif
                .accessibilityLabel(Text("Search history", bundle: .module))
                .accessibilityIdentifier(AccessibilityID.Library.historySearchField)
                if !historySearchQuery.isEmpty {
                    Button {
                        historySearchQuery = ""
                    } label: {
                        Image(systemName: AppSymbol.xmarkCircle)
                            .frame(
                                width: DesignTokens.Layout.minTapTarget,
                                height: DesignTokens.Layout.minTapTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Clear Search", bundle: .module))
                    .accessibilityIdentifier(AccessibilityID.Library.historyClearSearchButton)
                }
            }
            Picker("Date range", selection: $historyDateBucket) {
                ForEach(LocalWatchHistoryDateBucket.allCases, id: \.self) { bucket in
                    historyBucketTitle(bucket)
                        .tag(bucket)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel(Text("Date range", bundle: .module))
            .accessibilityIdentifier(AccessibilityID.Library.historyDateFilter)
            HStack {
                if isHistoryFilterActive {
                    Button(role: .destructive) {
                        showDeleteFilteredHistoryConfirm = true
                    } label: {
                        Label {
                            Text("Delete Matching", bundle: .module)
                        } icon: {
                            Image(systemName: "trash")
                        }
                        .font(DesignTokens.Typography.captionSemibold)
                        .frame(minHeight: DesignTokens.Layout.minTapTarget)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier(AccessibilityID.Library.historyDeleteMatchingButton)
                }
                Spacer()
                Button(role: .destructive) {
                    showClearHistoryConfirm = true
                } label: {
                    Label {
                        Text("Clear History", bundle: .module)
                    } icon: {
                        Image(systemName: "trash")
                    }
                    .font(DesignTokens.Typography.captionSemibold)
                    .frame(minHeight: DesignTokens.Layout.minTapTarget)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier(AccessibilityID.Library.clearHistoryButton)
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private var segmentSignInPrompt: some View {
        VStack(spacing: 16) {
            Image(systemName: AppSymbol.personCircleQuestion)
                .font(.system(size: emptyStateIconSize))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Sign in to see your \(selectedSection.rawValue.lowercased())")
                .font(DesignTokens.Typography.headline)
                .foregroundStyle(.secondary)
            NavigationLink {
                SignInView()
            } label: {
                Text("Sign In", bundle: .module)
                    .font(DesignTokens.Typography.buttonLabel)
                    .frame(minHeight: DesignTokens.Layout.minTapTarget)
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - LikedVideosContent
//
// Dedicated read-only "Liked videos" section backed by the system LL playlist.
// Reorder/delete are not exposed (PlaylistViewModel.canReorder is false for LL).

private struct LikedVideosContent: View {
    let api: InnerTubeAPI
    let onSelect: (Video) -> Void

    @Environment(SettingsStore.self) private var store
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.isLandscapeLayout) private var isLandscapeLayout
    @State private var vm: PlaylistViewModel

    init(api: InnerTubeAPI, onSelect: @escaping (Video) -> Void) {
        self.api = api
        self.onSelect = onSelect
        _vm = State(initialValue: PlaylistViewModel(api: api))
    }

    private var displayVideos: [Video] {
        vm.videos.filter { !store.settings.hideShorts || !$0.isShort }
    }

    /// UX-07: same regular-width two-column grid decision as the main
    /// Library content (see `LibraryView.usesLandscapeVideoGrid`).
    private var usesLandscapeVideoGrid: Bool {
        RegularWidthLayout.usesLandscapeVideoGrid(
            isRegularWidth: horizontalSizeClass == .regular,
            isLandscapeLayout: isLandscapeLayout
        )
    }

    var body: some View {
        Group {
            if vm.isLoading && vm.videos.isEmpty {
                LoadingStateView(accessibilityID: AccessibilityID.Library.likedLoadingIndicator)
            } else if let error = vm.error, vm.videos.isEmpty {
                LoadStateView(
                    title: "Could Not Load Liked Videos",
                    systemImage: AppSymbol.warning,
                    message: error.localizedDescription,
                    onRetry: {
                        vm.error = nil
                        vm.load(playlistId: "LL", refresh: true)
                    },
                    accessibilityID: AccessibilityID.Library.likedErrorState
                )
            } else if displayVideos.isEmpty {
                LoadStateView(
                    title: "No liked videos yet",
                    systemImage: AppSymbol.thumbsUp,
                    tone: .neutral,
                    accessibilityID: AccessibilityID.Library.likedEmptyState
                )
            } else {
                ScrollView {
                    VideoGridSection(
                        videos: displayVideos,
                        onSelect: onSelect,
                        loadMore: {
                            if let last = displayVideos.last {
                                vm.loadMoreIfNeeded(lastVideo: last)
                            }
                        }
                    )
                    .environment(\.isLandscapeLayout, usesLandscapeVideoGrid)
                    if vm.isLoading {
                        ProgressView {
                            Text("Loading…", bundle: .module)
                                .font(DesignTokens.Typography.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(DesignTokens.Spacing.lg)
                        .accessibilityIdentifier(AccessibilityID.Library.likedLoadingIndicator)
                    }
                }
                .refreshable { vm.load(playlistId: "LL", refresh: true) }
            }
        }
        .task { vm.load(playlistId: "LL") }
    }
}

// MARK: - LibraryBookmarksContent (W12)
//
// Account-free section: LibreTube-style bookmarks of any remote playlist by
// URL/ID, plus NewPipe-style guest-local playlists. Bookmarked remote
// playlists open in the existing `PlaylistView`; guest-local playlists hold
// only video IDs, so they render in `LocalPlaylistDetailView` below instead
// of `PlaylistView` (whose view model always performs a `VL…` browse fetch
// against the account API). No account call is made for local playlists.

private struct LibraryBookmarksContent: View {
    @Environment(\.innerTubeAPI) private var api
    @State private var bookmarksStore = PlaylistBookmarksStore.shared
    @State private var bookmarkInput = ""
    @State private var bookmarkInputError: String?
    @State private var newLocalPlaylistTitle = ""
    @State private var selectedBookmark: PlaylistBookmark?
    @State private var selectedLocalPlaylist: LocalPlaylist?
    @State private var renamingLocalPlaylist: LocalPlaylist?
    @State private var renameText = ""
    @State private var pendingLocalDeletion: LocalPlaylist?
    @State private var metadataFetchesInFlight: Set<String> = []
    #if !os(tvOS)
    // V4 playlist import/export (playlists/bookmarks sections only). The
    // accessibility identifiers for these controls are string literals —
    // integrator: centralize them in `AccessibilityID.Library`
    // (this change must not edit `AccessibilityID.swift`).
    @State private var showPlaylistImporter = false
    @State private var playlistImportPreview: PlaylistTransfer.Preview?
    @State private var playlistTransferError: String?
    @State private var playlistExportShare: PlaylistExportFile?
    @State private var playlistExportError: String?
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
                bookmarkSection
                localPlaylistsSection
            }
            .padding(.horizontal, DesignTokens.Spacing.lg)
            .padding(.vertical, DesignTokens.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("library.bookmarks.section")
        .navigationDestination(item: $selectedBookmark) { bookmark in
            PlaylistView(
                playlistId: bookmark.playlistId,
                playlistTitle: bookmark.title ?? bookmark.playlistId,
                api: api
            )
        }
        .navigationDestination(item: $selectedLocalPlaylist) { playlist in
            LocalPlaylistDetailView(store: bookmarksStore, playlistId: playlist.id)
        }
        .alert(
            "Rename Playlist",
            isPresented: Binding(
                get: { renamingLocalPlaylist != nil },
                set: { if !$0 { renamingLocalPlaylist = nil } }
            )
        ) {
            TextField("Playlist Name", text: $renameText)
            Button("Save") { applyRename() }
            Button("Cancel", role: .cancel) { renamingLocalPlaylist = nil }
        }
        .alert(
            "Delete Playlist?",
            isPresented: Binding(
                get: { pendingLocalDeletion != nil },
                set: { if !$0 { pendingLocalDeletion = nil } }
            ),
            presenting: pendingLocalDeletion
        ) { playlist in
            Button("Delete", role: .destructive) {
                bookmarksStore.deleteLocalPlaylist(id: playlist.id)
                pendingLocalDeletion = nil
            }
            Button("Cancel", role: .cancel) { pendingLocalDeletion = nil }
        } message: { playlist in
            Text(String(format: String(localized: "\"%@\" will be deleted.", bundle: .module), playlist.title))
        }
        // Best-effort metadata (title/cover) for bookmarks lacking it; re-runs
        // when the bookmarked ID set changes, never loops on metadata writes.
        .task(id: bookmarksStore.bookmarks.map(\.playlistId).joined(separator: ",")) {
            await fetchMissingBookmarkMetadata()
        }
        #if !os(tvOS)
        .modifier(
            PlaylistTransferModifier(
                showImporter: $showPlaylistImporter,
                preview: $playlistImportPreview,
                transferError: $playlistTransferError,
                store: bookmarksStore,
                onImportResult: handlePlaylistImportResult,
                onApplied: { playlistImportPreview = nil }
            )
        )
        .sheet(item: $playlistExportShare) { file in
            PlaylistExportShareView(file: file)
        }
        .alert(
            "Playlist Export Failed",
            isPresented: Binding(
                get: { playlistExportError != nil },
                set: { if !$0 { playlistExportError = nil } })
        ) {
            Button("OK", role: .cancel) { playlistExportError = nil }
        } message: {
            Text(playlistExportError ?? "")
        }
        #endif
    }

    // MARK: - Bookmarks

    private var bookmarkSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            Text("Bookmarked Playlists", bundle: .module)
                .font(DesignTokens.Typography.headline)
                .accessibilityIdentifier("library.bookmarks.title")
            Text("Save any playlist by URL or ID — no account needed.", bundle: .module)
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: DesignTokens.Spacing.sm) {
                TextField("Playlist URL or ID", text: $bookmarkInput)
                    #if !os(tvOS)
                .textFieldStyle(.roundedBorder)
                    #endif
                    #if os(iOS)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                #endif
                .onSubmit { addBookmarkFromInput() }
                .accessibilityLabel(Text("Playlist URL or ID", bundle: .module))
                .accessibilityIdentifier(AccessibilityID.Library.bookmarksAddField)
                Button("Add") { addBookmarkFromInput() }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBlank(bookmarkInput))
                    .accessibilityIdentifier(AccessibilityID.Library.bookmarksAddButton)
            }
            if let bookmarkInputError {
                Text(bookmarkInputError)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("library.bookmarks.addError")
            }

            if bookmarksStore.bookmarks.isEmpty {
                Text("No bookmarks yet", bundle: .module)
                    .font(DesignTokens.Typography.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, DesignTokens.Spacing.sm)
                    .accessibilityIdentifier("library.bookmarks.emptyState")
            } else {
                VStack(spacing: 0) {
                    ForEach(bookmarksStore.bookmarks) { bookmark in
                        bookmarkRow(bookmark)
                        Divider()
                    }
                }
                .accessibilityIdentifier("library.bookmarks.list")
            }
        }
    }

    private func bookmarkRow(_ bookmark: PlaylistBookmark) -> some View {
        HStack(spacing: DesignTokens.Spacing.md) {
            Button {
                selectedBookmark = bookmark
            } label: {
                HStack(spacing: DesignTokens.Spacing.md) {
                    bookmarkThumbnail(bookmark)
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                        Text(bookmark.title ?? bookmark.playlistId)
                            .font(DesignTokens.Typography.subheadlineSemibold)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(bookmark.playlistId)
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: DesignTokens.Spacing.sm)
                    Image(systemName: "chevron.right")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                Text(bookmark.title ?? bookmark.playlistId)
            )
            .accessibilityIdentifier("library.bookmarks.row.\(bookmark.playlistId)")
            .contextMenu {
                #if !os(tvOS)
                Button {
                    exportBookmarkedPlaylist(bookmark, format: .m3u)
                } label: {
                    Label("Export as M3U", systemImage: "square.and.arrow.up")
                }
                Button {
                    exportBookmarkedPlaylist(bookmark, format: .text)
                } label: {
                    Label("Export as Text List", systemImage: "square.and.arrow.up")
                }
                #endif
                Button(role: .destructive) {
                    bookmarksStore.removeBookmark(bookmark.playlistId)
                } label: {
                    Label("Remove Bookmark", systemImage: "trash")
                }
            }

            // Explicit button so removal never depends on swipe/context menus
            // (tvOS has no swipe actions).
            Button(role: .destructive) {
                bookmarksStore.removeBookmark(bookmark.playlistId)
            } label: {
                Image(systemName: "trash")
                    .frame(
                        width: DesignTokens.Layout.minTapTarget,
                        height: DesignTokens.Layout.minTapTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Remove bookmark", bundle: .module))
            .accessibilityIdentifier("library.bookmarks.remove.\(bookmark.playlistId)")
        }
        .padding(.vertical, DesignTokens.Spacing.sm)
        .frame(minHeight: DesignTokens.Layout.minTapTarget)
    }

    @ViewBuilder
    private func bookmarkThumbnail(_ bookmark: PlaylistBookmark) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: DesignTokens.Radius.thumbnail, style: .continuous)
                .fill(Color.secondary.opacity(0.15))
            if let thumbnailURL = bookmark.thumbnailURL {
                ThumbnailFillView(primaryURL: thumbnailURL)
            } else {
                Image(systemName: "list.bullet")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: 96, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.thumbnail, style: .continuous))
        .accessibilityHidden(true)
    }

    // MARK: - Local playlists

    private var localPlaylistsSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            Text("Local Playlists", bundle: .module)
                .font(DesignTokens.Typography.headline)
                .accessibilityIdentifier("library.localPlaylists.title")
            Text(
                "Playlists stored only on this device. Add videos by URL or ID from the playlist page.", bundle: .module
            )
            .font(DesignTokens.Typography.caption)
            .foregroundStyle(.secondary)

            HStack(spacing: DesignTokens.Spacing.sm) {
                TextField("New local playlist name", text: $newLocalPlaylistTitle)
                    #if !os(tvOS)
                .textFieldStyle(.roundedBorder)
                    #endif
                    .onSubmit { createLocalPlaylistFromInput() }
                    .accessibilityLabel(Text("New local playlist name", bundle: .module))
                    .accessibilityIdentifier("library.localPlaylists.createField")
                Button("Create") { createLocalPlaylistFromInput() }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBlank(newLocalPlaylistTitle))
                    .accessibilityIdentifier("library.localPlaylists.createButton")
            }

            #if !os(tvOS)
            playlistImportButtonRow
            #endif

            if bookmarksStore.localPlaylists.isEmpty {
                Text("No local playlists yet", bundle: .module)
                    .font(DesignTokens.Typography.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, DesignTokens.Spacing.sm)
                    .accessibilityIdentifier("library.localPlaylists.emptyState")
            } else {
                VStack(spacing: 0) {
                    ForEach(bookmarksStore.localPlaylists) { playlist in
                        localPlaylistRow(playlist)
                        Divider()
                    }
                }
                .accessibilityIdentifier("library.localPlaylists.list")
            }
        }
    }

    private func localPlaylistRow(_ playlist: LocalPlaylist) -> some View {
        HStack(spacing: DesignTokens.Spacing.md) {
            Button {
                selectedLocalPlaylist = playlist
            } label: {
                HStack(spacing: DesignTokens.Spacing.md) {
                    ZStack {
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.thumbnail, style: .continuous)
                            .fill(Color.secondary.opacity(0.15))
                        Image(systemName: "list.bullet")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(width: 96, height: 54)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                        Text(playlist.title)
                            .font(DesignTokens.Typography.subheadlineSemibold)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(
                            "\(playlist.videoIds.count) video\(playlist.videoIds.count == 1 ? "" : "s")",
                            bundle: .module
                        )
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                    Spacer(minLength: DesignTokens.Spacing.sm)
                    Image(systemName: "chevron.right")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                Text(playlist.title)
            )
            .accessibilityIdentifier("library.localPlaylists.row.\(playlist.id.uuidString)")
            .contextMenu {
                localPlaylistMenuActions(playlist)
            }

            Menu {
                localPlaylistMenuActions(playlist)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(
                        width: DesignTokens.Layout.minTapTarget,
                        height: DesignTokens.Layout.minTapTarget
                    )
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("Manage playlist", bundle: .module))
            .accessibilityIdentifier("library.localPlaylists.manage.\(playlist.id.uuidString)")
        }
        .padding(.vertical, DesignTokens.Spacing.sm)
        .frame(minHeight: DesignTokens.Layout.minTapTarget)
    }

    @ViewBuilder
    private func localPlaylistMenuActions(_ playlist: LocalPlaylist) -> some View {
        #if !os(tvOS)
        Button {
            exportLocalPlaylist(playlist, format: .m3u)
        } label: {
            Label("Export as M3U", systemImage: "square.and.arrow.up")
        }
        Button {
            exportLocalPlaylist(playlist, format: .text)
        } label: {
            Label("Export as Text List", systemImage: "square.and.arrow.up")
        }
        #endif
        Button {
            renameText = playlist.title
            renamingLocalPlaylist = playlist
        } label: {
            Label("Rename Playlist", systemImage: "pencil")
        }
        Button(role: .destructive) {
            pendingLocalDeletion = playlist
        } label: {
            Label("Delete Playlist", systemImage: "trash")
        }
    }

    // MARK: - Actions

    private func addBookmarkFromInput() {
        guard let playlistId = YouTubeLinkHandler.playlistID(from: bookmarkInput) else {
            bookmarkInputError = "Enter a valid YouTube playlist URL or ID."
            return
        }
        bookmarkInputError = nil
        bookmarkInput = ""
        // Deduped by the store; metadata loads via the `.task(id:)` above.
        bookmarksStore.addBookmark(playlistId: playlistId)
    }

    private func createLocalPlaylistFromInput() {
        guard let playlist = bookmarksStore.createLocalPlaylist(title: newLocalPlaylistTitle) else { return }
        newLocalPlaylistTitle = ""
        selectedLocalPlaylist = playlist
    }

    private func applyRename() {
        guard let playlist = renamingLocalPlaylist else { return }
        bookmarksStore.renameLocalPlaylist(id: playlist.id, title: renameText)
        renamingLocalPlaylist = nil
    }

    private func isBlank(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // Playlist export/import actions (V4) live in the
    // `LibraryBookmarksContent` extension at the bottom of this file, so
    // this struct stays under the type-body-length lint limit.

    // MARK: - Bookmark metadata (best-effort)

    private func fetchMissingBookmarkMetadata() async {
        for bookmark in bookmarksStore.bookmarks
        where bookmark.title == nil || bookmark.thumbnailURL == nil {
            await fetchBookmarkMetadata(playlistId: bookmark.playlistId)
        }
    }

    private func fetchBookmarkMetadata(playlistId: String) async {
        guard !metadataFetchesInFlight.contains(playlistId) else { return }
        metadataFetchesInFlight.insert(playlistId)
        defer { metadataFetchesInFlight.remove(playlistId) }
        guard let group = try? await api.fetchPlaylistVideos(playlistId: playlistId) else { return }
        let coverURL = group.playlistDetails?.thumbnailURL ?? group.videos.first?.thumbnailURL
        bookmarksStore.updateBookmarkMetadata(
            playlistId: playlistId,
            title: group.playlistDetails?.title,
            thumbnailURL: coverURL
        )
    }
}

// MARK: - LocalPlaylistDetailView (W12)

/// Simple local-only playlist page for guest-local playlists. Videos are
/// known only by ID, so rows show the ID as title and the standard
/// `hqdefault` thumbnail; tapping plays through the shared queue/player
/// routing exactly like `PlaylistView` rows. Removal uses an explicit
/// button (plus context menu) so it works on tvOS.
private struct LocalPlaylistDetailView: View {
    let store: PlaylistBookmarksStore
    let playlistId: UUID

    @Environment(\.innerTubeAPI) private var api
    @State private var newVideoInput = ""
    @State private var addVideoError: String?
    @State private var selectedVideo: Video?
    #if os(iOS)
    @Environment(PlayerRouter.self) private var playerRouter
    #endif

    private var playlist: LocalPlaylist? {
        store.localPlaylist(id: playlistId)
    }

    private var videos: [Video] {
        guard let playlist else { return [] }
        return playlist.videoIds.enumerated().map { index, videoId in
            videoStub(videoId: videoId, index: index)
        }
    }

    var body: some View {
        Group {
            if let playlist {
                content(playlist: playlist)
            } else {
                Text("This playlist no longer exists.", bundle: .module)
                    .font(DesignTokens.Typography.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(playlist?.title ?? "Local Playlist")
        #if !os(iOS)
        .navigationDestination(item: $selectedVideo) { video in
            PlayerView(video: video, api: api)
        }
        #endif
    }

    @ViewBuilder
    private func content(playlist: LocalPlaylist) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                addVideoSection

                if videos.isEmpty {
                    Text("No videos yet. Add one above by URL or ID.", bundle: .module)
                        .font(DesignTokens.Typography.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, DesignTokens.Spacing.sm)
                        .accessibilityIdentifier("library.localPlaylist.emptyState")
                } else {
                    Button {
                        openVideo(at: 0)
                    } label: {
                        Label("Play All", systemImage: "play.fill")
                            .font(DesignTokens.Typography.buttonLabel)
                            .frame(minHeight: DesignTokens.Layout.minTapTarget)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("library.localPlaylist.playAllButton")

                    VStack(spacing: 0) {
                        ForEach(Array(videos.enumerated()), id: \.offset) { index, video in
                            videoRow(video: video, index: index)
                            Divider()
                        }
                    }
                    .accessibilityIdentifier("library.localPlaylist.list")
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.lg)
            .padding(.vertical, DesignTokens.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("library.localPlaylist.feed")
    }

    private var addVideoSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                TextField("Video URL or ID", text: $newVideoInput)
                    #if !os(tvOS)
                .textFieldStyle(.roundedBorder)
                    #endif
                    #if os(iOS)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                #endif
                .onSubmit { addVideoFromInput() }
                .accessibilityLabel(Text("Video URL or ID", bundle: .module))
                .accessibilityIdentifier(AccessibilityID.Library.localPlaylistAddField)
                Button("Add") { addVideoFromInput() }
                    .buttonStyle(.borderedProminent)
                    .disabled(newVideoInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier(AccessibilityID.Library.localPlaylistAddButton)
            }
            if let addVideoError {
                Text(addVideoError)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("library.localPlaylist.addError")
            }
        }
    }

    private func videoRow(video: Video, index: Int) -> some View {
        HStack(spacing: DesignTokens.Spacing.md) {
            Button {
                openVideo(at: index)
            } label: {
                HStack(spacing: DesignTokens.Spacing.md) {
                    ZStack {
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.thumbnail, style: .continuous)
                            .fill(Color.secondary.opacity(0.15))
                        if let thumbnailURL = video.thumbnailURL {
                            ThumbnailFillView(primaryURL: thumbnailURL)
                        }
                    }
                    .frame(width: 96, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.thumbnail, style: .continuous))
                    .accessibilityHidden(true)
                    Text(video.title)
                        .font(DesignTokens.Typography.subheadlineSemibold)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: DesignTokens.Spacing.sm)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(video.title))
            .accessibilityIdentifier("library.localPlaylist.row.\(video.id)")
            .contextMenu {
                Button(role: .destructive) {
                    store.removeVideo(video.id, from: playlistId)
                } label: {
                    Label("Remove from Playlist", systemImage: "trash")
                }
            }

            Button(role: .destructive) {
                store.removeVideo(video.id, from: playlistId)
            } label: {
                Image(systemName: "trash")
                    .frame(
                        width: DesignTokens.Layout.minTapTarget,
                        height: DesignTokens.Layout.minTapTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Remove from playlist", bundle: .module))
            .accessibilityIdentifier("library.localPlaylist.remove.\(video.id)")
        }
        .padding(.vertical, DesignTokens.Spacing.sm)
        .frame(minHeight: DesignTokens.Layout.minTapTarget)
    }

    private func videoStub(videoId: String, index: Int) -> Video {
        var video = Video(
            id: videoId,
            title: videoId,
            channelTitle: "",
            playlistId: "local-\(playlistId.uuidString)",
            playlistIndex: index
        )
        video.thumbnailURL = video.highQualityThumbnailURL
        return video
    }

    private func addVideoFromInput() {
        guard let videoId = YouTubeLinkHandler.videoID(from: newVideoInput) else {
            addVideoError = "Enter a valid YouTube video URL or ID."
            return
        }
        guard !store.contains(videoId, inLocalPlaylist: playlistId) else {
            addVideoError = "That video is already in this playlist."
            return
        }
        addVideoError = nil
        newVideoInput = ""
        store.addVideo(videoId, to: playlistId)
    }

    private func openVideo(at index: Int) {
        let captured = videos
        guard captured.indices.contains(index) else { return }
        Task { @MainActor in
            await CurrentQueueStore.shared.replaceAll(with: captured)
            let toPlay = await CurrentQueueStore.shared.videoAt(index: index) ?? captured[index]
            #if os(iOS)
            playerRouter.open(video: toPlay, api: api)
            #else
            selectedVideo = toPlay
            #endif
        }
    }
}

// MARK: - SubscriptionImportPreviewView (V3)

#if !os(tvOS)
extension UTType {
    /// OPML subscription files have no predefined system type.
    static var subscriptionsOPML: UTType { UTType(filenameExtension: "opml") ?? .xml }
}

/// File importer + preview sheet + error alert for subscription import,
/// extracted as its own modifier so `LibraryView.body` stays within the
/// type-checker's limits (the file already hosts several sections).
private struct SubscriptionTransferModifier: ViewModifier {
    @Binding var showImporter: Bool
    @Binding var preview: SubscriptionTransfer.Preview?
    @Binding var transferError: String?
    let onImportResult: (Result<URL, Error>) -> Void
    let onApplied: () -> Void

    func body(content: Content) -> some View {
        content
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.commaSeparatedText, .xml, .plainText, .subscriptionsOPML]
            ) { result in
                onImportResult(result)
            }
            .sheet(
                isPresented: Binding(
                    get: { preview != nil },
                    set: { if !$0 { preview = nil } })
            ) {
                if let preview {
                    SubscriptionImportPreviewView(preview: preview, onApplied: onApplied)
                }
            }
            .alert(
                "Subscription Import Failed",
                isPresented: Binding(
                    get: { transferError != nil },
                    set: { if !$0 { transferError = nil } })
            ) {
                Button("OK", role: .cancel) { transferError = nil }
            } message: {
                Text(transferError ?? "")
            }
    }
}

// swiftlint:disable raw_accessibility_identifier
/// Preview sheet shown before any subscription is applied. Apply mirrors
/// `ChannelView` exactly: signed-in imports call
/// `InnerTubeAPI.subscribe(channelId:)` per channel; signed-out imports
/// follow via `LocalSubscriptionStore`. `@handle` candidates are resolved
/// first through `InnerTubeAPI.resolveChannelHandle`. Per-item failures
/// are collected and reported instead of aborting the whole import.
/// Accessibility identifiers below are literals — integrator: centralize
/// them in `AccessibilityID.Library`.
private struct SubscriptionImportPreviewView: View {
    @Environment(AuthService.self) private var auth
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.dismiss) private var dismiss

    let preview: SubscriptionTransfer.Preview
    let onApplied: () -> Void

    @State private var isApplying = false
    @State private var completedCount = 0
    @State private var importedCount = 0
    @State private var failures: [String] = []
    @State private var didApply = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Import Subscriptions", bundle: .module)
                    .font(DesignTokens.Typography.headline)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .disabled(isApplying)
                    .accessibilityIdentifier(AccessibilityID.Library.subscriptionsImportCancelButton)
            }
            .padding(.horizontal)
            .padding(.vertical, DesignTokens.Spacing.sm)

            Text(
                "\(preview.toImport.count) to import · \(preview.alreadySubscribed.count) already subscribed · \(preview.skipped.count) skipped"
            )
            .font(DesignTokens.Typography.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .accessibilityIdentifier(AccessibilityID.Library.subscriptionsImportSummary)

            if isApplying {
                HStack(spacing: DesignTokens.Spacing.sm) {
                    ProgressView(value: Double(completedCount), total: Double(max(preview.toImport.count, 1)))
                    Text("Importing \(completedCount) of \(preview.toImport.count)…")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal)
                .padding(.vertical, DesignTokens.Spacing.sm)
                .accessibilityIdentifier(AccessibilityID.Library.subscriptionsImportProgress)
            }

            List {
                if !preview.toImport.isEmpty {
                    Section("To Import (\(preview.toImport.count))") {
                        ForEach(preview.toImport) { candidate in
                            candidateRow(candidate)
                        }
                    }
                }
                if !preview.alreadySubscribed.isEmpty {
                    Section("Already Subscribed (\(preview.alreadySubscribed.count))") {
                        ForEach(preview.alreadySubscribed) { candidate in
                            candidateRow(candidate)
                        }
                    }
                }
                if !preview.skipped.isEmpty {
                    Section("Skipped (\(preview.skipped.count))") {
                        ForEach(Array(preview.skipped.enumerated()), id: \.offset) { _, skipped in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(skipped.source.isEmpty ? skipped.reason : skipped.source)
                                    .font(DesignTokens.Typography.caption)
                                    .lineLimit(2)
                                Text(skipped.reason)
                                    .font(DesignTokens.Typography.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if didApply {
                    Section("Result") {
                        Text("Imported \(importedCount) subscription\(importedCount == 1 ? "" : "s").")
                            .font(DesignTokens.Typography.subheadline)
                        ForEach(Array(failures.enumerated()), id: \.offset) { _, failure in
                            Text(failure)
                                .font(DesignTokens.Typography.caption)
                                .foregroundStyle(.red)
                        }
                    }
                    .accessibilityIdentifier(AccessibilityID.Library.subscriptionsImportResult)
                }
            }

            if didApply {
                Button("Done") {
                    onApplied()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .padding(.bottom, DesignTokens.Spacing.md)
                .accessibilityIdentifier(AccessibilityID.Library.subscriptionsImportDoneButton)
            } else {
                Button("Import \(preview.toImport.count) Subscription\(preview.toImport.count == 1 ? "" : "s")") {
                    apply()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isApplying || preview.toImport.isEmpty)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .padding(.bottom, DesignTokens.Spacing.md)
                .accessibilityIdentifier(AccessibilityID.Library.subscriptionsImportApplyButton)
            }
        }
        .accessibilityIdentifier(AccessibilityID.Library.subscriptionsImportPreview)
    }

    private func candidateRow(_ candidate: SubscriptionTransfer.Candidate) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(candidate.displayName)
                .font(DesignTokens.Typography.subheadlineSemibold)
                .lineLimit(2)
            Text(candidate.channelId ?? candidate.handle ?? "")
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func resolvedChannelID(for candidate: SubscriptionTransfer.Candidate) async throws -> String {
        if let channelId = candidate.channelId { return channelId }
        guard let handle = candidate.handle else {
            throw APIError.unavailable("This entry has no channel ID or handle.")
        }
        let resolved = try await api.resolveChannelHandle(handle)
        guard SubscriptionTransfer.isValidChannelID(resolved) else {
            throw APIError.unavailable("Couldn't resolve \(handle) to a channel.")
        }
        return resolved
    }

    private func apply() {
        guard !isApplying, !didApply else { return }
        isApplying = true
        completedCount = 0
        Task { @MainActor in
            var succeeded = 0
            var collectedFailures: [String] = []
            for candidate in preview.toImport {
                do {
                    let channelId = try await resolvedChannelID(for: candidate)
                    if auth.isSignedIn {
                        try await api.subscribe(channelId: channelId)
                    } else {
                        await LocalSubscriptionStore.shared.follow(
                            LocalChannel(id: channelId, title: candidate.displayName))
                    }
                    succeeded += 1
                } catch {
                    collectedFailures.append("\(candidate.displayName): \(error.localizedDescription)")
                }
                completedCount += 1
            }
            importedCount = succeeded
            failures = collectedFailures
            didApply = true
            isApplying = false
        }
    }
}
// swiftlint:enable raw_accessibility_identifier
#endif

// MARK: - Playlist import/export (V4)

#if !os(tvOS)
extension UTType {
    /// M3U playlist files have no predefined system type.
    static var playlistM3U: UTType { UTType(filenameExtension: "m3u") ?? .plainText }
    static var playlistM3U8: UTType { UTType(filenameExtension: "m3u8") ?? .plainText }
}

private enum PlaylistExportFormat {
    case m3u
    case text
}

/// Playlist export/import actions for `LibraryBookmarksContent` (V4).
/// Export writes a temp file (M3U or plain-text URLs) and hands it to the
/// share sheet via `ShareLink`, mirroring the subscription export above.
/// Guest-local entries are known by ID only; bookmarked remote playlists
/// are fetched page-by-page (`fetchPlaylistVideos` continuations,
/// cycle-guarded) so titles/durations ride along. Import parses the
/// picked file into a preview; applying it lives in
/// `PlaylistImportPreviewView` (guest bulk-create, or — signed in only —
/// the account create+add path Library already uses).
private extension LibraryBookmarksContent {
    // swiftlint:disable raw_accessibility_identifier
    var playlistImportButtonRow: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                Button {
                    showPlaylistImporter = true
                } label: {
                    Label("Import Playlist", systemImage: "square.and.arrow.down")
                        .font(DesignTokens.Typography.captionSemibold)
                        .frame(minHeight: DesignTokens.Layout.minTapTarget)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(Text("Import Playlist", bundle: .module))
                .accessibilityIdentifier("library.localPlaylists.importButton")
                Spacer()
            }
            Text("Import an M3U or text URL list as a new playlist.", bundle: .module)
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(.secondary)
        }
    }
    // swiftlint:enable raw_accessibility_identifier

    func exportLocalPlaylist(_ playlist: LocalPlaylist, format: PlaylistExportFormat) {
        presentPlaylistExport(
            entries: PlaylistTransfer.exportEntries(from: playlist),
            baseName: playlist.title,
            format: format)
    }

    func exportBookmarkedPlaylist(_ bookmark: PlaylistBookmark, format: PlaylistExportFormat) {
        Task { @MainActor in
            do {
                var videos: [Video] = []
                var token: String?
                var seenTokens = Set<String>()
                while true {
                    let group = try await api.fetchPlaylistVideos(
                        playlistId: bookmark.playlistId, continuationToken: token)
                    videos.append(contentsOf: group.videos)
                    guard let next = group.nextPageToken, !next.isEmpty,
                        seenTokens.insert(next).inserted
                    else { break }
                    token = next
                }
                presentPlaylistExport(
                    entries: PlaylistTransfer.exportEntries(from: videos),
                    baseName: bookmark.title ?? bookmark.playlistId,
                    format: format)
            } catch {
                playlistExportError = error.localizedDescription
            }
        }
    }

    func presentPlaylistExport(
        entries: [PlaylistTransfer.ExportEntry], baseName: String, format: PlaylistExportFormat
    ) {
        let content =
            format == .m3u
            ? PlaylistTransfer.exportM3U(entries: entries)
            : PlaylistTransfer.exportPlainText(entries: entries)
        let fileName = playlistExportFileName(baseName: baseName, format: format)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            playlistExportShare = PlaylistExportFile(url: url, fileName: fileName)
        } catch {
            playlistExportError = error.localizedDescription
        }
    }

    func playlistExportFileName(baseName: String, format: PlaylistExportFormat) -> String {
        let masked = String(baseName.map { $0.isLetter || $0.isNumber ? $0 : "-" })
        let stem = String(masked.trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(60))
        let safeStem = stem.isEmpty ? "playlist" : stem
        return "TufeinTube-\(safeStem).\(format == .m3u ? "m3u" : "txt")"
    }

    func handlePlaylistImportResult(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let didStart = url.startAccessingSecurityScopedResource()
            defer {
                if didStart { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try Data(contentsOf: url)
                let parsed = try PlaylistTransfer.parse(data: data)
                playlistImportPreview = PlaylistTransfer.preview(parsed)
            } catch {
                playlistTransferError = error.localizedDescription
            }
        case .failure(let error):
            if (error as? CocoaError)?.code == .userCancelled { return }
            playlistTransferError = error.localizedDescription
        }
    }
}

/// A written export temp file awaiting the share sheet.
private struct PlaylistExportFile: Identifiable {
    let url: URL
    let fileName: String

    var id: String { url.absoluteString }
}

// swiftlint:disable raw_accessibility_identifier
/// File importer + preview sheet + error alert for playlist import,
/// extracted as its own modifier (mirroring `SubscriptionTransferModifier`)
/// so the bookmarks section body stays within the type-checker's limits.
private struct PlaylistTransferModifier: ViewModifier {
    @Binding var showImporter: Bool
    @Binding var preview: PlaylistTransfer.Preview?
    @Binding var transferError: String?
    let store: PlaylistBookmarksStore
    let onImportResult: (Result<URL, Error>) -> Void
    let onApplied: () -> Void

    func body(content: Content) -> some View {
        content
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.plainText, .playlistM3U, .playlistM3U8]
            ) { result in
                onImportResult(result)
            }
            .sheet(
                isPresented: Binding(
                    get: { preview != nil },
                    set: { if !$0 { preview = nil } })
            ) {
                if let preview {
                    PlaylistImportPreviewView(preview: preview, store: store, onApplied: onApplied)
                }
            }
            .alert(
                "Playlist Import Failed",
                isPresented: Binding(
                    get: { transferError != nil },
                    set: { if !$0 { transferError = nil } })
            ) {
                Button("OK", role: .cancel) { transferError = nil }
            } message: {
                Text(transferError ?? "")
            }
    }
}

/// Preview sheet shown before any playlist is created. The name prompt and
/// destination picker sit above the parsed/skipped lists. Applying mirrors
/// the existing creation paths exactly:
///   • On This Device (always available): one bulk
///     `PlaylistBookmarksStore.createLocalPlaylist(title:videoIds:)` call.
///   • YouTube Account (signed in only): the Library UI's own creation —
///     `createPlaylist(title:videoIds: [])` — followed by per-video
///     `addToPlaylist(playlistId:videoId:)` so failures are reported
///     per item instead of aborting the whole import (the subscription
///     preview's apply loop, same pattern).
/// Accessibility identifiers below are literals — integrator: centralize
/// them in `AccessibilityID.Library`.
private struct PlaylistImportPreviewView: View {
    @Environment(AuthService.self) private var auth
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.dismiss) private var dismiss

    let preview: PlaylistTransfer.Preview
    let store: PlaylistBookmarksStore
    let onApplied: () -> Void

    private enum Destination {
        case local
        case account
    }

    @State private var playlistName = "Imported Playlist"
    @State private var destination: Destination = .local
    @State private var isApplying = false
    @State private var completedCount = 0
    @State private var importedCount = 0
    @State private var failures: [String] = []
    @State private var resultMessage: String?
    @State private var didApply = false

    private var trimmedName: String {
        playlistName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Import Playlist", bundle: .module)
                    .font(DesignTokens.Typography.headline)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .disabled(isApplying)
                    .accessibilityIdentifier(AccessibilityID.Library.playlistsImportCancelButton)
            }
            .padding(.horizontal)
            .padding(.vertical, DesignTokens.Spacing.sm)

            Text(
                "\(preview.toImport.count) videos to import · \(preview.duplicateCount) duplicates removed · \(preview.skipped.count) skipped"
            )
            .font(DesignTokens.Typography.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .accessibilityIdentifier(AccessibilityID.Library.playlistsImportSummary)

            if !didApply {
                TextField("Playlist Name", text: $playlistName)
                    .textFieldStyle(.roundedBorder)
                    .disabled(isApplying)
                    .accessibilityLabel(Text("Playlist Name", bundle: .module))
                    .accessibilityIdentifier(AccessibilityID.Library.playlistsImportNameField)
                    .padding(.horizontal)
                    .padding(.top, DesignTokens.Spacing.sm)

                if auth.isSignedIn {
                    Picker("Import destination", selection: $destination) {
                        Text("On This Device", bundle: .module).tag(Destination.local)
                        Text("YouTube Account", bundle: .module).tag(Destination.account)
                    }
                    .pickerStyle(.segmented)
                    .disabled(isApplying)
                    .accessibilityLabel(Text("Import destination", bundle: .module))
                    .accessibilityIdentifier(AccessibilityID.Library.playlistsImportDestinationPicker)
                    .padding(.horizontal)
                    .padding(.top, DesignTokens.Spacing.sm)
                }
            }

            if isApplying {
                HStack(spacing: DesignTokens.Spacing.sm) {
                    ProgressView(value: Double(completedCount), total: Double(max(preview.toImport.count, 1)))
                    Text("Importing \(completedCount) of \(preview.toImport.count)…")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal)
                .padding(.vertical, DesignTokens.Spacing.sm)
                .accessibilityIdentifier(AccessibilityID.Library.playlistsImportProgress)
            }

            List {
                if !preview.toImport.isEmpty {
                    Section("Videos (\(preview.toImport.count))") {
                        ForEach(preview.toImport) { candidate in
                            candidateRow(candidate)
                        }
                    }
                }
                if !preview.skipped.isEmpty {
                    Section("Skipped (\(preview.skipped.count))") {
                        ForEach(Array(preview.skipped.enumerated()), id: \.offset) { _, skipped in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(skipped.source.isEmpty ? skipped.reason : skipped.source)
                                    .font(DesignTokens.Typography.caption)
                                    .lineLimit(2)
                                Text(skipped.reason)
                                    .font(DesignTokens.Typography.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if didApply {
                    Section("Result") {
                        if let resultMessage {
                            Text(resultMessage)
                                .font(DesignTokens.Typography.subheadline)
                        }
                        ForEach(Array(failures.enumerated()), id: \.offset) { _, failure in
                            Text(failure)
                                .font(DesignTokens.Typography.caption)
                                .foregroundStyle(.red)
                        }
                    }
                    .accessibilityIdentifier(AccessibilityID.Library.playlistsImportResult)
                }
            }

            if didApply {
                Button("Done") {
                    onApplied()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .padding(.bottom, DesignTokens.Spacing.md)
                .accessibilityIdentifier(AccessibilityID.Library.playlistsImportDoneButton)
            } else {
                Button("Import \(preview.toImport.count) Video\(preview.toImport.count == 1 ? "" : "s")") {
                    apply()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isApplying || preview.toImport.isEmpty || trimmedName.isEmpty)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .padding(.bottom, DesignTokens.Spacing.md)
                .accessibilityIdentifier(AccessibilityID.Library.playlistsImportApplyButton)
            }
        }
        .accessibilityIdentifier(AccessibilityID.Library.playlistsImportPreview)
    }

    private func candidateRow(_ candidate: PlaylistTransfer.Candidate) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(candidate.displayTitle)
                .font(DesignTokens.Typography.subheadlineSemibold)
                .lineLimit(2)
            Text(candidate.videoId)
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func apply() {
        guard !isApplying, !didApply, !trimmedName.isEmpty, !preview.toImport.isEmpty else { return }
        let name = trimmedName
        let target = destination
        isApplying = true
        completedCount = 0
        Task { @MainActor in
            var succeeded = 0
            var collectedFailures: [String] = []
            var message: String?
            switch target {
            case .local:
                // Bulk create: one store call, one persist.
                if store.createLocalPlaylist(title: name, videoIds: preview.toImport.map(\.videoId)) != nil {
                    succeeded = preview.toImport.count
                    message =
                        "Imported \(succeeded) video\(succeeded == 1 ? "" : "s") into \"\(name)\" on this device."
                } else {
                    collectedFailures.append("Couldn't create the local playlist.")
                    message = "No playlist was created."
                }
                completedCount = preview.toImport.count
            case .account:
                do {
                    guard auth.isSignedIn else {
                        throw APIError.unavailable("Sign in to import into a YouTube playlist.")
                    }
                    // Mirrors LibraryView.createEmptyPlaylist exactly, then
                    // adds per video so each failure is reported by name.
                    guard let playlistId = try await api.createPlaylist(title: name, videoIds: []),
                        !playlistId.isEmpty
                    else {
                        throw APIError.unavailable("Playlist could not be created.")
                    }
                    for candidate in preview.toImport {
                        do {
                            try await api.addToPlaylist(playlistId: playlistId, videoId: candidate.videoId)
                            succeeded += 1
                        } catch {
                            collectedFailures.append(
                                "\(candidate.displayTitle): \(error.localizedDescription)")
                        }
                        completedCount += 1
                    }
                    NotificationCenter.default.post(
                        name: .playlistsDidChange, object: nil, userInfo: ["playlistId": playlistId])
                    message =
                        "Imported \(succeeded) of \(preview.toImport.count) videos into account playlist \"\(name)\"."
                } catch {
                    collectedFailures.append(error.localizedDescription)
                    message =
                        "No account playlist was created. Import again and choose \"On This Device\" to keep it locally."
                    completedCount = preview.toImport.count
                }
            }
            importedCount = succeeded
            failures = collectedFailures
            resultMessage = message
            didApply = true
            isApplying = false
        }
    }
}

/// Share sheet for a written playlist export file. The file is written to
/// the temp directory by the row menu actions before this sheet appears,
/// mirroring the subscription export's temp-file + `ShareLink` pattern.
private struct PlaylistExportShareView: View {
    let file: PlaylistExportFile

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: DesignTokens.Spacing.md) {
            Text(file.fileName)
                .font(DesignTokens.Typography.headline)
                .lineLimit(1)
            ShareLink(item: file.url) {
                Label("Share", systemImage: AppSymbol.share)
                    .font(DesignTokens.Typography.buttonLabel)
                    .frame(minHeight: DesignTokens.Layout.minTapTarget)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel(Text("Share playlist file", bundle: .module))
            .accessibilityIdentifier(AccessibilityID.Library.playlistsExportShareButton)

            Button("Cancel", role: .cancel) { dismiss() }
                .accessibilityIdentifier(AccessibilityID.Library.playlistsExportCancelButton)
        }
        .padding(DesignTokens.Spacing.lg)
        .accessibilityIdentifier(AccessibilityID.Library.playlistsExportSheet)
    }
}
// swiftlint:enable raw_accessibility_identifier
#endif
