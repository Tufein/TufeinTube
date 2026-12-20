import SmartTubeIOSCore
import SwiftUI

// MARK: - HomeView
//
// YouTube-style home tab.  A horizontal chip bar at the top lets the user
// switch between every available section:
//   • "Home"  chip  → multi-shelf overview (Subscriptions row,
//                      Recommended row) driven by HomeViewModel.
//   • Any other chip → full-screen video feed for that section driven by a
//                      dedicated BrowseViewModel instance.

public struct HomeView: View {
    @State private var homeVM: HomeViewModel
    @State private var sectionVM: BrowseViewModel
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.appTheme) private var appTheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var emptyStateIconSize: CGFloat = 60
    @ScaledMetric(relativeTo: .largeTitle) private var emptyStateIconSizeSmall: CGFloat = 54
    @ScaledMetric(relativeTo: .body) private var brandPlayGlyphSize: CGFloat = 10
    @ScaledMetric(relativeTo: .body) private var topBarIconSize: CGFloat = 13
    @ScaledMetric(relativeTo: .body) private var signInIconSize: CGFloat = 15
    @ScaledMetric(relativeTo: .title2) private var queueRowIconSize: CGFloat = 22
    #if os(iOS)
    @Environment(PlayerRouter.self) private var playerRouter
    #endif

    // "Home" is always first; its type is .home.
    @State private var selectedSection: BrowseSection = BrowseSection.allSections[0]
    @State private var selectedVideo: Video?
    @State private var selectedPlaylist: Video?
    /// V3: Trending shelf + full list state, shared between the Home
    /// shelf and the pushed TrendingListView destination.
    @State private var trendingVM: TrendingViewModel
    @State private var trendingDestination: TrendingDestination?
    @State private var shortsPresentation: ShortsPresentation?
    @State private var channelDestination: ChannelDestination?
    /// #62 + W12: `.all` = show every subscribed channel's videos (the default
    /// pseudo-group). `.channel` preserves the #62 single-channel filter;
    /// `.group` (W12) filters to a named channel group's live membership.
    /// Session-only (not persisted to AppSettings) — reset when the
    /// Subscriptions videoGroups reload from scratch, same lifetime as a
    /// search filter rather than a durable preference.
    @State private var subscriptionsFilter: SubscriptionFeedFilter = .all
    /// W12: named subscription channel groups (Core store, shared singleton).
    @State private var groupsStore = SubscriptionGroupsStore.shared
    @State private var showSubscriptionGroupsManage = false
    @State private var showSignIn = false
    @State private var queueVideosCount: Int = 0
    @State private var continueWatchingItems: [ContinueWatchingItem] = []
    // Auto-retry tracking: record the type-specific video count at the moment a
    // scroll trigger fires so onChange can detect whether the next page helped.
    @State private var needsMoreShorts = false
    #if os(macOS)
    /// Tracks the video ID for which the TOS player hit a fatal embed error so
    /// the NavigationDestination can fall through to the standard PlayerView for
    /// that video only. Cleared when a different video is tapped.
    @State private var tosPlayerFallbackVideoId: String? = nil
    #endif
    @State private var shortsCountAtTrigger = 0
    @State private var needsMoreNonShorts = false
    @State private var nonShortsCountAtTrigger = 0
    #if os(tvOS)
    @FocusState private var focusedSection: BrowseSection?
    #endif
    private var visibleSections: [BrowseSection] {
        let types = store.settings.enabledSections
        var all: [BrowseSection] =
            types.isEmpty
            ? BrowseSection.defaultSections
            : types.compactMap { type in BrowseSection.allSections.first { $0.type == type } }
        // Always keep a "Recommended" chip directly after the "Home" chip so the
        // user can filter to only recommended videos regardless of settings.
        if !all.contains(where: { $0.type == .recommended }),
            let homeIdx = all.firstIndex(where: { $0.type == .home })
        {
            all.insert(BrowseSection(type: .recommended), at: homeIdx + 1)
        }
        if store.settings.hideShorts {
            return all.filter { $0.type != .shorts }
        }
        return all
    }

    public init(api: InnerTubeAPI) {
        _homeVM = State(initialValue: HomeViewModel(api: api))
        _sectionVM = State(initialValue: BrowseViewModel(api: api))
        _trendingVM = State(
            initialValue: TrendingViewModel(fetch: { token in
                try await api.fetchTrending(continuationToken: token)
            }))
    }

    // MARK: - Body

    public var body: some View {
        VStack(spacing: 0) {
            #if !os(tvOS)
            tufeinTopBar
            #endif
            chipBar
            #if !os(tvOS)
            Rectangle()
                .fill(DesignTokens.Surface.border(opacity: 0.08))
                .frame(height: 0.75)
            #endif
            contentArea
                #if !os(iOS)
            .navigationDestination(item: $selectedVideo) { video in
                #if os(macOS)
                if store.settings.useTOSPlayerOnMac && tosPlayerFallbackVideoId != video.id {
                    TOSPlayerView(video: video, api: api) {
                        tosPlayerFallbackVideoId = video.id
                    }
                    .environment(store)
                    .onDisappear { tosPlayerFallbackVideoId = nil }
                } else {
                    PlayerView(video: video, api: api)
                }
                #else
                PlayerView(video: video, api: api)
                #endif
            }
                #endif
                .navigationDestination(item: $selectedPlaylist) { stub in
                    PlaylistView(playlistId: stub.id, playlistTitle: stub.title, api: api)
                }
                .navigationDestination(item: $trendingDestination) { _ in
                    TrendingListView(viewModel: trendingVM) { video in
                        selectVideo(video, from: trendingVM.videos)
                    }
                }
                .navigationDestination(item: $channelDestination) { dest in
                    ChannelView(channelId: dest.channelId)
                }
                #if os(tvOS)
            .focusSection()
            #endif
        }
        #if os(iOS)
        // Player cover is centralised in MainTabView; deep-link handled there too.
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(item: $shortsPresentation) { target in
            ShortsPlayerView(videos: target.videos, startIndex: target.startIndex, api: api)
        }
        #endif
        .sheet(isPresented: $showSignIn) { SignInView() }
        // W12: channel-group management. If the selected group was deleted
        // while managing, fall back to All instead of an empty filter.
        .sheet(
            isPresented: $showSubscriptionGroupsManage,
            onDismiss: {
                if case .group(let groupID) = subscriptionsFilter,
                    groupsStore.group(id: groupID) == nil
                {
                    subscriptionsFilter = .all
                }
            },
            content: {
                SubscriptionGroupsManageView(channels: subscriptionManageChannels, store: groupsStore)
            }
        )
        .onReceive(NotificationCenter.default.publisher(for: .openChannel)) { note in
            guard let channelId = note.userInfo?["channelId"] as? String, !channelId.isEmpty else { return }
            channelDestination = ChannelDestination(channelId: channelId)
        }
        #if os(iOS)
        // App Intents ("Open Subscriptions in SmartTube"): RootView switches to this tab.
        // A section hidden in Settings still opens, just without a chip.
        .onReceive(NotificationCenter.default.publisher(for: .smartTubeOpenSection)) { note in
            guard let raw = note.userInfo?["section"] as? String,
                let type = BrowseSection.SectionType(rawValue: raw)
            else { return }
            selectedSection =
                visibleSections.first { $0.type == type }
                ?? BrowseSection(id: type.rawValue, title: type.defaultTitle, type: type)
        }
        #endif
        .onChange(of: visibleSections) { _, newSections in
            if !newSections.contains(selectedSection), let first = newSections.first {
                selectedSection = first
            }
        }
        .task(id: auth.accessToken) {
            sectionVM.setSettingsProvider(store)
            homeVM.updateHomeDisplaySettings(store.settings)
            await homeVM.updateAuthToken(auth.accessToken)
            await sectionVM.updateAuthToken(auth.accessToken)
        }
        .onChange(of: store.settings.hideShorts) { _, _ in
            homeVM.updateHomeDisplaySettings(store.settings)
        }
        .onChange(of: store.settings.hideShortsRow) { _, _ in
            homeVM.updateHomeDisplaySettings(store.settings)
        }
        .onChange(of: store.settings.hideMostRelevantSection) { _, _ in
            homeVM.updateHomeDisplaySettings(store.settings)
        }
        .onChange(of: store.settings.contentFiltersEnabled) { _, _ in
            homeVM.updateHomeDisplaySettings(store.settings)
        }
        .onChange(of: store.settings.blockedKeywords) { _, _ in
            homeVM.updateHomeDisplaySettings(store.settings)
        }
        .onChange(of: store.settings.blockedChannels) { _, _ in
            homeVM.updateHomeDisplaySettings(store.settings)
        }
        .onChange(of: store.settings.safeModeEnabled) { _, _ in
            homeVM.updateHomeDisplaySettings(store.settings)
        }
        .task { await refreshContinueWatching() }
        .task(id: auth.isSignedIn) {
            if auth.isSignedIn { await trendingVM.loadIfNeeded() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .localWatchHistoryDidChange)) { _ in
            Task { await refreshContinueWatching() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .videoProgressDidChange)) { _ in
            Task { await refreshContinueWatching() }
        }
        .task(id: selectedSection) {
            await handleSectionChange()
        }
    }

    // MARK: - TufeinTube Top Bar & Chip bar (YouTube 2026 + Liquid Glass)

    #if !os(tvOS)
    private var tufeinTopBar: some View {
        HStack(spacing: 10) {
            // Brand mark: red YouTube play capsule with mint orbit dot + TufeinTube wordmark
            HStack(spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.small, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    DesignTokens.Brand.playCapsuleGradientStart,
                                    DesignTokens.Brand.playCapsuleGradientEnd,
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 30, height: 21)
                        .overlay {
                            Image(systemName: "play.fill")
                                .font(.system(size: brandPlayGlyphSize, weight: .bold))
                                .foregroundStyle(DesignTokens.Overlay.onMediaText)
                        }
                        .shadow(color: DesignTokens.Brand.playCapsuleShadow, radius: 6, y: 2)
                    Circle()
                        .fill(DesignTokens.Brand.accentOnMedia)
                        .frame(width: 6, height: 6)
                        .offset(x: 2, y: -2)
                }

                Text("TufeinTube")
                    .font(DesignTokens.Typography.brandWordmark)
                    .foregroundStyle(.primary)

                Text("AD-FREE")
                    .font(DesignTokens.Typography.brandBadge)
                    .foregroundStyle(appTheme.brandAccent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(appTheme.brandAccent.opacity(0.45), lineWidth: 0.75)
                    )
            }

            Spacer(minLength: 8)

            // Liquid Glass Search Pill
            Button {
                NotificationCenter.default.post(name: .navigateToSearch, object: nil)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: AppSymbol.search)
                        .font(.system(size: topBarIconSize, weight: .semibold))
                    Text("Search")
                        .font(DesignTokens.Typography.caption.weight(.medium))
                }
                .foregroundStyle(.primary.opacity(0.9))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(DesignTokens.Surface.border(opacity: 0.16), lineWidth: 0.8)
                )
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)

            // Account Avatar / Sign-In glass button
            Button {
                if auth.isSignedIn {
                    if selectedSection.type == .home {
                        homeVM.load()
                    } else {
                        sectionVM.loadContent(refresh: true)
                    }
                } else {
                    showSignIn = true
                }
            } label: {
                if auth.isSignedIn {
                    AsyncImage(url: auth.accountAvatarURL) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            Circle()
                                .fill(DesignTokens.Surface.fill(opacity: 0.12))
                                .overlay(
                                    Image(systemName: "person.fill")
                                        .font(.system(size: topBarIconSize, weight: .semibold))
                                        .foregroundStyle(appTheme.brandAccent)
                                )
                        }
                    }
                    .frame(width: 31, height: 31)
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(appTheme.brandAccent.opacity(0.7), lineWidth: 1.2)
                    )
                } else {
                    Image(systemName: "person.crop.circle.badge.plus")
                        .font(.system(size: signInIconSize, weight: .semibold))
                        .foregroundStyle(appTheme.brandAccent)
                        .frame(width: 32, height: 32)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(
                            Circle()
                                .strokeBorder(DesignTokens.Surface.border(opacity: 0.18), lineWidth: 0.8)
                        )
                }
            }
            .buttonStyle(.plain)
            // 31/32pt visual avatar, 44pt hit area (Library icon-button pattern).
            .frame(width: DesignTokens.Layout.minTapTarget, height: DesignTokens.Layout.minTapTarget)
            .contentShape(Rectangle())
            .accessibilityLabel(auth.isSignedIn ? Text("Account") : Text("Sign in with Google"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(.ultraThinMaterial)
    }
    #endif

    private var chipBar: some View {
        #if os(tvOS)
        HStack(spacing: 8) {
            ForEach(visibleSections) { section in
                chipButton(section: section)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .focusSection()
        .defaultFocus($focusedSection, selectedSection)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.chipBar")
        #else
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(visibleSections) { section in
                        chipButton(section: section).id(section.id)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
            }
            .background(.ultraThinMaterial)
            // Keep the selected chip in view when the section changes by swipe (#159) or
            // App Intent, not by tapping the chip.
            .onChange(of: selectedSection) { _, section in
                DesignTokens.Motion.perform(reduceMotion: reduceMotion) {
                    proxy.scrollTo(section.id, anchor: .center)
                }
            }
        }
        .accessibilityIdentifier("home.chipBar")
        #endif
    }

    private func chipButton(section: BrowseSection) -> some View {
        let isSelected = selectedSection == section
        let action = {
            let isNewSection = selectedSection != section
            if isNewSection {
                select(section)
            } else if section.type != .home, sectionVM.videoGroups.isEmpty && !sectionVM.isLoading {
                // Same chip re-tapped on an empty section — retry the load.
                // This handles failed fetches or cases where an observation gap
                // left the view showing an empty state despite data being available.
                sectionVM.reload(section: section)
            }
        }
        #if os(tvOS)
        let isFocused = focusedSection == section
        return Button(action: action) {
            Text(section.title)
                .font(DesignTokens.Typography.headline)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .background(
                    (isSelected || isFocused) ? Color.primary : Color.secondary.opacity(0.15),
                    in: Capsule()
                )
                .foregroundStyle(
                    (isSelected || isFocused)
                        ? appTheme.background
                        : Color.primary
                )
                .focusEffectDisabled()
        }
        .buttonStyle(.borderless)
        .scaleEffect(DesignTokens.Motion.focusScale(isFocused: isFocused, reduceMotion: reduceMotion))
        .animation(
            DesignTokens.Motion.animation(reduceMotion: reduceMotion, DesignTokens.Motion.focus),
            value: focusedSection
        )
        .animation(
            DesignTokens.Motion.animation(reduceMotion: reduceMotion, DesignTokens.Motion.focus),
            value: selectedSection
        )
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityLabel(section.title)
        .accessibilityIdentifier("chip.\(section.title)")
        .focused($focusedSection, equals: section)
        #else
        return Button(action: action) {
            Text(section.title)
                .font(DesignTokens.Typography.subheadline.weight(isSelected ? .semibold : .medium))
                .padding(.horizontal, 15)
                .padding(.vertical, 7.5)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        DesignTokens.Brand.selectedChipGradientStart,
                                        DesignTokens.Brand.selectedChipGradientEnd,
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .shadow(color: appTheme.brandAccent.opacity(0.38), radius: 8, y: 2)
                    } else {
                        Capsule()
                            .fill(.ultraThinMaterial)
                            .overlay(
                                Capsule()
                                    .fill(DesignTokens.Surface.fill(opacity: 0.05))
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(DesignTokens.Surface.border(opacity: 0.15), lineWidth: 0.8)
                            )
                    }
                }
                .foregroundStyle(
                    isSelected
                        ? DesignTokens.Brand.selectedChipText
                        : Color.primary.opacity(0.92)
                )
                // Visual pill stays compact; the 44pt frame is the hit area.
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(
            DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeInOut(duration: 0.18)),
            value: selectedSection
        )
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityLabel(section.title)
        #endif
    }

    private func select(_ section: BrowseSection) {
        selectedSection = section
        if section.type != .home { sectionVM.select(section: section) }
    }

    #if os(iOS)
    // MARK: - Swipe between sections (#159)

    /// A clearly sideways swipe over the feed moves to the next / previous chip. Attached
    /// only to the vertical feeds, not the horizontal Shorts row, whose own scrolling would
    /// otherwise also change the section.
    private var sectionSwipe: some Gesture {
        DragGesture(minimumDistance: 30)
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                guard abs(dx) > 80, abs(dx) > abs(dy) * 2 else { return }
                let sections = visibleSections
                guard let index = sections.firstIndex(of: selectedSection) else { return }
                let next = index + (dx < 0 ? 1 : -1)
                guard sections.indices.contains(next) else { return }
                DesignTokens.Motion.perform(
                    reduceMotion: reduceMotion, animation: .easeInOut(duration: 0.2)
                ) { select(sections[next]) }
            }
    }
    #endif

    /// Extracted from the `.task(id:)` closure so the iOS compiler can
    /// type-check `body` in reasonable time (the inline closure made the
    /// whole body expression explode on the iOS simulator frontend).
    private func handleSectionChange() async {
        // Reset auto-retry flags when switching sections to prevent stale
        // triggers from a previous section firing on the new section's content.
        needsMoreShorts = false
        needsMoreNonShorts = false
        // #62: leaving Subscriptions (or a hard refresh landing back on it) drops
        // any channel filter — a stale filter pointing at a channel that no longer
        // has videos in a freshly reloaded feed would otherwise silently show "no
        // videos" with no obvious explanation.
        subscriptionsFilter = .all
        if selectedSection.type == .playlists {
            queueVideosCount = await CurrentQueueStore.shared.videos.count
        } else if selectedSection.type != .home {
            // Safety net: if sectionVM somehow fell out of sync with selectedSection
            // (e.g., the chip action raced with an in-flight cancellation, or an
            // @Observable tracking gap left the view empty), force a reload.
            if sectionVM.currentSection != selectedSection {
                sectionVM.select(section: selectedSection)
            }
        }
    }

    // MARK: - Content area

    @ViewBuilder
    private var contentArea: some View {
        if selectedSection.type == .home {
            if auth.isSignedIn {
                homeShelves
            } else {
                homeSignedOutPrompt
            }
        } else if selectedSection.type == .channels {
            channelListFeed
                .accessibilityIdentifier("home.sectionContainer")
        } else {
            sectionFeed
                .accessibilityIdentifier("home.sectionContainer")
        }
    }

    @ViewBuilder
    private var channelListFeed: some View {
        if sectionVM.isLoading && sectionVM.subscribedChannels.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if sectionVM.subscribedChannels.isEmpty && !sectionVM.isLoading {
            feedEmptyState
        } else {
            ChannelListView(channels: sectionVM.subscribedChannels) { channel in
                channelDestination = ChannelDestination(channelId: channel.id)
            }
            #if os(iOS)
            .simultaneousGesture(sectionSwipe)
            #endif
        }
    }

    private var homeSignedOutPrompt: some View {
        VStack(spacing: 16) {
            Image(systemName: AppSymbol.personCircleQuestion)
                .font(.system(size: emptyStateIconSize))
                .foregroundStyle(.secondary)
            Text("Sign in to see your feed")
                .font(DesignTokens.Typography.headline)
                .foregroundStyle(.secondary)
            Button("Sign In") { showSignIn = true }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        #if os(iOS)
        .simultaneousGesture(sectionSwipe)
        #endif
    }

    // MARK: - Home shelves  (unified interleaved feed)

    @ViewBuilder
    private var homeShelves: some View {
        let settings = store.settings
        // Cached display lists from HomeViewModel (partitions + view-layer
        // display filters, rebuilt on change) — no filter work per body eval.
        let regularVideos = homeVM.homeDisplayRegularVideos
        let shortsVideos = homeVM.homeDisplayShortsVideos
        if regularVideos.isEmpty && shortsVideos.isEmpty && homeVM.isLoadingAny {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if regularVideos.isEmpty && shortsVideos.isEmpty {
            homeFeedStatusState(settings: settings)
        } else {
            // ShortsRowSection is placed OUTSIDE the ScrollView so it stays
            // pinned at the top while the video grid scrolls beneath it.
            VStack(spacing: 0) {
                if homeVM.error != nil {
                    homeRefreshErrorBanner
                }
                if !shortsVideos.isEmpty {
                    ShortsRowSection(
                        videos: shortsVideos,
                        onSelect: { selectVideo($0, from: shortsVideos) },
                        accessibilityID: "home.shortsRow",
                        loadMore: { homeVM.loadNextShortsPage() }
                    )
                    #if os(tvOS)
                    .focusSection()
                    #endif
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if store.settings.showContinueWatchingShelf, !continueWatchingItems.isEmpty {
                            ContinueWatchingShelf(
                                items: continueWatchingItems,
                                onSelect: { video in
                                    selectVideo(video, from: continueWatchingItems.map(\.video))
                                },
                                onRemove: { item in removeFromContinueWatching(item) }
                            )
                        }
                        // V3: Trending shelf — hidden entirely when trending
                        // came back empty (see TrendingViewModel).
                        if !trendingVM.videos.isEmpty {
                            TrendingShelfView(
                                videos: trendingVM.videos,
                                onSelect: { selectVideo($0, from: trendingVM.videos) },
                                onSeeAll: { trendingDestination = TrendingDestination() }
                            )
                        }
                        VideoGridSection(
                            videos: regularVideos,
                            onSelect: { selectVideo($0, from: regularVideos) },
                            loadMore: { homeVM.loadMoreMerged() }
                        )
                        let isLoadingMore = homeVM.sections.contains { $0.isLoadingMore }
                        if isLoadingMore {
                            ProgressView().frame(maxWidth: .infinity).padding()
                        }
                    }
                }
                .refreshable {
                    homeVM.load()
                    await refreshContinueWatching()
                    await trendingVM.refresh()
                }
                #if os(iOS)
                .simultaneousGesture(sectionSwipe)
                #endif
                #if os(tvOS)
                .focusSection()
                #endif
            }
        }
    }

    /// Explicit signed-in failure/empty state with Retry instead of a blank feed.
    private func homeFeedStatusState(settings: AppSettings) -> some View {
        VStack(spacing: 0) {
            if settings.showContinueWatchingShelf, !continueWatchingItems.isEmpty {
                ContinueWatchingShelf(
                    items: continueWatchingItems,
                    onSelect: { video in
                        selectVideo(video, from: continueWatchingItems.map(\.video))
                    },
                    onRemove: { item in removeFromContinueWatching(item) }
                )
            }
            VStack(spacing: 14) {
                Image(systemName: homeVM.error != nil ? AppSymbol.warning : AppSymbol.tvPlay)
                    .font(.system(size: emptyStateIconSizeSmall))
                    .foregroundStyle(.secondary)
                Text(homeVM.error != nil ? "Couldn't load your feed" : "Nothing here yet")
                    .font(DesignTokens.Typography.title)
                Text(
                    homeVM.error != nil
                        ? "Check your connection and try again."
                        : "Pull to refresh or tap below to try again."
                )
                .font(DesignTokens.Typography.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                Button(homeVM.error != nil ? "Retry" : "Refresh") {
                    homeVM.load()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier(
                    homeVM.error != nil
                        ? AccessibilityID.Home.feedErrorRetryButton : AccessibilityID.Home.feedRefreshButton)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier(
                homeVM.error != nil ? AccessibilityID.Home.feedErrorState : AccessibilityID.Home.feedEmptyState
            )
            .contentShape(Rectangle())
            #if os(iOS)
            .simultaneousGesture(sectionSwipe)
            #endif
        }
    }

    /// Inline non-blocking error banner shown above preserved feed content when a
    /// refresh fails.
    private var homeRefreshErrorBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: AppSymbol.warning)
                .foregroundStyle(appTheme.warning)
            Text("Couldn't refresh your feed.")
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button("Retry") { homeVM.load() }
                .font(DesignTokens.Typography.captionSemibold)
                .accessibilityIdentifier(AccessibilityID.Home.refreshRetryButton)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
        .accessibilityIdentifier(AccessibilityID.Home.refreshErrorBanner)
    }

    // MARK: - Section feed  (non-Home chips)

    @ViewBuilder
    private var sectionFeed: some View {
        if sectionVM.isLoading && sectionVM.videoGroups.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if sectionVM.videoGroups.isEmpty && !sectionVM.isLoading {
            feedEmptyState
        } else {
            feedContent
        }
    }

    private var feedContent: some View {
        let settings = store.settings
        let filterPolicy = ContentFilterPolicy(settings: settings)
        let hideShorts = settings.hideShorts
        let hideShortsShelf = !InterfaceClutterPolicy.showsHomeShortsShelf(settings: settings)
        let hideMostRelevantSection = selectedSection.type == .subscriptions && settings.hideMostRelevantSection
        let hideLiveShorts = settings.hideLiveShorts
        let hideVideoPremieres = settings.hideVideoPremieres
        let isShorts = selectedSection.type == .shorts
        let applyHideShorts = hideShorts && selectedSection.type != .history
        // #121: History is the one place watched videos are the point — never filtered.
        let applyHideWatched = settings.hideWatchedVideos && selectedSection.type != .history
        let hideWatchedThreshold = settings.hideWatchedThreshold
        // #62: channel filter only applies to (and is only shown for) Subscriptions —
        // it wouldn't make sense for a single-source list like a specific Channel page,
        // and Home mixes recommendations that don't necessarily come from a subscription.
        let isSubscriptions = selectedSection.type == .subscriptions
        // W12: generalize the #62 single-channel filter to a channel-ID set.
        // nil = All (no filtering); a set (single channel, or a group's live
        // membership) keeps only videos whose channelId is in the set —
        // videos with no channelId never match, exactly as under #62.
        let effectiveChannelIDs: Set<String>? =
            isSubscriptions
            ? SubscriptionFeedFilter.resolvedChannelIDs(filter: subscriptionsFilter, groups: groupsStore.groups)
            : nil

        // Pinned shorts row: shown above the scrollable content for all chips
        // except the Shorts chip itself (which shows a full vertical list instead).
        // For Recommended, use the separately-fetched recommendedShortsVideos so
        // there is no double-counting with the grid below.
        // For all other chips, extract any shorts that appear in the video groups.
        let pinnedShorts: [Video]
        if isShorts || applyHideShorts || hideShortsShelf {
            pinnedShorts = []
        } else if selectedSection.type == .recommended {
            pinnedShorts = filterPolicy.filter(
                sectionVM.recommendedShortsVideos.filter { !hideLiveShorts || !($0.isLive && $0.isShort) })
        } else {
            pinnedShorts = filterPolicy.filter(
                sectionVM.flattenedVideos.filter(\.isShort).filter {
                    !hideLiveShorts || !($0.isLive && $0.isShort)
                })
        }

        let rowGroups: [VideoGroup] = sectionVM.videoGroups.filter { $0.layout == .row }.map { g in
            var copy = g
            var videos = g.videos
            if applyHideShorts { videos = videos.filter { !$0.isShort } }
            if hideMostRelevantSection { videos = videos.filter { !$0.isMostRelevant } }
            if hideLiveShorts { videos = videos.filter { !($0.isLive && $0.isShort) } }
            if hideVideoPremieres { videos = videos.filter { !$0.isUpcoming } }
            if applyHideWatched { videos = videos.filter { !$0.isWatched(threshold: hideWatchedThreshold) } }
            if let effectiveChannelIDs { videos = videos.filter { effectiveChannelIDs.contains($0.channelId ?? "") } }
            videos = filterPolicy.filter(videos)
            copy.videos = videos
            return copy
        }
        // For non-Shorts chips, exclude shorts from the grid — they appear in the
        // pinned row above. For the Shorts chip itself, keep all videos.
        // VStack (not LazyVStack) is required here. LazyVGrid inside LazyVStack
        // collapses to zero height — grid items become invisible and non-tappable
        // because LazyVStack never provides a measured height to LazyVGrid.
        // Row groups are few (typically ≤15 carousels) so eager rendering is fine.
        let gridVideos: [Video] = {
            var videos = sectionVM.videoGroups.filter { $0.layout != .row }.flatMap(\.videos)
            if applyHideShorts { videos = videos.filter { !$0.isShort } }
            if hideMostRelevantSection { videos = videos.filter { !$0.isMostRelevant } }
            if hideLiveShorts { videos = videos.filter { !($0.isLive && $0.isShort) } }
            if hideVideoPremieres { videos = videos.filter { !$0.isUpcoming } }
            if applyHideWatched { videos = videos.filter { !$0.isWatched(threshold: hideWatchedThreshold) } }
            if let effectiveChannelIDs { videos = videos.filter { effectiveChannelIDs.contains($0.channelId ?? "") } }
            videos = videos.filter { isShorts || !$0.isShort }
            return filterPolicy.filter(videos)
        }()

        // #62: distinct (channelId, channelTitle) pairs across the currently loaded
        // Subscriptions videos, for the channel-filter menu. Derived client-side from
        // whatever's already loaded — no extra network call — so it only ever offers
        // channels with at least one video in the feed right now, not literally every
        // channel the user follows (a channel with zero recent uploads has nothing to
        // filter to anyway).
        let availableChannels: [(id: String, title: String)] = {
            guard isSubscriptions else { return [] }
            var seen = Set<String>()
            var result: [(id: String, title: String)] = []
            for video in sectionVM.flattenedVideos {
                guard let channelId = video.channelId, !settings.blockedChannels.keys.contains(channelId),
                    seen.insert(channelId).inserted
                else { continue }
                result.append((id: channelId, title: video.channelTitle))
            }
            return result.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }()

        // W12: channel-menu title reflects the active filter kind. Under `.all`
        // and for an unmatched `.channel` this is byte-identical to the #62 label.
        let subscriptionsFilterTitle: String = {
            switch subscriptionsFilter {
            case .all:
                return "All Channels"
            case .channel(let id):
                return availableChannels.first(where: { $0.id == id })?.title ?? "All Channels"
            case .group(let id):
                return groupsStore.group(id: id)?.name ?? "All Channels"
            }
        }()
        // W12: an active channel/group filter that matches nothing (empty
        // group, or channels with no loaded videos) gets an explicit empty
        // state instead of a blank feed.
        let subscriptionsFilterEmpty =
            effectiveChannelIDs != nil && gridVideos.isEmpty && rowGroups.allSatisfy { $0.videos.isEmpty }

        // The raw last video of the last group is the canonical pagination trigger for
        // loadMoreIfNeeded — it checks membership in videoGroups.last, so passing a
        // filtered (non-short) video won't match if the last group is all-shorts.
        // Both the shorts row and the grid use this as their loadMore trigger so
        // either reaching the end of the shorts row OR scrolling to the bottom of
        // the main content independently triggers the next page load.
        let paginationTrigger: Video? = sectionVM.videoGroups.last?.videos.last

        return VStack(spacing: 0) {
            // W12: subscription group chips, above the #62 channel menu.
            // Shown whenever there is something to filter between. Tapping the
            // selected chip again returns to All; the trailing button opens
            // group management (also how the first group is created).
            // NEW-ID (literal, flagged for AccessibilityID registration):
            // home.subscriptionGroupsManageButton, home.subscriptionGroupChip.<groupId>
            if isSubscriptions, !groupsStore.groups.isEmpty || availableChannels.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(groupsStore.groups) { group in
                            subscriptionGroupChip(group)
                        }
                        Button {
                            showSubscriptionGroupsManage = true
                        } label: {
                            Label("Manage groups", systemImage: AppSymbol.sliderHorizontal)
                                .font(DesignTokens.Typography.subheadline.weight(.medium))
                                .padding(.horizontal, 15)
                                .padding(.vertical, 7.5)
                                .foregroundStyle(Color.primary.opacity(0.92))
                                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Manage channel groups")
                        .accessibilityIdentifier("home.subscriptionGroupsManageButton")
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                }
                .accessibilityIdentifier("home.subscriptionGroupChips")
            }
            // #62: channel filter, Subscriptions only. Hidden entirely when there's
            // nothing to filter between (0 or 1 distinct channels loaded).
            if isSubscriptions, availableChannels.count > 1 {
                HStack {
                    Menu {
                        Button {
                            subscriptionsFilter = .all
                        } label: {
                            if subscriptionsFilter == .all {
                                Label("All Channels", systemImage: "checkmark")
                            } else {
                                Text("All Channels")
                            }
                        }
                        Divider()
                        ForEach(availableChannels, id: \.id) { channel in
                            Button {
                                subscriptionsFilter = .channel(id: channel.id)
                            } label: {
                                if subscriptionsFilter.channelID == channel.id {
                                    Label(channel.title, systemImage: "checkmark")
                                } else {
                                    Text(channel.title)
                                }
                            }
                        }
                    } label: {
                        Label(
                            subscriptionsFilterTitle,
                            systemImage: "line.3.horizontal.decrease.circle"
                        )
                        .font(DesignTokens.Typography.subheadline)
                    }
                    .accessibilityIdentifier("home.subscriptionsChannelFilter")
                    Spacer()
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
            }
            // Pinned ShortsRowSection — outside the ScrollView so it stays fixed
            // at the top while the video content below scrolls.
            if !pinnedShorts.isEmpty {
                ShortsRowSection(
                    videos: pinnedShorts,
                    onSelect: { selectVideo($0, from: pinnedShorts) },
                    accessibilityID: selectedSection.type == .recommended
                        ? "recommended.shortsRow"
                        : "browse.shortsRow",
                    loadMore: {
                        // Reaching the end of the shorts row means the user wants more
                        // content of ALL types — set both flags so onChange keeps
                        // retrying until both shorts AND non-shorts have grown (or pages
                        // are exhausted). Without setting needsMoreNonShorts here, pages
                        // that arrive with only non-shorts would not re-trigger the loop.
                        let allVideos = sectionVM.flattenedVideos
                        shortsCountAtTrigger = allVideos.filter(\.isShort).count
                        nonShortsCountAtTrigger = allVideos.filter { !$0.isShort }.count
                        needsMoreShorts = true
                        needsMoreNonShorts = true
                        if let last = paginationTrigger {
                            sectionVM.loadMoreIfNeeded(lastVideo: last)
                        }
                    }
                )
                #if os(tvOS)
                .focusSection()
                #endif
            }
            if isShorts {
                // Shorts chip: vertical portrait card list driven by ShortsRowSection's
                // internal ScrollView. frame(maxHeight: .infinity) ensures the internal
                // ScrollView gets the full remaining height rather than sizing to content.
                let shortsVideos = filterPolicy.filter(sectionVM.flattenedVideos)
                ShortsRowSection(
                    videos: shortsVideos,
                    onSelect: { selectVideo($0, from: shortsVideos) },
                    accessibilityID: "shorts.section",
                    loadMore: {
                        // Set retry flag so onChange keeps fetching pages until the
                        // Shorts chip has more videos — guards in loadMoreIfNeeded
                        // prevent duplicate in-flight requests.
                        shortsCountAtTrigger = sectionVM.flattenedVideos.count
                        needsMoreShorts = true
                        if let last = paginationTrigger {
                            sectionVM.loadMoreIfNeeded(lastVideo: last)
                        }
                    },
                    scrollAxis: .vertical
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                #if os(tvOS)
                .focusSection()
                #endif
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if selectedSection.type == .playlists, queueVideosCount > 0 {
                            currentQueueRow
                        }
                        if subscriptionsFilterEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: AppSymbol.tvPlay)
                                    .font(.system(size: emptyStateIconSizeSmall))
                                    .foregroundStyle(.secondary)
                                Text(
                                    subscriptionsFilter.groupID != nil
                                        ? "No videos from this group yet"
                                        : "No videos from this channel yet"
                                )
                                .font(DesignTokens.Typography.title)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                if subscriptionsFilter.groupID != nil {
                                    Button("Manage groups") { showSubscriptionGroupsManage = true }
                                        .buttonStyle(.bordered)
                                        .accessibilityIdentifier("home.subscriptionGroupEmptyManageButton")
                                }
                            }
                            .padding(.horizontal, 24)
                            .padding(.vertical, 32)
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("home.subscriptionGroupEmptyState")
                        }
                        ForEach(rowGroups) { group in
                            if let title = group.title, !title.isEmpty {
                                Text(title)
                                    .font(DesignTokens.Typography.headline)
                                    .padding(.horizontal)
                                    .padding(.top, 16)
                                    .padding(.bottom, 4)
                            }
                            VideoRowSection(videos: group.videos, onSelect: { selectVideo($0, from: group.videos) })
                        }
                        if !gridVideos.isEmpty {
                            VideoGridSection(
                                videos: gridVideos,
                                onSelect: { selectVideo($0, from: gridVideos) },
                                loadMore: {
                                    // Reaching the end of the grid means the user wants
                                    // more content of ALL types — set both flags so
                                    // onChange keeps retrying until both non-shorts AND
                                    // shorts have grown (or pages are exhausted). Without
                                    // setting needsMoreShorts here, pages that contain
                                    // only shorts (no new grid videos) would stall the
                                    // retry — and the pinned shorts row would never grow
                                    // unless the user also manually scrolls it to the end.
                                    let allVideos = sectionVM.flattenedVideos
                                    nonShortsCountAtTrigger = allVideos.filter { !$0.isShort }.count
                                    shortsCountAtTrigger = allVideos.filter(\.isShort).count
                                    needsMoreNonShorts = true
                                    needsMoreShorts = true
                                    if let last = paginationTrigger {
                                        sectionVM.loadMoreIfNeeded(lastVideo: last)
                                    }
                                }
                            )
                        }
                        if sectionVM.isLoading {
                            ProgressView().frame(maxWidth: .infinity).padding()
                        }
                    }
                }
                .accessibilityIdentifier("home.sectionFeed")
                .refreshable { sectionVM.loadContent(refresh: true) }
                #if os(iOS)
                .simultaneousGesture(sectionSwipe)
                #endif
                #if os(tvOS)
                .focusSection()
                #endif
            }
        }
        .onChange(of: sectionVM.flattenedVideos.count) { _, _ in
            // After each page load, check whether the type(s) each trigger was
            // waiting for actually appeared. Compare against the count snapshot
            // recorded when the scroll trigger fired — NOT the last-page slice,
            // which for mergeIntoFirstGroup sections is the entire accumulated
            // list (making "does last page have shorts?" always true after the
            // first short ever arrived).
            //
            // loadMoreIfNeeded's own guards (nextPageToken, isLoadingMore) prevent
            // runaway loops — pagination stops when pages are exhausted or a load
            // is already in flight.
            let isShortsSectionActive = selectedSection.type == .shorts
            let applyHide = store.settings.hideShorts && selectedSection.type != .history
            guard !applyHide,
                let trigger = sectionVM.videoGroups.last?.videos.last
            else { return }

            let allVideos = sectionVM.flattenedVideos
            var shouldTrigger = false

            if isShortsSectionActive {
                // Shorts chip: all videos are shorts — compare total count against snapshot.
                // Keep triggering until the count grows or pages are exhausted.
                if needsMoreShorts {
                    let hasMorePages = sectionVM.videoGroups.last?.nextPageToken != nil
                    if allVideos.count > shortsCountAtTrigger {
                        needsMoreShorts = false  // new shorts arrived — satisfied
                    } else if !hasMorePages {
                        needsMoreShorts = false  // no more pages — stop
                    } else {
                        shouldTrigger = true  // page had nothing new — fetch another
                    }
                }
            } else {
                // Mixed feed: check each type independently.
                if needsMoreShorts {
                    let hasMorePages = sectionVM.videoGroups.last?.nextPageToken != nil
                    let currentShortsCount = allVideos.filter(\.isShort).count
                    if currentShortsCount > shortsCountAtTrigger {
                        needsMoreShorts = false  // pinned row got new shorts — satisfied
                    } else if !hasMorePages {
                        needsMoreShorts = false  // no more pages — stop
                    } else {
                        shouldTrigger = true  // page had no new shorts — fetch another
                    }
                }

                if needsMoreNonShorts {
                    let hasMorePages = sectionVM.videoGroups.last?.nextPageToken != nil
                    let currentNonShortsCount = allVideos.filter { !$0.isShort }.count
                    if currentNonShortsCount > nonShortsCountAtTrigger {
                        needsMoreNonShorts = false  // grid got new regular videos — satisfied
                    } else if !hasMorePages {
                        needsMoreNonShorts = false  // no more pages — stop
                    } else {
                        shouldTrigger = true  // page had no new regulars — fetch another
                    }
                }
            }

            if shouldTrigger {
                sectionVM.loadMoreIfNeeded(lastVideo: trigger)
            }
        }
    }

    // MARK: - Subscription groups (W12)

    /// Subscribed channels offered by the group-management sheet: the
    /// Subscriptions section's known channels, unioned with channels that
    /// appear in the loaded feed, deduplicated by ID and sorted by title.
    private var subscriptionManageChannels: [(id: String, title: String)] {
        var byID: [String: String] = [:]
        for channel in sectionVM.subscribedChannels {
            byID[channel.id] = channel.title
        }
        for video in sectionVM.flattenedVideos {
            guard let channelId = video.channelId, byID[channelId] == nil else { continue }
            byID[channelId] = video.channelTitle
        }
        return byID.map { (id: $0.key, title: $0.value) }.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    /// One group filter chip. Visual pill stays compact; the 44pt frame is
    /// the hit area (same pattern as the section chips).
    /// NEW-ID (literal, flagged for AccessibilityID registration):
    /// home.subscriptionGroupChip.<groupId>
    private func subscriptionGroupChip(_ group: SubscriptionChannelGroup) -> some View {
        let isSelected = subscriptionsFilter == .group(id: group.id)
        return Button {
            subscriptionsFilter = isSelected ? .all : .group(id: group.id)
        } label: {
            Text(group.name)
                .font(DesignTokens.Typography.subheadline.weight(isSelected ? .semibold : .medium))
                .padding(.horizontal, 15)
                .padding(.vertical, 7.5)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        DesignTokens.Brand.selectedChipGradientStart,
                                        DesignTokens.Brand.selectedChipGradientEnd,
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .shadow(color: appTheme.brandAccent.opacity(0.38), radius: 8, y: 2)
                    } else {
                        Capsule()
                            .fill(.ultraThinMaterial)
                            .overlay(
                                Capsule()
                                    .fill(DesignTokens.Surface.fill(opacity: 0.05))
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(DesignTokens.Surface.border(opacity: 0.15), lineWidth: 0.8)
                            )
                    }
                }
                .foregroundStyle(
                    isSelected
                        ? DesignTokens.Brand.selectedChipText
                        : Color.primary.opacity(0.92)
                )
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityLabel(group.name)
        .accessibilityIdentifier("home.subscriptionGroupChip.\(group.id)")
    }

    @ViewBuilder private var currentQueueRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "list.number")
                .font(.system(size: queueRowIconSize))
                .frame(width: 44, height: 44)
                .foregroundStyle(appTheme.brandAccent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Current Queue")
                    .font(DesignTokens.Typography.subheadline)
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)
                Text("\(queueVideosCount) video\(queueVideosCount == 1 ? "" : "s")")
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture {
            selectedPlaylist = Video(
                id: CurrentQueueStore.playlistID,
                title: "Current Queue",
                channelTitle: ""
            )
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("home.currentQueueRow")
        Divider().padding(.horizontal)
    }

    private var feedEmptyState: some View {
        VStack(spacing: 16) {
            if sectionVM.isAuthRequired && !auth.isSignedIn {
                Image(systemName: AppSymbol.personCircleWarning)
                    .font(.system(size: emptyStateIconSize))
                    .foregroundStyle(.secondary)
                Text("Sign in to see this section")
                    .font(DesignTokens.Typography.title)
                Text("Your Google account is required.")
                    .font(DesignTokens.Typography.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Sign In") { showSignIn = true }
                    .buttonStyle(.borderedProminent)
            } else if !auth.isSignedIn && (selectedSection.type == .subscriptions || selectedSection.type == .channels)
            {
                Image(systemName: "person.badge.plus")
                    .font(.system(size: emptyStateIconSize))
                    .foregroundStyle(.secondary)
                Text("Follow channels to see their latest videos here")
                    .font(DesignTokens.Typography.title)
                    .multilineTextAlignment(.center)
                Text("Search for a channel and tap Follow.")
                    .font(DesignTokens.Typography.subheadline)
                    .foregroundStyle(.secondary)
                Button("Search") {
                    NotificationCenter.default.post(name: .navigateToSearch, object: nil)
                }
                .buttonStyle(.borderedProminent)
            } else {
                Image(systemName: AppSymbol.tvPlay)
                    .font(.system(size: emptyStateIconSize))
                    .foregroundStyle(.secondary)
                Text("Nothing here yet")
                    .font(DesignTokens.Typography.title)
                    .foregroundStyle(.secondary)
                Button("Refresh") { sectionVM.loadContent(refresh: true) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        #if os(iOS)
        .simultaneousGesture(sectionSwipe)
        #endif
    }

    // MARK: - Continue watching

    @MainActor
    private func refreshContinueWatching() async {
        let entries = LocalWatchHistoryStore.shared.entries
        let states = await VideoStateStore.shared.inProgress(limit: LocalWatchHistoryStore.maxEntries)
        continueWatchingItems = ContinueWatchingBuilder.build(entries: entries, states: states)
    }

    private func removeFromContinueWatching(_ item: ContinueWatchingItem) {
        LocalWatchHistoryStore.shared.remove(videoId: item.video.id)
        Task { await VideoStateStore.shared.clear(videoId: item.video.id) }
        continueWatchingItems.removeAll { $0.id == item.id }
    }

    // MARK: - Video selection

    private func selectVideo(_ video: Video, from groupVideos: [Video]) {
        if video.playlistId == video.id {
            selectedPlaylist = video
        } else if video.isShort {
            #if os(iOS)
            let shorts = groupVideos.filter { $0.isShort }
            let idx = shorts.firstIndex(where: { $0.id == video.id }) ?? 0
            shortsPresentation = ShortsPresentation(videos: shorts, startIndex: idx)
            #else
            selectedVideo = video
            #endif
        } else {
            #if os(iOS)
            playerRouter.open(video: video, api: api)
            #else
            selectedVideo = video
            #endif
        }
    }
}

// MARK: - ContinueWatchingShelf

/// Horizontal "Continue watching" shelf shown above the Home grid: at most 10
/// in-progress videos joined from LocalWatchHistoryStore + VideoStateStore.
struct ContinueWatchingShelf: View {
    let items: [ContinueWatchingItem]
    let onSelect: (Video) -> Void
    let onRemove: (ContinueWatchingItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Continue watching")
                    .font(DesignTokens.Typography.headline)
                Spacer()
            }
            .padding(.horizontal)
            .padding(.top, 12)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(items) { item in
                        ContinueWatchingCard(
                            item: item,
                            onSelect: { onSelect(item.video) },
                            onRemove: { onRemove(item) }
                        )
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 4)
            }
        }
        .accessibilityIdentifier("home.continueWatchingShelf")
    }
}

