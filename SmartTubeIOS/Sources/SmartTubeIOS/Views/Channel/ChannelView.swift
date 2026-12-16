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
    @Environment(SettingsStore.self) private var store
    @Environment(AuthService.self) private var auth
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.isLandscapeLayout) private var isLandscapeLayout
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
            isFollowedLocally = await LocalSubscriptionStore.shared.isFollowing(channel.id)
            isSubscribed = channel.isSubscribed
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
        .alert("Error", isPresented: .constant(vm.error != nil), presenting: vm.error) { _ in
            Button("Retry") { vm.load(channelId: channelId) }
            Button("Dismiss", role: .cancel) {}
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
                        withAnimation(.easeInOut(duration: 0.2)) { selectedTab = tab }
                    } label: {
                        Text(tab.title)
                            .font(.subheadline.weight(selectedTab == tab ? .semibold : .medium))
                            .foregroundStyle(selectedTab == tab ? Color.primary : Color.secondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(
                                    selectedTab == tab
                                        ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.12),
                                    lineWidth: selectedTab == tab ? 1.2 : 0.8
                                )
                            )
                    }
                    .buttonStyle(.plain)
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

    private var filteredVideos: [Video] {
        filterPolicy.filter(vm.videos.filter { !store.settings.hideShorts || !$0.isShort })
    }

    private var filteredShorts: [Video] {
        filterPolicy.filter(vm.shorts)
    }

    private var filteredLiveVideos: [Video] {
        filterPolicy.filter(vm.liveVideos)
    }

    @ViewBuilder private var tabContent: some View {
        switch selectedTab {
        case .videos:
            if filteredVideos.isEmpty && vm.isLoading {
                loadingTab
            } else if filteredVideos.isEmpty {
                emptyTab("No videos yet")
            } else {
                videosGrid(filteredVideos)
                if vm.isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
        case .shorts:
            if vm.isLoadingShortsTab && filteredShorts.isEmpty {
                loadingTab
            } else if filteredShorts.isEmpty {
                emptyTab("No Shorts yet")
            } else {
                shortsGrid(filteredShorts)
            }
        case .live:
            if vm.isLoadingLive && filteredLiveVideos.isEmpty {
                loadingTab
            } else if filteredLiveVideos.isEmpty {
                emptyTab("No live streams") { vm.loadLiveTabIfNeeded(force: true) }
            } else {
                videosGrid(filteredLiveVideos, paginate: false)
            }
        case .playlists:
            if vm.isLoadingPlaylists && vm.playlists.isEmpty {
                loadingTab
            } else if vm.playlists.isEmpty {
                emptyTab("No playlists yet") { vm.loadPlaylistsTabIfNeeded(force: true) }
            } else {
                playlistsGrid(vm.playlists)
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

    private func emptyTab(_ message: LocalizedStringKey, retry: (() -> Void)? = nil) -> some View {
        VStack(spacing: 12) {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let retry {
                Button("Retry") { retry() }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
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
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                            )
                            .overlay(alignment: .bottomTrailing) {
                                if let count = playlist.videoCount {
                                    Text("\(count) videos")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(.black.opacity(0.72), in: Capsule())
                                        .padding(6)
                                }
                            }
                            .overlay(alignment: .bottomLeading) {
                                Image(systemName: "rectangle.stack.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(6)
                                    .background(.black.opacity(0.55), in: Circle())
                                    .padding(6)
                            }
                        Text(playlist.title.isEmpty ? "Playlist" : playlist.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("channel.playlist.\(playlist.id)")
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 24)
        .accessibilityIdentifier("channel.playlistsGrid")
    }

    private func aboutTab(_ channel: Channel) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Description")
                    .font(.headline)
                if let desc = channel.description?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
                    Text(desc)
                        .font(.body)
                        .foregroundStyle(.primary.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("No description")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.8)
            )

            VStack(alignment: .leading, spacing: 10) {
                Text("Channel information")
                    .font(.headline)
                if let handle = channel.handle, !handle.isEmpty {
                    aboutRow("Handle", value: handle)
                }
                if let subs = channel.subscriberCount, !subs.isEmpty {
                    aboutRow("Subscribers", value: subs)
                }
                if let count = channel.videoCount, !count.isEmpty {
                    aboutRow("Videos", value: count)
                }
                aboutRow("Channel ID", value: channel.id)
                if store.settings.channelNotificationsEnabled {
                    Divider()
                    Toggle(
                        "Notify About New Uploads",
                        isOn: Binding(
                            get: { !ChannelNotificationSeenStore.isMuted(channel.id) },
                            set: { ChannelNotificationSeenStore.setMuted(!$0, channelId: channel.id) }
                        )
                    )
                    .font(.subheadline)
                    .accessibilityIdentifier("channel.notificationsToggle")
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.8)
            )
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 24)
        .accessibilityIdentifier("channel.aboutTab")
    }

    private func aboutRow(_ label: LocalizedStringKey, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.subheadline)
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
                    .font(.title2)
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("channel.title")
                if let handle = channel.handle, !handle.isEmpty {
                    Text(handle)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                if let stats = channel.statsLine {
                    Text(stats)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("channel.stats")
                }
                if let desc = channel.description, !desc.isEmpty {
                    Text(desc)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            if auth.isSignedIn {
                Button {
                    Task { await toggleSubscription(channel) }
                } label: {
                    Text(isSubscribed ? LocalizedStringKey("Subscribed") : LocalizedStringKey("Subscribe"))
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(isSubscribed ? Color.secondary : Color.red)
                .disabled(isUpdatingSubscription)
                .accessibilityIdentifier("channel.subscribeButton")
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
                        systemImage: isFollowedLocally ? "bell.slash" : "bell"
                    )
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("channel.followButton")
            }
        }
        .padding()
        .background(.background)
        .accessibilityIdentifier("channel.header")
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
