import SmartTubeIOSCore
import SwiftUI

// MARK: - ChannelView
//
// Displays channel info, subscriber count and a grid of recent uploads.
// Mirrors the Android `ChannelFragment`.

// MARK: - ChannelTab

private enum ChannelTab: String, CaseIterable, Identifiable {
    case videos
    case shorts
    case live
    case playlists
    case about

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .videos: return "Videos"
        case .shorts: return "Shorts"
        case .live: return "Live"
        case .playlists: return "Playlists"
        case .about: return "About"
        }
    }
}

public struct ChannelView: View {
    public let channelId: String
    @State private var vm = ChannelViewModel()
    @State private var selectedVideo: Video?
    @State private var selectedPlaylist: PlaylistInfo?
    @State private var shortsPresentation: ShortsPresentation?
    @State private var channelDestination: ChannelDestination?
    @State private var selectedTab: ChannelTab = .videos
    @State private var isFollowedLocally = false
    @State private var isSubscribed = false
    @State private var isUpdatingSubscription = false
    @State private var subscriptionError: String?
    @State private var searchQuery = ""
    @State private var notificationsMuted = false
    @Environment(SettingsStore.self) private var store
    @Environment(AuthService.self) private var auth
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.isLandscapeLayout) private var isLandscapeLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(PlayerRouter.self) private var playerRouter
    #endif

    public init(channelId: String) {
        self.channelId = channelId
    }

    public var body: some View {
        Group {
            if vm.isLoading && vm.channel == nil {
                ProgressView("Loading channel…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("channel.view")
            } else {
                content
            }
        }
        .navigationTitle(vm.channel?.title ?? "Channel")
        .onAppear { vm.load(channelId: channelId) }
        .task(id: vm.channel?.id) {
            guard let channel = vm.channel else { return }
            notificationsMuted = ChannelNotificationSeenStore.isMuted(channel.id)
            isSubscribed = channel.isSubscribed
            isFollowedLocally = await LocalSubscriptionStore.shared.isFollowing(channel.id)
        }
        .onChange(of: vm.channel?.isSubscribed) { _, newValue in
            if let newValue { isSubscribed = newValue }
        }
        #if !os(iOS) && !os(macOS)
        .fullScreenCover(item: $selectedVideo) { video in
            PlayerView(video: video, api: api)
        }
        #endif
        #if os(macOS)
        .navigationDestination(item: $selectedVideo) { video in
            PlayerView(video: video, api: api)
        }
        #endif
        .navigationDestination(item: $channelDestination) { dest in
            ChannelView(channelId: dest.channelId)
        }
        .navigationDestination(item: $selectedPlaylist) { playlist in
            PlaylistView(playlistId: playlist.id, playlistTitle: playlist.title, api: api)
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
        .alert(
            "Error",
            isPresented: Binding(
                get: { vm.error != nil },
                set: { if !$0 { vm.error = nil } }
            ),
            presenting: vm.error
        ) { _ in
            Button("Retry") {
                vm.error = nil
                vm.load(channelId: channelId)
            }
            Button("Dismiss", role: .cancel) { vm.error = nil }
        } message: { err in
            Text(err.localizedDescription)
        }
        .toolbar {
            if let channel = vm.channel {
                #if os(macOS)
                ToolbarItem(placement: .automatic) {
                    let isExcluded = store.settings.sponsorBlockExcludedChannels[channel.id] != nil
                    Button {
                        toggleSponsorBlockExclusion(for: channel)
                    } label: {
                        Label(
                            isExcluded ? "Remove SponsorBlock Exclusion" : "Exclude from SponsorBlock",
                            systemImage: isExcluded
                                ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.minus"
                        )
                    }
                    .accessibilityValue(isExcluded ? Text("Excluded") : Text("Not excluded"))
                }
                #else
                ToolbarItem(placement: .topBarTrailing) {
                    let isExcluded = store.settings.sponsorBlockExcludedChannels[channel.id] != nil
                    Button {
                        toggleSponsorBlockExclusion(for: channel)
                    } label: {
                        Label(
                            isExcluded ? "Remove SponsorBlock Exclusion" : "Exclude from SponsorBlock",
                            systemImage: isExcluded
                                ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.minus"
                        )
                    }
                    .accessibilityValue(isExcluded ? Text("Excluded") : Text("Not excluded"))
                    .accessibilityIdentifier("channel.sponsorBlockButton")
                }
                #endif
            }
        }
    }

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                // Channel header
                if let channel = vm.channel {
                    channelHeader(channel)
                }
                if vm.channel != nil, selectedTab != .about {
                    channelSearchField
                }

                tabBar
                tabContent
            }
        }
        .refreshable {
            vm.load(channelId: channelId)
            switch selectedTab {
            case .shorts: vm.loadShortsTabIfNeeded(force: true)
            case .live: vm.loadLiveTabIfNeeded(force: true)
            case .playlists: vm.loadPlaylistsTabIfNeeded(force: true)
            default: break
            }
        }
        .task(id: "\(vm.channel?.id ?? "")-\(selectedTab.rawValue)") {
            guard vm.channel != nil else { return }
            switch selectedTab {
            case .shorts: vm.loadShortsTabIfNeeded()
            case .live: vm.loadLiveTabIfNeeded()
            case .playlists: vm.loadPlaylistsTabIfNeeded()
            default: break
            }
        }
        .accessibilityIdentifier("channel.view")
    }

    // MARK: - Tabs

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ChannelTab.allCases) { tab in
                    Button {
                        DesignTokens.Motion.perform(
                            reduceMotion: reduceMotion, animation: DesignTokens.Motion.standard
                        ) { selectedTab = tab }
                    } label: {
                        Text(tab.title)
                            .font(DesignTokens.Typography.subheadline.weight(selectedTab == tab ? .semibold : .medium))
                            .foregroundStyle(selectedTab == tab ? Color.primary : Color.secondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(
                                    selectedTab == tab
                                        ? Color.accentColor.opacity(0.65) : DesignTokens.Surface.border(opacity: 0.12),
                                    lineWidth: selectedTab == tab ? 1.2 : 0.8
                                )
                            )
                            // Visual pill stays compact; the 44pt frame is the hit area.
                            .frame(minHeight: DesignTokens.Layout.minTapTarget)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
                    .accessibilityIdentifier("channel.tab.\(tab.rawValue)")
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .accessibilityIdentifier("channel.tabBar")
    }

    private var filterPolicy: ContentFilterPolicy {
        ContentFilterPolicy(settings: store.settings)
    }

    private var trimmedSearchQuery: String {
        ChannelContentFilter.trimmedQuery(searchQuery)
    }

    private var isSearching: Bool {
        !trimmedSearchQuery.isEmpty
    }

    private var channelSearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: AppSymbol.search)
                .font(DesignTokens.Typography.subheadlineSemibold)
                .foregroundStyle(.secondary)
            TextField("Search in channel", text: $searchQuery)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .accessibilityIdentifier(AccessibilityID.Channel.searchField)
                .accessibilityLabel(Text("Search in channel"))
            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: AppSymbol.xmarkCircle)
                        .foregroundStyle(.secondary)
                        // Fits inside the field's existing height; no layout growth.
                        .frame(
                            width: DesignTokens.Layout.compactIconSize,
                            height: DesignTokens.Layout.compactIconSize
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear search"))
                .accessibilityIdentifier(AccessibilityID.Channel.searchClearButton)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(DesignTokens.Surface.border(opacity: 0.1), lineWidth: 0.8))
        .padding(.horizontal)
        .padding(.bottom, 4)
        .accessibilityIdentifier(AccessibilityID.Channel.searchBar)
    }

    private var filteredVideos: [Video] {
        ChannelContentFilter.filterVideos(
            filterPolicy.filter(vm.videos.filter { !store.settings.hideShorts || !$0.isShort }),
            query: searchQuery
        )
    }

    private var filteredShorts: [Video] {
        ChannelContentFilter.filterVideos(filterPolicy.filter(vm.shorts), query: searchQuery)
    }

    private var filteredLiveVideos: [Video] {
        ChannelContentFilter.filterVideos(filterPolicy.filter(vm.liveVideos), query: searchQuery)
    }

    private var filteredPlaylists: [PlaylistInfo] {
        ChannelContentFilter.filterPlaylists(vm.playlists, query: searchQuery)
    }

    @ViewBuilder private var tabContent: some View {
        switch selectedTab {
        case .videos:
            if filteredVideos.isEmpty && vm.isLoading {
                loadingTab
            } else if vm.videos.isEmpty && vm.error != nil {
                emptyTab(
                    "Couldn't load videos. Check your connection and try again.",
                    tab: .videos,
                    retry: {
                        vm.error = nil
                        vm.load(channelId: channelId)
                    })
            } else if filteredVideos.isEmpty {
                if isSearching {
                    searchEmptyTab
                } else {
                    emptyTab("No videos yet", tab: .videos, retry: { vm.load(channelId: channelId) })
                }
            } else {
                videosGrid(filteredVideos)
                if vm.isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
        case .shorts:
            if vm.isLoadingShortsTab && filteredShorts.isEmpty {
                loadingTab
            } else if vm.shorts.isEmpty && vm.shortsLoadFailed {
                emptyTab(
                    "Couldn't load Shorts. Check your connection and try again.",
                    tab: .shorts,
                    retry: { vm.loadShortsTabIfNeeded(force: true) })
            } else if filteredShorts.isEmpty {
                if isSearching {
                    searchEmptyTab
                } else {
                    emptyTab("No Shorts yet", tab: .shorts, retry: { vm.loadShortsTabIfNeeded(force: true) })
                }
            } else {
                shortsGrid(filteredShorts)
            }
        case .live:
            if vm.isLoadingLive && filteredLiveVideos.isEmpty {
                loadingTab
            } else if vm.liveVideos.isEmpty && vm.liveLoadFailed {
                emptyTab(
                    "Couldn't load live streams. Check your connection and try again.",
                    tab: .live,
                    retry: { vm.loadLiveTabIfNeeded(force: true) })
            } else if filteredLiveVideos.isEmpty {
                if isSearching {
                    searchEmptyTab
                } else {
                    emptyTab("No live streams", tab: .live) { vm.loadLiveTabIfNeeded(force: true) }
                }
            } else {
                videosGrid(filteredLiveVideos, paginate: false)
            }
        case .playlists:
            if vm.isLoadingPlaylists && vm.playlists.isEmpty {
                loadingTab
            } else if vm.playlists.isEmpty && vm.playlistsLoadFailed {
                emptyTab(
                    "Couldn't load playlists. Check your connection and try again.",
                    tab: .playlists,
                    retry: { vm.loadPlaylistsTabIfNeeded(force: true) })
            } else if filteredPlaylists.isEmpty {
                if isSearching {
                    searchEmptyTab
                } else {
                    emptyTab("No playlists yet", tab: .playlists) {
                        vm.loadPlaylistsTabIfNeeded(force: true)
                    }
                }
            } else {
                playlistsGrid(filteredPlaylists)
                if vm.isLoadingMorePlaylists {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .accessibilityIdentifier(AccessibilityID.Channel.playlistsLoadingMore)
                } else if vm.playlistsLoadMoreFailed {
                    HStack(spacing: 8) {
                        Text("Couldn't load more playlists.")
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier(AccessibilityID.Channel.playlistsLoadMoreError)
                        Button("Retry") { vm.loadMorePlaylists() }
                            .font(DesignTokens.Typography.captionSemibold)
                            .accessibilityIdentifier(AccessibilityID.Channel.playlistsLoadMoreRetryButton)
                    }
                    .padding(.bottom, 16)
                }
            }
        case .about:
            if let channel = vm.channel {
                aboutTab(channel)
            }
        }
    }

    private var loadingTab: some View {
        ProgressView()
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
    }

    private var searchEmptyTab: some View {
        VStack(spacing: 12) {
            Image(systemName: AppSymbol.search)
                .font(DesignTokens.Typography.channelTitle)
                .foregroundStyle(.secondary)
            Text("No results for \"\(trimmedSearchQuery)\"")
                .font(DesignTokens.Typography.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Clear search") {
                searchQuery = ""
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier(AccessibilityID.Channel.searchEmptyClearButton)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .accessibilityIdentifier(AccessibilityID.Channel.searchEmptyState)
    }

    private func emptyTab(
        _ message: LocalizedStringKey,
        tab: ChannelTab,
        retry: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 12) {
            Text(message)
                .font(DesignTokens.Typography.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            if let retry {
                Button("Retry") { retry() }
                    .font(DesignTokens.Typography.subheadlineSemibold)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier(AccessibilityID.Channel.retryButton(tab.rawValue))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .accessibilityIdentifier(AccessibilityID.Channel.emptyState(tab.rawValue))
    }

    // MARK: - Grid layouts

    private func videosGrid(_ videos: [Video], paginate: Bool = true) -> some View {
        let compact = store.settings.compactThumbnails
        return Group {
            if compact {
                LazyVStack(spacing: 0) {
                    ForEach(videos) { video in
                        VideoCardView(video: video, compact: true)
                            .padding(.horizontal)
                            .padding(.vertical, 6)
                            .accessibilityIdentifier("video.card.\(video.id)")
                            .onTapGesture {
                                #if os(iOS)
                                playerRouter.open(video: video, api: api)
                                #else
                                selectedVideo = video
                                #endif
                            }
                            .onAppear {
                                if paginate, video.id == vm.videos.last?.id { vm.loadMore() }
                            }
                        Divider().padding(.horizontal)
                    }
                }
            } else {
                #if os(tvOS)
                let columnCount = 4
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(stride(from: 0, to: videos.count, by: columnCount)), id: \.self) { startIdx in
                        let rowVideos = Array(videos[startIdx..<min(startIdx + columnCount, videos.count)])
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(rowVideos) { video in
                                VideoCardView(video: video, compact: false, onSelect: { selectedVideo = video })
                                    .frame(maxWidth: .infinity)
                                    .accessibilityIdentifier("video.card.\(video.id)")
                            }
                            let remainder = columnCount - rowVideos.count
                            if remainder > 0 {
                                ForEach(0..<remainder, id: \.self) { _ in
                                    Color.clear.frame(maxWidth: .infinity)
                                }
                            }
                        }
                        .onAppear {
                            if paginate, rowVideos.last?.id == vm.videos.last?.id { vm.loadMore() }
                        }
                    }
                }
                .padding()
                #else
                LazyVGrid(
                    columns: videoGridColumns(store.settings, landscape: isLandscapeLayout),
                    spacing: videoGridRowSpacing
                ) {
                    ForEach(videos) { video in
                        VideoCardView(video: video, compact: false)
                            .accessibilityIdentifier("video.card.\(video.id)")
                            .onTapGesture {
                                #if os(iOS)
                                playerRouter.open(video: video, api: api)
                                #else
                                selectedVideo = video
                                #endif
                            }
                            .onAppear {
                                if paginate, video.id == vm.videos.last?.id { vm.loadMore() }
                            }
                    }
                }
                .id(isLandscapeLayout)  // reset on column-count change — see VideoGridSection (#82)
                .padding()
                #endif
            }
        }
    }

    private func playlistsGrid(_ playlists: [PlaylistInfo]) -> some View {
        let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
        return LazyVGrid(columns: columns, spacing: 18) {
            ForEach(playlists) { playlist in
                Button {
                    selectedPlaylist = playlist
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        Color.clear
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .overlay(ThumbnailFillView(primaryURL: playlist.thumbnailURL).clipped())
                            .clipShape(
                                RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                                    .strokeBorder(DesignTokens.Surface.border(opacity: 0.12), lineWidth: 1)
                            )
                            .overlay(alignment: .bottomTrailing) {
                                if let count = playlist.videoCount {
                                    Text("\(count) videos")
                                        .font(DesignTokens.Typography.caption2Semibold)
                                        .foregroundStyle(DesignTokens.Overlay.onMediaText)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(
                                            DesignTokens.Overlay.mediaScrim(
                                                opacity: DesignTokens.Overlay.badgeOpacity),
                                            in: Capsule()
                                        )
                                        .padding(6)
                                }
                            }
                            .overlay(alignment: .bottomLeading) {
                                Image(systemName: "rectangle.stack.fill")
                                    .font(DesignTokens.Typography.caption2Semibold)
                                    .foregroundStyle(DesignTokens.Overlay.onMediaText)
                                    .padding(6)
                                    .background(
                                        DesignTokens.Overlay.mediaScrim(
                                            opacity: DesignTokens.Overlay.iconBadgeOpacity),
                                        in: Circle()
                                    )
                                    .padding(6)
                            }
                        Text(playlist.title.isEmpty ? "Playlist" : playlist.title)
                            .font(DesignTokens.Typography.subheadlineSemibold)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.Channel.playlist(playlist.id))
                .onAppear {
                    if playlist.id == vm.playlists.last?.id { vm.loadMorePlaylists() }
                }
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 24)
        .accessibilityIdentifier(AccessibilityID.Channel.playlistsGrid)
    }

    private func aboutTab(_ channel: Channel) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Description")
                    .font(DesignTokens.Typography.headline)
                if let desc = channel.description?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
                    Text(desc)
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(.primary.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("No description")
                        .font(DesignTokens.Typography.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                .ultraThinMaterial, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                    .strokeBorder(DesignTokens.Surface.border(opacity: 0.1), lineWidth: 0.8)
            )

            VStack(alignment: .leading, spacing: 10) {
                Text("Channel information")
                    .font(DesignTokens.Typography.headline)
                if let handle = channel.handle, !handle.isEmpty {
                    aboutRow("Handle", value: handle)
                }
                if let subs = channel.subscriberCount, !subs.isEmpty {
                    aboutRow("Subscribers", value: subs)
                }
                if let count = channel.videoCount, !count.isEmpty {
                    aboutRow("Videos", value: count)
                }
                if let joined = channel.joinedDateText, !joined.isEmpty {
                    aboutRow("Joined", value: joined)
                }
                if let views = channel.channelViewCountText, !views.isEmpty {
                    aboutRow("Views", value: views)
                }
                if let country = channel.country, !country.isEmpty {
                    aboutRow("Country", value: country)
                }
                aboutRow("Channel ID", value: channel.id)
                if store.settings.channelNotificationsEnabled {
                    Divider()
                    Toggle(
                        "Notify About New Uploads",
                        isOn: Binding(
                            get: { !notificationsMuted },
                            set: { setNotificationsMuted(!$0, channelId: channel.id) }
                        )
                    )
                    .font(DesignTokens.Typography.subheadline)
                    .accessibilityIdentifier(AccessibilityID.Channel.notificationsToggle)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                .ultraThinMaterial, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                    .strokeBorder(DesignTokens.Surface.border(opacity: 0.1), lineWidth: 0.8)
            )

            if !channel.links.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Links")
                        .font(DesignTokens.Typography.headline)
                    ForEach(Array(channel.links.enumerated()), id: \.element.id) { index, link in
                        Link(destination: link.url) {
                            HStack(spacing: 8) {
                                Image(systemName: AppSymbol.link)
                                    .font(DesignTokens.Typography.captionSemibold)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(link.title)
                                        .font(DesignTokens.Typography.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(link.url.host ?? link.url.absoluteString)
                                        .font(DesignTokens.Typography.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: AppSymbol.arrowUpRight)
                                    .font(DesignTokens.Typography.captionSemibold)
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier(AccessibilityID.Channel.aboutLink(index))
                        .accessibilityLabel(Text("\(link.title), \(link.url.absoluteString)"))
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    .ultraThinMaterial, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                        .strokeBorder(DesignTokens.Surface.border(opacity: 0.1), lineWidth: 0.8)
                )
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 24)
        .accessibilityIdentifier(AccessibilityID.Channel.aboutTab)
    }

    private func aboutRow(_ label: LocalizedStringKey, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(DesignTokens.Typography.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(DesignTokens.Typography.subheadline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
        }
    }

    private func shortsGrid(_ videos: [Video]) -> some View {
        let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(videos) { video in
                VideoCardView(video: video)
                    .aspectRatio(9 / 16, contentMode: .fit)
                    .onTapGesture { selectShort(video, from: videos) }
            }
        }
        .padding(.horizontal)
        .accessibilityIdentifier("channel.videoGrid")
    }

    private func selectShort(_ video: Video, from videos: [Video]) {
        let idx = videos.firstIndex(where: { $0.id == video.id }) ?? 0
        shortsPresentation = ShortsPresentation(videos: videos, startIndex: idx)
    }

    private func toggleSponsorBlockExclusion(for channel: Channel) {
        if store.settings.sponsorBlockExcludedChannels[channel.id] != nil {
            store.settings.sponsorBlockExcludedChannels.removeValue(forKey: channel.id)
        } else {
            store.settings.sponsorBlockExcludedChannels[channel.id] = channel.title
        }
    }

    private func channelHeader(_ channel: Channel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let bannerURL = channel.bannerURL {
                Color.clear
                    .frame(height: 110)
                    .overlay(ThumbnailFillView(primaryURL: bannerURL).clipped())
                    .clipped()
                    .accessibilityElement()
                    .accessibilityLabel(Text("Channel banner"))
                    .accessibilityIdentifier(AccessibilityID.Channel.banner)
            }
            HStack(spacing: 16) {
                AsyncImage(url: channel.thumbnailURL) { img in
                    img.resizable().scaledToFill()
                } placeholder: {
                    Circle().fill(Color.secondary.opacity(0.3))
                }
                .frame(width: 72, height: 72)
                .clipShape(Circle())

                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.title)
                        .font(DesignTokens.Typography.channelTitle)
                        .accessibilityIdentifier(AccessibilityID.Channel.title)
                    if let handle = channel.handle, !handle.isEmpty {
                        Text(handle)
                            .font(DesignTokens.Typography.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    if let stats = channel.statsLine {
                        Text(stats)
                            .font(DesignTokens.Typography.subheadline)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier(AccessibilityID.Channel.stats)
                    }
                    if let desc = channel.description, !desc.isEmpty {
                        Text(desc)
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                notificationBellMenu(channel)
                if auth.isSignedIn {
                    Button {
                        Task { await toggleSubscription(channel) }
                    } label: {
                        Text(isSubscribed ? LocalizedStringKey("Subscribed") : LocalizedStringKey("Subscribe"))
                            .font(DesignTokens.Typography.subheadlineSemibold)
                            .padding(.horizontal, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isSubscribed ? Color.secondary : Color.red)
                    .disabled(isUpdatingSubscription)
                    .accessibilityIdentifier(AccessibilityID.Channel.subscribeButton)
                    .alert(
                        "Could Not Update Subscription",
                        isPresented: Binding(
                            get: { subscriptionError != nil },
                            set: { if !$0 { subscriptionError = nil } }
                        )
                    ) {
                        Button("OK", role: .cancel) { subscriptionError = nil }
                    } message: {
                        Text(subscriptionError ?? "")
                    }
                } else {
                    Button {
                        Task { await toggleFollow(channel) }
                    } label: {
                        Label(
                            isFollowedLocally ? "Unfollow" : "Follow",
                            systemImage: isFollowedLocally ? AppSymbol.bellSlash : AppSymbol.bell
                        )
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier(AccessibilityID.Channel.followButton)
                }
            }
            .padding()
        }
        .background(.background)
        .accessibilityIdentifier(AccessibilityID.Channel.header)
    }

    /// Per-channel notification preference menu (persisted via
    /// `ChannelNotificationSeenStore`, honored by `ChannelNotificationService`).
    private func notificationBellMenu(_ channel: Channel) -> some View {
        Menu {
            Button {
                setNotificationsMuted(false, channelId: channel.id)
            } label: {
                if !notificationsMuted {
                    Label("All", systemImage: AppSymbol.checkmark)
                } else {
                    Text("All")
                }
            }
            Button {
                setNotificationsMuted(true, channelId: channel.id)
            } label: {
                if notificationsMuted {
                    Label("None", systemImage: AppSymbol.checkmark)
                } else {
                    Text("None")
                }
            }
        } label: {
            Image(systemName: notificationsMuted ? AppSymbol.bellSlash : AppSymbol.bell)
                .font(DesignTokens.Typography.subheadlineSemibold)
                .foregroundStyle(notificationsMuted ? Color.secondary : Color.primary)
                .frame(width: 34, height: 34)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(DesignTokens.Surface.border(opacity: 0.12), lineWidth: 0.8))
                // 34pt visual disc, 44pt hit area (header row is already 72pt tall).
                .frame(width: DesignTokens.Layout.minTapTarget, height: DesignTokens.Layout.minTapTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(notificationsMuted ? "Notifications off" : "Notifications on"))
        .accessibilityIdentifier(AccessibilityID.Channel.notificationMenu)
    }

    private func setNotificationsMuted(_ muted: Bool, channelId: String) {
        notificationsMuted = muted
        ChannelNotificationSeenStore.setMuted(muted, channelId: channelId)
    }

    private func toggleSubscription(_ channel: Channel) async {
        guard auth.isSignedIn, !isUpdatingSubscription else { return }
        let target = !isSubscribed
        isSubscribed = target
        isUpdatingSubscription = true
        defer { isUpdatingSubscription = false }
        do {
            if target {
                try await api.subscribe(channelId: channel.id)
            } else {
                try await api.unsubscribe(channelId: channel.id)
            }
        } catch {
            isSubscribed = !target
            subscriptionError = error.localizedDescription
        }
    }

    private func toggleFollow(_ channel: Channel) async {
        if isFollowedLocally {
            await LocalSubscriptionStore.shared.unfollow(channelId: channel.id)
            isFollowedLocally = false
        } else {
            let local = LocalChannel(
                id: channel.id,
                title: channel.title,
                thumbnailURL: channel.thumbnailURL
            )
            await LocalSubscriptionStore.shared.follow(local)
            isFollowedLocally = true
        }
    }
}