private struct ContinueWatchingCard: View {
    let item: ContinueWatchingItem
    let onSelect: () -> Void
    let onRemove: () -> Void

    // Per-cell view: token constants only, no per-cell appTheme environment read.
    @ScaledMetric(relativeTo: .body) private var removeGlyphSize: CGFloat = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ThumbnailFillView(
                primaryURL: item.video.thumbnailURL,
                fallbackURLs: item.video.thumbnailFallbackURLs
            )
            .frame(width: 220, height: 124)
            .overlay(alignment: .bottom) {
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
                            .frame(width: max(0, min(1, item.watchedFraction)) * geo.size.width)
                    }
                }
                .frame(height: 3.5)
            }
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                    .strokeBorder(DesignTokens.Surface.border(opacity: 0.12), lineWidth: 1)
            )
            .overlay(alignment: .topTrailing) {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: removeGlyphSize, weight: .bold))
                        .foregroundStyle(DesignTokens.Overlay.onMediaText)
                        .frame(width: 24, height: 24)
                        .background(.ultraThinMaterial, in: Circle())
                        .background(
                            DesignTokens.Overlay.mediaScrim(opacity: DesignTokens.Overlay.progressTrackOpacity),
                            in: Circle()
                        )
                        // 24pt visual glyph disc, 44pt hit area centered on it.
                        .frame(width: DesignTokens.Layout.minTapTarget, height: DesignTokens.Layout.minTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(2)
                .accessibilityLabel(Text("Remove from Continue Watching"))
                .accessibilityIdentifier("continueWatching.remove.\(item.id)")
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onSelect)

            Text(item.video.title.isEmpty ? "Short" : item.video.title)
                .font(DesignTokens.Typography.subheadlineSemibold)
                .foregroundStyle(.primary)
                .lineLimit(2)
            if !item.video.channelTitle.isEmpty {
                Text(item.video.channelTitle)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: 220, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("continueWatching.card.\(item.id)")
    }
}
