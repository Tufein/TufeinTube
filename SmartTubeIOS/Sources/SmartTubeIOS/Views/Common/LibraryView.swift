import SmartTubeIOSCore
import SwiftUI

// MARK: - LibraryView
//
// Shows subscriptions, playlists, watch history and liked videos for the
// signed-in account.  Mirrors the Android launcher activities for
// Subscriptions, Playlists, History and Channels.

public struct LibraryView: View {
    @Environment(AuthService.self) private var auth
    @Environment(BrowseViewModel.self) private var browseVM
    @Environment(\.innerTubeAPI) private var api
    @Environment(SettingsStore.self) private var store
    @State private var selectedSection: LibrarySection = .subscriptions
    @State private var selectedVideo: Video?
    @State private var selectedPlaylist: Video?
    @State private var channelDestination: ChannelDestination?
    @State private var scrollStore = ScrollOffsetStore()
    @State private var savedScrollOffset: CGFloat? = nil
    @State private var restoreOffset: CGFloat? = nil
    @State private var queueVideosCount: Int = 0
    @State private var showCreatePlaylist = false
    @State private var newPlaylistTitle = ""
    @State private var isCreatingPlaylist = false
    @State private var createPlaylistError: String?
    @State private var showClearHistoryConfirm = false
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
        case rss = "RSS Feeds"
        case downloads = "Downloads"

        #if os(tvOS) || !ENABLE_DOWNLOADS
        // Downloads saves to Photos library — not supported on tvOS, and compiled out of
        // App Store builds (guideline 5.2.3). Exclude the chip by hiding it from allCases.
        static var allCases: [LibrarySection] {
            [.subscriptions, .history, .liked, .playlists, .rss]
        }
        #endif

