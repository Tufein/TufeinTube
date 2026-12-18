import SmartTubeIOSCore
import SwiftUI

// MARK: - BrowseView
//
// Main home feed.  Mirrors the Android `BrowseFragment`.

public struct BrowseView: View {
    @Environment(BrowseViewModel.self) private var vm
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var settings
    @Environment(\.innerTubeAPI) private var api
    @State private var selectedVideo: Video?
    @State private var selectedPlaylist: Video?
    @State private var shortsPresentation: ShortsPresentation?
    @State private var channelDestination: ChannelDestination?
    @State private var showSignIn = false
    @State private var networkMonitor = NetworkStatusMonitor.shared
    @State private var reconnectRetryPolicy = ReconnectRetryPolicy()
    @ScaledMetric(relativeTo: .largeTitle) private var emptyStateIconSize: CGFloat = 60
    @ScaledMetric(relativeTo: .title2) private var guestBannerIconSize: CGFloat = 22
    #if os(iOS)
    @Environment(PlayerRouter.self) private var playerRouter
    #endif

    public init() {}

    public var body: some View {
        Group {
            if vm.isLoading && vm.videoGroups.isEmpty {
                LoadingStateView(accessibilityID: AccessibilityID.Browse.loadingIndicator)
            } else if let error = vm.error, vm.videoGroups.isEmpty {
                LoadStateView(
                    title: "Couldn't Load Feed",
                    systemImage: AppSymbol.warning,
                    message: error.localizedDescription,
                    onRetry: { retryLoad() },
                    onDismiss: { vm.error = nil },
                    accessibilityID: AccessibilityID.Browse.errorState
                )
            } else if vm.videoGroups.isEmpty && !vm.isLoading {
                emptyState
            } else {
                content
            }
        }
        .navigationTitle(vm.currentSection.title)
        .toolbar { sectionPicker }
        #if !os(iOS) && !os(macOS)
        .fullScreenCover(item: $selectedVideo) { video in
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
        #if !os(macOS)
        .fullScreenCover(item: $shortsPresentation) { target in
            ShortsPlayerView(videos: target.videos, startIndex: target.startIndex, api: api)
        }
        #endif
        .sheet(isPresented: $showSignIn) { SignInView() }
        .safeAreaInset(edge: .top, spacing: 0) {
            NetworkStatusBanner(monitor: networkMonitor)
        }
        .onAppear {
            networkMonitor.start()
            vm.setSettingsProvider(settings)
            vm.updateDisplaySettings(settings.settings)
            if vm.videoGroups.isEmpty && vm.error == nil { vm.loadContent() }
        }
        .onChange(of: settings.settings.hideShorts) { _, _ in
            vm.updateDisplaySettings(settings.settings)
        }
        .onChange(of: settings.settings.contentFiltersEnabled) { _, _ in
            vm.updateDisplaySettings(settings.settings)
        }
        .onChange(of: settings.settings.blockedKeywords) { _, _ in
            vm.updateDisplaySettings(settings.settings)
        }
        .onChange(of: settings.settings.blockedChannels) { _, _ in
            vm.updateDisplaySettings(settings.settings)
        }
        .onChange(of: settings.settings.safeModeEnabled) { _, _ in
            vm.updateDisplaySettings(settings.settings)
        }
        .onDisappear {
            networkMonitor.stop()
        }
        .onChange(of: networkMonitor.isOnline) { wasOnline, isOnline in
            guard !wasOnline, isOnline else { return }
            retryFeedAfterReconnect()
        }
        .refreshable {
            vm.error = nil
            vm.loadContent(refresh: true)
        }
    }

    private func retryLoad() {
        vm.error = nil
        vm.loadContent(refresh: true)
    }

    /// Auto-retry the current load exactly once per offline → online transition.
    /// Skips while a load is already in flight (no duplicate fetch) and only
    /// recovers an errored/empty feed; a healthy loaded feed is left untouched.
    /// With content on screen the retry runs without clearing (refresh: false)
    /// so already-loaded videos stay visible until the fetch succeeds.
    private func retryFeedAfterReconnect() {
        let canRetry = !vm.isLoading && (vm.error != nil || vm.videoGroups.isEmpty)
        guard
            reconnectRetryPolicy.consume(
                transitionID: networkMonitor.onlineTransitionCount,
                canRetry: canRetry
            )
        else { return }
        vm.error = nil
        vm.loadContent(refresh: vm.videoGroups.isEmpty)
    }

    // MARK: - Subviews

    private var content: some View {
        let isShorts = vm.currentSection.type == .shorts
        let axis: Axis.Set = isShorts ? .vertical : .horizontal

        // Cached display list from the view model (flattened groups filtered
        // by hideShorts + content-filter policy, rebuilt on change) — no
        // flatMap/filter work per body evaluation.
        // Non-Shorts chips show portrait cards in a horizontal shelf; the Shorts chip
        // shows them in a vertical scrolling layout.
        let allVideos: [Video] = vm.displayVideos

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let error = vm.error {
                    InlineErrorView(
                        title: "Couldn't Update Feed",
                        message: error.localizedDescription,
                        onRetry: { retryLoad() },
                        onDismiss: { vm.error = nil },
                        accessibilityID: AccessibilityID.Browse.errorBanner
                    )
                    .padding(.horizontal, DesignTokens.Spacing.lg)
                    .padding(.top, DesignTokens.Spacing.sm)
                }
                if vm.isAuthRequired && !auth.isSignedIn { guestBanner }
                ShortsRowSection(
                    videos: allVideos,
                    onSelect: { selectVideo($0, from: allVideos) },
                    accessibilityID: isShorts
                        ? AccessibilityID.Browse.shortsSection : AccessibilityID.Browse.section,
                    loadMore: {
                        if let last = allVideos.last {
                            vm.loadMoreIfNeeded(lastVideo: last)
                        }
                    },
                    scrollAxis: axis
                )
                if vm.isLoading {
                    ProgressView {
                        Text("Loading…", bundle: .module)
                            .font(DesignTokens.Typography.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(DesignTokens.Spacing.lg)
                    .accessibilityIdentifier(AccessibilityID.Browse.loadingIndicator)
                }
            }
        }
    }

    private func selectVideo(_ video: Video, from groupVideos: [Video]) {
        if vm.currentSection.type == .playlists {
            selectedPlaylist = video
        } else if video.isShort {
            let shorts = groupVideos.filter { $0.isShort }
            let idx = shorts.firstIndex(where: { $0.id == video.id }) ?? 0
            shortsPresentation = ShortsPresentation(videos: shorts, startIndex: idx)
        } else {
            #if os(iOS)
            playerRouter.open(video: video, api: api)
            #else
            selectedVideo = video
            #endif
        }
    }

    private var guestBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: AppSymbol.personCircle)
                .font(.system(size: guestBannerIconSize))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Sign in for your personal feed")
                    .font(DesignTokens.Typography.subheadlineSemibold)
                Text("Showing popular videos")
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Sign In") { showSignIn = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal, DesignTokens.Spacing.lg)
        .padding(.vertical, 10)
        #if !os(tvOS)
        .background(.bar)
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.Browse.guestBanner)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: vm.isAuthRequired ? AppSymbol.personCircleWarning : AppSymbol.tvPlay)
                .font(.system(size: emptyStateIconSize))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            if vm.isAuthRequired && !auth.isSignedIn {
                Text("Sign in to see your feed")
                    .font(DesignTokens.Typography.title)
                Text("Your home feed, subscriptions and history\nrequire a Google account.")
                    .font(DesignTokens.Typography.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Sign In") { showSignIn = true }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: DesignTokens.Layout.minTapTarget)
            } else {
                Text("Nothing here yet")
                    .font(DesignTokens.Typography.title)
                    .foregroundStyle(.secondary)
                Button("Refresh") { retryLoad() }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: DesignTokens.Layout.minTapTarget)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.Browse.emptyState)
    }

    @ToolbarContentBuilder
    private var sectionPicker: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker(
                "Section",
                selection: Binding(
                    get: { vm.currentSection },
                    set: { newSection in
                        vm.error = nil
                        vm.select(section: newSection)
                    }
                )
            ) {
                ForEach(vm.sections) { section in
                    Text(LocalizedStringKey(section.title), bundle: .module).tag(section)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }
    }
}

