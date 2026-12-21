import SmartTubeIOSCore
import SwiftUI

// MARK: - LibraryView
//
// Shows subscriptions, playlists, watch history and liked videos for the
// signed-in account.  Mirrors the Android launcher activities for
// Subscriptions, Playlists, History and Channels.

public struct LibraryView: View {  // swiftlint:disable:this type_body_length
    @Environment(AuthService.self) var auth
    @Environment(BrowseViewModel.self) var browseVM
    @Environment(\.innerTubeAPI) var api
    @Environment(SettingsStore.self) var store
    @Environment(\.appTheme) var appTheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.isLandscapeLayout) private var isLandscapeLayout
    @State var selectedSection: LibrarySection = .subscriptions
    @State private var selectedVideo: Video?
    @State var selectedPlaylist: Video?
    @State private var channelDestination: ChannelDestination?
    @State private var scrollStore = ScrollOffsetStore()
    @State private var savedScrollOffset: CGFloat? = nil
    @State private var restoreOffset: CGFloat? = nil
    @State var queueVideosCount: Int = 0
    @State var showQueueManagement = false
    @State private var showCreatePlaylist = false
    @State private var newPlaylistTitle = ""
    @State private var isCreatingPlaylist = false
    @State private var createPlaylistError: String?
    @State var showClearHistoryConfirm = false
    @State var historySearchQuery = ""
    @State var historyDateBucket: LocalWatchHistoryDateBucket = .all
    @State var showDeleteFilteredHistoryConfirm = false
    #if !os(tvOS)
    // V3 subscription import/export (subscriptions section only). The
    // accessibility identifiers for these controls are string literals —
    // integrator: centralize them in `AccessibilityID.Library`
    // (this change must not edit `AccessibilityID.swift`).
    @State var showSubscriptionImporter = false
    @State var subscriptionImportPreview: SubscriptionTransfer.Preview?
    @State var subscriptionExportOPMLURL: URL?
    @State var subscriptionExportCSVURL: URL?
    @State var subscriptionTransferError: String?
    #endif
    @State private var networkMonitor = NetworkStatusMonitor.shared
    @State private var reconnectRetryPolicy = ReconnectRetryPolicy()
    @ScaledMetric(relativeTo: .largeTitle) private var emptyStateIconSize: CGFloat = 56
    @ScaledMetric(relativeTo: .body) private var newPlaylistGlyphSize: CGFloat = 16
    @ScaledMetric(relativeTo: .title2) var currentQueueIconSize: CGFloat = 22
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