        var id: String { rawValue }
        var browseSectionType: BrowseSection.SectionType {
            switch self {
            case .subscriptions: return .subscriptions
            case .history: return .history
            case .liked: return .history  // not used — LikedVideosContent loads LL directly
            case .playlists: return .playlists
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
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes your on-device watch history and saved resume positions from Continue watching.")
        }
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

    private var libraryContent: some View {
        VStack(spacing: 0) {
            #if os(tvOS)
            HStack(spacing: 8) {
                ForEach(LibrarySection.allCases) { sec in
                    let isSelected = selectedSection == sec
                    Button {
                        guard selectedSection != sec else { return }
                        selectedSection = sec
                    } label: {
                        Text(sec.rawValue)
                            .font(.headline)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 12)
                            .background(
                                (isSelected || focusedSection == sec) ? Color.primary : Color.secondary.opacity(0.15),
                                in: Capsule()
                            )
                            .foregroundStyle(
                                (isSelected || focusedSection == sec) ? Color(white: 0) : Color.primary
                            )
                    }
                    .buttonStyle(.borderless)
                    .scaleEffect(focusedSection == sec ? 1.12 : 1.0)
                    .animation(.easeInOut(duration: 0.15), value: focusedSection)
                    .animation(.easeInOut(duration: 0.15), value: selectedSection)
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                    .accessibilityIdentifier("library.chip.\(sec.rawValue.lowercased())")
                    .focused($focusedSection, equals: sec)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)
            .focusSection()
            .defaultFocus($focusedSection, selectedSection)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("library.chipBar")
            #else
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Library")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                    Spacer()
                    if selectedSection == .playlists, auth.isSignedIn {
                        Button {
                            newPlaylistTitle = ""
                            showCreatePlaylist = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 16, weight: .semibold))
                                .frame(width: 34, height: 34)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .disabled(isCreatingPlaylist)
                        .accessibilityIdentifier("library.newPlaylistButton")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                Picker("Library Section", selection: $selectedSection) {
                    ForEach(LibrarySection.allCases) { sec in
                        Text(sec.rawValue).tag(sec)
                            .accessibilityIdentifier("library.picker.\(sec.rawValue.lowercased())")
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("library.sectionPicker")
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .background(.ultraThinMaterial)
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.75)
            #endif

            Group {
                if selectedSection == .rss {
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
                } else if browseVM.isLoading && browseVM.videoGroups.flatMap({ $0.videos }).isEmpty {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if browseVM.videoGroups.flatMap({ $0.videos }).isEmpty && !browseVM.isLoading {
                    emptyLibraryView
                } else {
                    let applyHideShorts = store.settings.hideShorts && selectedSection != .history
                    let filterPolicy = ContentFilterPolicy(settings: store.settings)
                    let videos = filterPolicy.filter(
                        browseVM.videoGroups.flatMap { $0.videos }
                            .filter { !applyHideShorts || !$0.isShort })
                    ScrollView {
                        // KVO reader — always present; writes to ScrollOffsetStore
                        // without triggering SwiftUI re-renders on every scroll tick.
                        #if os(iOS) || os(tvOS)
                        ScrollOffsetReader(store: scrollStore)
                            .frame(width: 0, height: 0)
                        #endif

                        if browseVM.isLoading && videos.isEmpty {
                            ProgressView().frame(maxWidth: .infinity).padding()
                        }
                        if selectedSection == .playlists, queueVideosCount > 0 {
                            currentQueueRow
                        }
                        if selectedSection == .history, !videos.isEmpty {
                            HStack {
                                Spacer()
                                Button(role: .destructive) {
                                    showClearHistoryConfirm = true
                                } label: {
                                    Label("Clear History", systemImage: "trash")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("library.clearHistoryButton")
                            }
                            .padding(.horizontal)
                            .padding(.top, 8)
                        }
                        VideoGridSection(
                            videos: videos,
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
                        // Offset restorer — always present; no-op when restoreOffset is nil.
                        #if os(iOS) || os(tvOS)
                        ScrollOffsetRestorer(targetOffset: restoreOffset) {
                            restoreOffset = nil
                        }
                        .frame(width: 0, height: 0)
                        #endif

                        if browseVM.isLoading && !videos.isEmpty {
                            ProgressView().frame(maxWidth: .infinity).padding()
                        }
                    }
                    .refreshable {
                        browseVM.loadContent(
                            for: BrowseSection(
                                id: selectedSection.id,
                                title: selectedSection.rawValue,
                                type: selectedSection.browseSectionType
                            ),
                            refresh: true
                        )
                    }
                }
            }
        }
        .onChange(of: selectedSection) { _, section in
            guard section != .rss && section != .downloads && section != .liked else { return }
            browseVM.select(
                section: BrowseSection(
                    id: section.id,
                    title: section.rawValue,
                    type: section.browseSectionType
                ))
        }
        .onChange(of: store.settings.hideMostRelevantSection) { _, _ in
            guard selectedSection == .subscriptions else { return }
            browseVM.reload(
                section: BrowseSection(
                    id: selectedSection.id,
                    title: selectedSection.rawValue,
                    type: selectedSection.browseSectionType
                ))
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
            browseVM.setSettingsProvider(store)
            guard selectedSection != .rss && selectedSection != .downloads && selectedSection != .liked else { return }
            browseVM.select(
                section: BrowseSection(
                    id: selectedSection.id,
                    title: selectedSection.rawValue,
                    type: selectedSection.browseSectionType
                ))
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

    @ViewBuilder private var currentQueueRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "list.number")
                .font(.title2)
                .frame(width: 44, height: 44)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Current Queue")
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)
                Text("\(queueVideosCount) video\(queueVideosCount == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.secondary)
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
        .accessibilityIdentifier("library.currentQueueRow")
        Divider().padding(.horizontal)
    }

    @ViewBuilder private var emptyLibraryView: some View {
        if !auth.isSignedIn && selectedSection == .subscriptions {
            VStack(spacing: 16) {
                Image(systemName: "person.badge.plus")
                    .font(.system(size: 60))
                    .foregroundStyle(.secondary)
                Text("Follow channels to see their latest videos here")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Search") {
                    NotificationCenter.default.post(name: .navigateToSearch, object: nil)
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 16) {
                Image(systemName: AppSymbol.stackLayers)
                    .font(.system(size: 60))
                    .foregroundStyle(.secondary)
                Text("Nothing here yet")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

}

extension LibraryView {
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
                .font(.system(size: 60))
                .foregroundStyle(.secondary)
            Text("Sign in to see your \(selectedSection.rawValue.lowercased())")
                .font(.headline)
                .foregroundStyle(.secondary)
            NavigationLink("Sign In") {
                SignInView()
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
    @State private var vm: PlaylistViewModel

    init(api: InnerTubeAPI, onSelect: @escaping (Video) -> Void) {
        self.api = api
        self.onSelect = onSelect
        _vm = State(initialValue: PlaylistViewModel(api: api))
    }

    private var displayVideos: [Video] {
        vm.videos.filter { !store.settings.hideShorts || !$0.isShort }
    }

    var body: some View {
        Group {
            if vm.isLoading && vm.videos.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = vm.error, vm.videos.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 44))
                        .foregroundStyle(.secondary)
                    Text("Could Not Load Liked Videos")
                        .font(.headline)
                    Text(error.localizedDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Retry") {
                        vm.error = nil
                        vm.load(playlistId: "LL", refresh: true)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if displayVideos.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "hand.thumbsup")
                        .font(.system(size: 54))
                        .foregroundStyle(.secondary)
                    Text("No liked videos yet")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                    if vm.isLoading {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    }
                }
                .refreshable { vm.load(playlistId: "LL", refresh: true) }
            }
        }
        .task { vm.load(playlistId: "LL") }
    }
}