// MARK: - VideoGridSection

struct VideoGridSection: View {
    let videos: [Video]
    let onSelect: (Video) -> Void
    var loadMore: (() -> Void)? = nil
    var onRemoveFromHistory: ((Video) -> Void)? = nil

    @Environment(SettingsStore.self) private var store
    #if !os(tvOS)
    @Environment(\.isLandscapeLayout) private var isLandscapeLayout
    /// Rotated on every UIDevice orientation change so `.id(orientationToken)` forces
    /// SwiftUI to fully recreate the LazyVGrid, preventing hit-test/layout mismatches
    /// after rotation on iPad (GitHub issue #82 — wrong video tapped in landscape).
    @State private var orientationToken = UUID()
    #endif

    var body: some View {
        let compact = store.settings.compactThumbnails
        if compact {
            LazyVStack(spacing: 0) {
                ForEach(videos) { video in
                    #if os(tvOS)
                    VideoCardView(
                        video: video, compact: true,
                        onSelect: { onSelect(video) },
                        onRemoveFromHistory: onRemoveFromHistory.map { action in { action(video) } }
                    )
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                    .accessibilityIdentifier(AccessibilityID.Browse.videoCard(video.id))
                    .onAppear {
                        if video.id == videos.last?.id { loadMore?() }
                    }
                    #else

                    VideoCardView(
                        video: video, compact: true,
                        onRemoveFromHistory: onRemoveFromHistory.map { action in { action(video) } }
                    )
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                    .accessibilityIdentifier(AccessibilityID.Browse.videoCard(video.id))
                    .accessibilityValue(video.isShort ? "short" : "")
                    .onTapGesture { onSelect(video) }
                    .onAppear {
                        if video.id == videos.last?.id { loadMore?() }
                    }
                    #endif
                    Divider().padding(.horizontal)
                }
            }
            #if os(tvOS)
            .focusSection()
            #endif
        } else {
            #if os(tvOS)
            // LazyVGrid on tvOS causes the first row of grid items to appear
            // invisible — the focus engine cannot traverse cells that have not
            // been laid out yet. Use LazyVStack + HStack rows (4 per row) instead,
            // which is the same approach BrowseView.content already uses on tvOS.
            let columnCount = 4
            LazyVStack(alignment: .leading, spacing: videoGridRowSpacing) {
                ForEach(Array(stride(from: 0, to: videos.count, by: columnCount)), id: \.self) { startIdx in
                    let rowVideos = Array(videos[startIdx..<min(startIdx + columnCount, videos.count)])
                    HStack(alignment: .top, spacing: videoGridRowSpacing) {
                        ForEach(rowVideos) { video in
                            VideoCardView(
                                video: video, compact: false,
                                onSelect: { onSelect(video) },
                                onRemoveFromHistory: onRemoveFromHistory.map { action in { action(video) } }
                            )
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier(AccessibilityID.Browse.videoCard(video.id))
                        }
                        let remainder = columnCount - rowVideos.count
                        if remainder > 0 {
                            ForEach(0..<remainder, id: \.self) { _ in
                                Color.clear.frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .onAppear {
                        if rowVideos.last?.id == videos.last?.id { loadMore?() }
                    }
                }
            }
            .padding(.horizontal, 0)
            .padding(.vertical, 8)
            #if os(tvOS)
            .focusSection()
            #endif
            #else
            LazyVGrid(
                columns: videoGridColumns(store.settings, landscape: isLandscapeLayout), spacing: videoGridRowSpacing
            ) {
                ForEach(videos) { video in
                    VideoCardView(
                        video: video, compact: false,
                        onRemoveFromHistory: onRemoveFromHistory.map { action in { action(video) } }
                    )
                    .accessibilityIdentifier(AccessibilityID.Browse.videoCard(video.id))
                    .accessibilityValue(video.isShort ? "short" : "")
                    .onTapGesture { onSelect(video) }
                    .onAppear {
                        if video.id == videos.last?.id { loadMore?() }
                    }
                }
            }
            // Column count now follows isLandscapeLayout (set by a later layout pass than the
            // orientation notification, and also on iPad split-screen resizes), so reset the
            // grid's identity on that too — a column change without an identity reset is the
            // wrong-video-tapped-after-rotation bug (#82).
            .id("\(orientationToken)-\(isLandscapeLayout)")
            .padding(.horizontal)
            .padding(.vertical, 8)
            #if canImport(UIKit)
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
                orientationToken = UUID()
            }
            #endif
            #endif
        }
    }
}

// MARK: - VideoRowSection

/// Horizontal scrolling shelf row — used for home feed shelves (layout == .row).
struct VideoRowSection: View {
    let videos: [Video]
    let onSelect: (Video) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: videoGridRowSpacing) {
                ForEach(videos) { video in
                    #if os(tvOS)
                    VideoCardView(video: video, compact: false, onSelect: { onSelect(video) })
                        .frame(width: 360)
                        .accessibilityIdentifier(AccessibilityID.Browse.videoCard(video.id))
                    #else
                    VideoCardView(video: video, compact: false)
                        .frame(width: 220)
                        .accessibilityIdentifier(AccessibilityID.Browse.videoCard(video.id))
                        .onTapGesture { onSelect(video) }
                    #endif
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 4)
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }
}
