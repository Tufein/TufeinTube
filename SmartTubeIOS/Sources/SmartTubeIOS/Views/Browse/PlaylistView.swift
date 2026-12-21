// swiftlint:disable file_length
import SmartTubeIOSCore
import SwiftUI

// MARK: - PlaylistCloner (V5 library polish)
//
// Clone = create a copy of the source playlist. Signed-in account clones
// mirror the Library V4 playlist-import apply loop exactly: create the new
// playlist empty (`createPlaylist(title:videoIds: [])`), then add videos one
// by one so each failure is reported by name instead of aborting the clone.
// Guest clones use one bulk `PlaylistBookmarksStore.createLocalPlaylist`
// call (atomic: all or nothing). Dependencies are closures so unit tests can
// drive ordering/failure semantics without a live `InnerTubeAPI`.
enum PlaylistCloner {

    struct Failure: Equatable, Sendable {
        let videoId: String
        let title: String
        let message: String

        var displayName: String { title.isEmpty ? videoId : title }
    }

    struct AccountOutcome: Equatable, Sendable {
        let playlistId: String?
        let succeededVideoIds: [String]
        let failures: [Failure]
        let totalCount: Int
    }

    /// The clone keeps the source title; a missing title (or this view's
    /// opened-with-the-playlist-ID fallback) clones as "Cloned Playlist".
    static func cloneTitle(sourceTitle: String, sourcePlaylistId: String) -> String {
        let trimmed = sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != sourcePlaylistId ? trimmed : "Cloned Playlist"
    }

    /// Clone order: trimmed, empties dropped, duplicates removed keeping
    /// first occurrence — the same snapshot semantics as saving the queue
    /// (`QueuePlaylistSaver`), so a playlist holding one video twice clones
    /// it once, matching every other create flow in the app.
    static func orderedVideoIds(from videos: [Video]) -> [String] {
        QueuePlaylistSaver.snapshotVideoIds(from: videos)
    }

    /// Every page of the source playlist, following continuations with a
    /// cycle guard (the Library bookmarked-export loop): a repeated token
    /// ends the walk instead of looping forever.
    @MainActor
    static func fetchAllVideos(
        playlistId: String,
        fetchPage: (String, String?) async throws -> VideoGroup
    ) async throws -> [Video] {
        var videos: [Video] = []
        var token: String?
        var seenTokens = Set<String>()
        while true {
            let group = try await fetchPage(playlistId, token)
            videos.append(contentsOf: group.videos)
            guard let next = group.nextPageToken, !next.isEmpty,
                seenTokens.insert(next).inserted
            else { break }
            token = next
        }
        return videos
    }

    /// Account clone: creates an empty playlist, then adds each video in
    /// order, collecting per-item failures (by video title) and continuing
    /// past them. A failed/empty creation adds nothing and reports one
    /// failure with no playlist ID.
    @MainActor
    static func cloneToAccount(
        title: String,
        videos: [Video],
        videoIds: [String],
        createPlaylist: (String, [String]) async throws -> String?,
        addVideo: (String, String) async throws -> Void
    ) async -> AccountOutcome {
        let titleById = Dictionary(
            videos.map { ($0.id, $0.title) },
            uniquingKeysWith: { first, _ in first }
        )
        guard !videoIds.isEmpty else {
            return AccountOutcome(
                playlistId: nil,
                succeededVideoIds: [],
                failures: [
                    Failure(videoId: "", title: title, message: "This playlist has no videos to clone.")
                ],
                totalCount: 0
            )
        }
        do {
            guard let playlistId = try await createPlaylist(title, []), !playlistId.isEmpty else {
                throw APIError.unavailable("Playlist could not be created.")
            }
            var succeeded: [String] = []
            var failures: [Failure] = []
            for videoId in videoIds {
                do {
                    try await addVideo(playlistId, videoId)
                    succeeded.append(videoId)
                } catch {
                    failures.append(
                        Failure(
                            videoId: videoId,
                            title: titleById[videoId] ?? "",
                            message: error.localizedDescription
                        ))
                }
            }
            return AccountOutcome(
                playlistId: playlistId,
                succeededVideoIds: succeeded,
                failures: failures,
                totalCount: videoIds.count
            )
        } catch {
            return AccountOutcome(
                playlistId: nil,
                succeededVideoIds: [],
                failures: [Failure(videoId: "", title: title, message: error.localizedDescription)],
                totalCount: videoIds.count
            )
        }
    }

    /// Guest clone: one bulk store call (one persist, all or nothing).
    /// Returns `nil` — creating nothing — for an empty video list; a blank
    /// title is likewise rejected by the store.
    @MainActor
    static func cloneToLocal(
        title: String,
        videoIds: [String],
        into store: PlaylistBookmarksStore
    ) -> LocalPlaylist? {
        guard !videoIds.isEmpty else { return nil }
        return store.createLocalPlaylist(title: title, videoIds: videoIds)
    }
}

// MARK: - PlaylistShufflePlay (V5 library polish)

/// Shuffle-play ordering: a shuffled copy of the displayed videos. The
/// source playlist itself is never mutated — the shuffled copy only seeds
/// the playback queue (tap-to-play does the same with list order). The
/// generator is taken by value, mirroring `CurrentQueueStore.shuffle(using:)`,
/// so tests can pin determinism with an injected generator.
enum PlaylistShufflePlay {
    static func shuffled<G: RandomNumberGenerator>(_ videos: [Video], using generator: G) -> [Video] {
        var generator = generator
        return videos.shuffled(using: &generator)
    }
}

// MARK: - PlaylistView
//
// Shows the videos inside a user playlist.
// Mirrors the Android `PlaylistFragment`.

public struct PlaylistView: View {  // swiftlint:disable:this type_body_length
    public let playlistId: String
    @State private var playlistTitle: String

    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isLandscapeLayout) private var isLandscapeLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if ENABLE_DOWNLOADS
    @Environment(VideoDownloadService.self) private var downloadService
    #endif
    // Large decorative state glyphs: no Typography role exists above title2,
    // so these stay @ScaledMetric (Dynamic Type-scaled, look unchanged).
    @ScaledMetric(relativeTo: .largeTitle) private var emptyStateIconSize: CGFloat = 60
    @ScaledMetric(relativeTo: .largeTitle) private var errorStateIconSize: CGFloat = 54
    @State private var vm: PlaylistViewModel
    @State private var selectedVideo: Video?
    @State private var channelDestination: ChannelDestination?
    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var activeManageSheet: ManageSheet?
    @State private var descriptionText = ""
    /// Optimistic description shown while a save is in flight (and retained after
    /// success until the next server fetch); cleared on failure to roll back.
    @State private var optimisticDescription: String?
    /// Current visibility, read lazily when the privacy sheet opens and updated
    /// optimistically on save (rolled back if the edit is refused).
    @State private var playlistPrivacy: PlaylistPrivacy?
    @State private var privacySelection: PlaylistPrivacy?
    @State private var isLoadingPrivacy = false
    @State private var isSavingPrivacy = false
    @State private var privacyLoadFailed = false
    @State private var showDeleteConfirm = false
    @State private var isManagingPlaylist = false
    @State private var manageErrorMessage: String?
    @State private var showSaveQueueAlert = false
    @State private var queuePlaylistTitle = ""
    @State private var showClearQueueConfirm = false
    @State private var isSavingQueue = false
    @State private var isReordering = false
    @State private var isCloningPlaylist = false
    @State private var cloneResultMessage: String?
    @State private var cloneErrorMessage: String?
    @State private var bookmarksStore = PlaylistBookmarksStore.shared
    #if os(iOS)
    @Environment(PlayerRouter.self) private var playerRouter
    #endif

    /// One sheet at a time from the manage menu: description editor or the
    /// privacy picker (a second `.sheet` modifier on the same view is avoided).
    private enum ManageSheet: String, Identifiable {
        case description
        case privacy
        var id: String { rawValue }
    }

    public init(playlistId: String, playlistTitle: String, api: InnerTubeAPI) {
        self.playlistId = playlistId
        _playlistTitle = State(initialValue: playlistTitle)
        _vm = State(initialValue: PlaylistViewModel(api: api))
    }

    private var canManagePlaylist: Bool {
        auth.isSignedIn && vm.canReorder
    }

    /// Clone is offered for the same remote playlists that can be bookmarked
    /// (not the queue, system WL/LL, or a guest-local UUID). There is no
    /// ownership signal in `PlaylistDetails`, so an owned playlist clones into
    /// a duplicate copy the same way — the server result is announced either
    /// way, never silently merged. Signed-in clones copy into the account;
    /// guest clones copy into a local playlist on this device.
    private var canClonePlaylist: Bool {
        showsBookmarkToggle && !vm.videos.isEmpty
    }

    /// Shuffle-play seeds the playback queue from a shuffled copy of the
    /// displayed videos (same list tap-to-play uses); the playlist itself is
    /// never mutated. The synthetic queue playlist is excluded — it has its
    /// own shuffle in QueueManagementView, and shuffling there would mutate
    /// the very list being shown.
    private var canShufflePlay: Bool {
        playlistId != CurrentQueueStore.playlistID && displayVideos.count > 1
    }

    /// Bookmarking is for remote playlists only: the synthetic play queue,
    /// system playlists (Watch Later/Liked), and guest-local playlist UUIDs
    /// (rendered by `LocalPlaylistDetailView`, never here) are excluded.
    private var showsBookmarkToggle: Bool {
        !playlistId.isEmpty
            && playlistId != CurrentQueueStore.playlistID
            && playlistId != "WL"
            && playlistId != "LL"
            && UUID(uuidString: playlistId) == nil
    }

    private var bookmarkToggleButton: some View {
        let isBookmarked = bookmarksStore.isBookmarked(playlistId)
        return Button {
            // Prefer the fetched header title; fall back to the title this
            // view was opened with, and finally to no title (ID-only bookmark).
            let fetchedTitle = vm.details?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            let openedTitle =
                playlistTitle.isEmpty || playlistTitle == playlistId
                ? nil
                : playlistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (fetchedTitle?.isEmpty == false ? fetchedTitle : openedTitle)
            bookmarksStore.toggleBookmark(playlistId, title: title)
        } label: {
            Label(
                isBookmarked ? "Bookmarked" : "Bookmark",
                systemImage: isBookmarked ? "bookmark.fill" : "bookmark"
            )
        }
        .accessibilityAddTraits(isBookmarked ? .isSelected : [])
        .accessibilityLabel(Text(isBookmarked ? "Remove bookmark" : "Bookmark playlist"))
        .accessibilityIdentifier("playlistView.bookmarkButton")
    }

    private var displayDescription: String? {
        optimisticDescription ?? vm.details?.description
    }

    public var body: some View {
        Group {
            if vm.isLoading && vm.videos.isEmpty {
                ProgressView("Loading…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.videos.isEmpty {
                if vm.error != nil {
                    playlistErrorState
                } else {
                    emptyState
                }
            } else if isReordering && canEditOrder {
                reorderContent
            } else {
                content
            }
        }
        .navigationTitle(playlistTitle)
        .toolbar {
            if showsBookmarkToggle {
                #if os(macOS)
                ToolbarItem(placement: .automatic) { bookmarkToggleButton }
                #else
                ToolbarItem(placement: .topBarTrailing) { bookmarkToggleButton }
                #endif
            }
            if canEditOrder && vm.videos.count > 1 {
                #if os(macOS)
                ToolbarItem(placement: .automatic) { reorderToggleButton }
                #else
                ToolbarItem(placement: .topBarTrailing) { reorderToggleButton }
                #endif
            }
            if canManagePlaylist {
                #if os(macOS)
                ToolbarItem(placement: .automatic) { manageMenu }
                #else
                ToolbarItem(placement: .topBarTrailing) { manageMenu }
                #endif
            }
            if playlistId == CurrentQueueStore.playlistID {
                #if os(iOS) || os(tvOS)
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        beginSaveQueue()
                    } label: {
                        Label("Save as Playlist", systemImage: "square.and.arrow.down")
                    }
                    .disabled(isSavingQueue || vm.videos.isEmpty)
                    .accessibilityIdentifier(AccessibilityID.Playlist.saveQueueButton)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        showClearQueueConfirm = true
                    } label: {
                        Label("Clear Queue", systemImage: "trash")
                    }
                    .disabled(vm.videos.isEmpty)
                    .accessibilityIdentifier(AccessibilityID.Playlist.clearQueueButton)
                }
                #else
                ToolbarItem {
                    Button {
                        beginSaveQueue()
                    } label: {
                        Label("Save as Playlist", systemImage: "square.and.arrow.down")
                    }
                    .disabled(isSavingQueue || vm.videos.isEmpty)
                    .accessibilityIdentifier(AccessibilityID.Playlist.saveQueueButton)
                }
                ToolbarItem {
                    Button(role: .destructive) {
                        showClearQueueConfirm = true
                    } label: {
                        Label("Clear Queue", systemImage: "trash")
                    }
                    .disabled(vm.videos.isEmpty)
                    .accessibilityIdentifier(AccessibilityID.Playlist.clearQueueButton)
                }
                #endif
            }
        }
        .onAppear {
            vm.load(playlistId: playlistId)
        }
        .onChange(of: vm.details?.title) { _, newTitle in
            if let trimmed = newTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                playlistTitle = trimmed
            }
        }
        .onChange(of: vm.details?.description) { _, _ in
            // Server value changed (fetch/refresh): it wins over any optimistic edit.
            optimisticDescription = nil
        }
        .onChange(of: vm.videos.count) { _, count in
            if count < 2 { isReordering = false }
        }
        #if os(tvOS)
        .navigationDestination(item: $selectedVideo) { video in
            PlayerView(video: video, api: api)
        }
        #endif
        .navigationDestination(item: $channelDestination) { dest in
            ChannelView(channelId: dest.channelId)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openChannel)) { note in
            guard let channelId = note.userInfo?["channelId"] as? String, !channelId.isEmpty else { return }
            channelDestination = ChannelDestination(channelId: channelId)
        }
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
                vm.load(playlistId: playlistId, refresh: true)
            }
            Button("Dismiss", role: .cancel) { vm.error = nil }
        } message: { err in
            Text(err.localizedDescription)
        }
        .alert("Rename Playlist", isPresented: $showRenameAlert) {
            TextField("Playlist Name", text: $renameText)
            Button("Save") { renameCurrentPlaylist() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete Playlist?", isPresented: $showDeleteConfirm) {
            Button("Delete", role: .destructive) { deleteCurrentPlaylist() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(String(format: String(localized: "\"%@\" will be deleted.", bundle: .module), playlistTitle))
        }
        .alert("Save Queue as Playlist", isPresented: $showSaveQueueAlert) {
            TextField("Playlist Name", text: $queuePlaylistTitle)
            Button("Save") { saveQueueAsPlaylist(clearQueue: false) }
            Button("Save & Clear Queue") { saveQueueAsPlaylist(clearQueue: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Saves \(PlaylistDraftBuilder.deduplicatedVideoIds(from: vm.videos).count) video\(vm.videos.count == 1 ? "" : "s") to a new private playlist."
            )
        }
        .alert("Clear Queue?", isPresented: $showClearQueueConfirm) {
            Button("Clear", role: .destructive) { clearQueue() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Remove all videos from the queue?")
        }
        .alert(
            "Could Not Update Playlist",
            isPresented: Binding(
                get: { manageErrorMessage != nil },
                set: { if !$0 { manageErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { manageErrorMessage = nil }
        } message: {
            Text(manageErrorMessage ?? "")
        }
        .alert(
            "Playlist Cloned",
            isPresented: Binding(
                get: { cloneResultMessage != nil },
                set: { if !$0 { cloneResultMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { cloneResultMessage = nil }
        } message: {
            Text(cloneResultMessage ?? "")
        }
        .alert(
            "Could Not Clone Playlist",
            isPresented: Binding(
                get: { cloneErrorMessage != nil },
                set: { if !$0 { cloneErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { cloneErrorMessage = nil }
        } message: {
            Text(cloneErrorMessage ?? "")
        }
        .sheet(item: $activeManageSheet) { sheet in
            switch sheet {
            case .description:
                editDescriptionSheet
            case .privacy:
                privacySheet
            }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                playlistHeader
                if store.settings.compactThumbnails {

                    LazyVStack(spacing: 0) {
                        ForEach(displayVideos) { video in
                            #if os(tvOS)
                            VideoCardView(
                                video: video, compact: true, currentPlaylistId: playlistId,
                                onSelect: {
                                    Task { @MainActor in
                                        let captured = displayVideos
                                        await CurrentQueueStore.shared.replaceAll(with: captured)
                                        let startIdx =
                                            video.playlistIndex ?? captured.firstIndex(where: { $0.id == video.id })
                                            ?? 0
                                        selectedVideo = await CurrentQueueStore.shared.videoAt(index: startIdx) ?? video
                                    }
                                },
                                onMoveUp: moveUpAction(for: video), onMoveDown: moveDownAction(for: video)
                            )
                            .padding(.horizontal)
                            .padding(.vertical, 6)
                            .accessibilityIdentifier(AccessibilityID.Playlist.videoCard(video.id))
                            .onAppear { vm.loadMoreIfNeeded(lastVideo: video) }
                            #else
                            VideoCardView(
                                video: video, compact: true, currentPlaylistId: playlistId,
                                onMoveUp: moveUpAction(for: video), onMoveDown: moveDownAction(for: video)
                            )
                            .padding(.horizontal)
                            .padding(.vertical, 6)
                            .accessibilityIdentifier(AccessibilityID.Playlist.videoCard(video.id))
                            .onTapGesture {
                                #if os(iOS)
                                Task { @MainActor in
                                    let captured = displayVideos
                                    await CurrentQueueStore.shared.replaceAll(with: captured)
                                    let startIdx =
                                        video.playlistIndex ?? captured.firstIndex(where: { $0.id == video.id }) ?? 0
                                    let toPlay = await CurrentQueueStore.shared.videoAt(index: startIdx) ?? video
                                    playerRouter.open(video: toPlay, api: api)
                                }
                                #else
                                selectedVideo = video
                                #endif
                            }
                            .onAppear { vm.loadMoreIfNeeded(lastVideo: video) }
                            #endif
                            Divider().padding(.horizontal)
                        }
                        if vm.isLoading {
                            ProgressView().frame(maxWidth: .infinity).padding()
                        }
                    }
                } else {
                    #if os(tvOS)
                    let columnCount = 4
                    let rowStarts = Array(stride(from: 0, to: displayVideos.count, by: columnCount))
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(rowStarts, id: \.self) { startIdx in
                            let rowVideos = Array(
                                displayVideos[startIdx..<min(startIdx + columnCount, displayVideos.count)])
                            HStack(alignment: .top, spacing: 12) {
                                ForEach(rowVideos) { video in
                                    VideoCardView(
                                        video: video, compact: false, currentPlaylistId: playlistId,
                                        onSelect: {
                                            Task { @MainActor in
                                                let captured = displayVideos
                                                await CurrentQueueStore.shared.replaceAll(with: captured)
                                                let startIdx =
                                                    video.playlistIndex ?? captured.firstIndex(where: {
                                                        $0.id == video.id
                                                    })
                                                    ?? 0
                                                selectedVideo =
                                                    await CurrentQueueStore.shared.videoAt(index: startIdx) ?? video
                                            }
                                        },
                                        onMoveUp: moveUpAction(for: video), onMoveDown: moveDownAction(for: video)
                                    )
                                    .frame(maxWidth: .infinity)
                                    .accessibilityIdentifier(AccessibilityID.Playlist.videoCard(video.id))
                                }
                                let remainder = columnCount - rowVideos.count
                                if remainder > 0 {
                                    ForEach(0..<remainder, id: \.self) { _ in
                                        Color.clear.frame(maxWidth: .infinity)
                                    }
                                }
                            }
                            .onAppear {
                                if let last = rowVideos.last { vm.loadMoreIfNeeded(lastVideo: last) }
                            }
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    #else
                    LazyVGrid(
                        columns: videoGridColumns(store.settings, landscape: isLandscapeLayout),
                        spacing: videoGridRowSpacing
                    ) {
                        ForEach(displayVideos) { video in
                            VideoCardView(
                                video: video, compact: false, currentPlaylistId: playlistId,
                                onMoveUp: moveUpAction(for: video), onMoveDown: moveDownAction(for: video)
                            )
                            .accessibilityIdentifier(AccessibilityID.Playlist.videoCard(video.id))
                            .onTapGesture {
                                #if os(iOS)
                                Task { @MainActor in
                                    let captured = displayVideos
                                    await CurrentQueueStore.shared.replaceAll(with: captured)
                                    let startIdx =
                                        video.playlistIndex ?? captured.firstIndex(where: { $0.id == video.id }) ?? 0
                                    let toPlay = await CurrentQueueStore.shared.videoAt(index: startIdx) ?? video
                                    playerRouter.open(video: toPlay, api: api)
                                }
                                #else
                                Task { @MainActor in
                                    let captured = displayVideos
                                    await CurrentQueueStore.shared.replaceAll(with: captured)
                                    let startIdx =
                                        video.playlistIndex ?? captured.firstIndex(where: { $0.id == video.id }) ?? 0
                                    selectedVideo = await CurrentQueueStore.shared.videoAt(index: startIdx) ?? video
                                }
                                #endif
                            }
                            .onAppear { vm.loadMoreIfNeeded(lastVideo: video) }
                        }
                    }
                    .id(isLandscapeLayout)  // reset on column-count change — see VideoGridSection (#82)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    #endif
                    if vm.isLoading {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    }
                }
            }
        }
        .accessibilityIdentifier(AccessibilityID.Playlist.feed)
        .refreshable { vm.load(playlistId: playlistId, refresh: true) }
    }

    // MARK: - Playlist header / error / reorder

    @ViewBuilder
    private var playlistHeader: some View {
        let coverURL = vm.details?.thumbnailURL ?? vm.videos.first?.thumbnailURL
        let detailsCount = vm.details?.videoCount
        let videoCount = detailsCount ?? vm.videos.count
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                if let coverURL {
                    Color.clear
                        .frame(width: 120, height: 68)
                        .overlay(ThumbnailFillView(primaryURL: coverURL).clipped())
                        .clipShape(
                            RoundedRectangle(cornerRadius: DesignTokens.Radius.thumbnail, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DesignTokens.Radius.thumbnail, style: .continuous)
                                .strokeBorder(DesignTokens.Surface.border(opacity: 0.12), lineWidth: 1)
                        )
                        .accessibilityElement()
                        .accessibilityLabel(Text("Playlist cover"))
                        .accessibilityIdentifier(AccessibilityID.Playlist.headerCover)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(playlistTitle)
                        .font(DesignTokens.Typography.headline)
                        .lineLimit(2)
                        .accessibilityIdentifier(AccessibilityID.Playlist.headerTitle)
                    Text("\(videoCount) video\(videoCount == 1 ? "" : "s")")
                        .font(DesignTokens.Typography.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier(AccessibilityID.Playlist.headerCount)
                    if let owner = vm.details?.ownerName, !owner.isEmpty {
                        Text(owner)
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let views = vm.details?.viewCountText, !views.isEmpty {
                        Text(views)
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if canManagePlaylist, let playlistPrivacy {
                        Label(playlistPrivacy.title, systemImage: AppSymbol.handRaised)
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            // Integrator: centralize this literal in `AccessibilityID.Playlist`.
                            // swiftlint:disable:next raw_accessibility_identifier
                            .accessibilityIdentifier("playlistView.privacyLabel")
                    }
                }
                Spacer(minLength: 0)
            }
            if let description = displayDescription, !description.isEmpty {
                Text(description)
                    .font(DesignTokens.Typography.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .accessibilityIdentifier(AccessibilityID.Playlist.headerDescription)
            }
            if canShufflePlay || canClonePlaylist {
                headerActions
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.Playlist.header)
    }

    // Shuffle / Clone header actions (V5). Identifiers below are literals —
    // integrator: centralize them in `AccessibilityID.Playlist`.
    private var headerActions: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                if canShufflePlay {
                    Button {
                        shufflePlay()
                    } label: {
                        Label("Shuffle", systemImage: "shuffle")
                    }
                    .buttonStyle(.bordered)
                    .disabled(isCloningPlaylist)
                    .accessibilityLabel(Text("Shuffle play", bundle: .module))
                    .accessibilityIdentifier(AccessibilityID.Playlist.shuffleButton)
                }
                if canClonePlaylist {
                    Button {
                        clonePlaylist()
                    } label: {
                        Label("Clone Playlist", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .disabled(isCloningPlaylist)
                    .accessibilityLabel(Text("Clone Playlist", bundle: .module))
                    .accessibilityIdentifier(AccessibilityID.Playlist.cloneButton)
                }
                Spacer(minLength: 0)
            }
            if isCloningPlaylist {
                HStack(spacing: DesignTokens.Spacing.sm) {
                    ProgressView()
                    Text("Cloning playlist…", bundle: .module)
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier(AccessibilityID.Playlist.cloneProgress)
            }
        }
        .padding(.top, DesignTokens.Spacing.xs)
    }

    private var reorderToggleButton: some View {
        Button {
            DesignTokens.Motion.perform(
                reduceMotion: reduceMotion, animation: DesignTokens.Motion.standard
            ) { isReordering.toggle() }
        } label: {
            Label(
                isReordering ? "Done" : "Reorder",
                systemImage: isReordering ? AppSymbol.checkmark : AppSymbol.arrowUpArrowDown
            )
        }
        .accessibilityAddTraits(isReordering ? .isSelected : [])
        .accessibilityIdentifier(AccessibilityID.Playlist.reorderButton)
    }

    private var reorderContent: some View {
        VStack(spacing: 0) {
            Text("Drag to reorder — or use the arrow buttons")
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 8)
                .padding(.bottom, 4)
            List {
                ForEach(Array(vm.videos.enumerated()), id: \.offset) { index, video in
                    HStack(spacing: 10) {
                        Image(systemName: AppSymbol.lineHorizontal3)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(video.title)
                                .font(DesignTokens.Typography.subheadlineSemibold)
                                .lineLimit(2)
                            if !video.channelTitle.isEmpty {
                                Text(video.channelTitle)
                                    .font(DesignTokens.Typography.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        Button {
                            moveReorderItem(at: index, by: -1)
                        } label: {
                            Image(systemName: AppSymbol.arrowUp)
                                .frame(
                                    width: DesignTokens.Layout.minTapTarget,
                                    height: DesignTokens.Layout.minTapTarget
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(index == 0)
                        .accessibilityLabel(Text("Move \(video.title) up"))
                        .accessibilityIdentifier(AccessibilityID.Playlist.reorderMoveUp(video.id))
                        Button {
                            moveReorderItem(at: index, by: 1)
                        } label: {
                            Image(systemName: AppSymbol.arrowDown)
                                .frame(
                                    width: DesignTokens.Layout.minTapTarget,
                                    height: DesignTokens.Layout.minTapTarget
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(index + 1 >= vm.videos.count)
                        .accessibilityLabel(Text("Move \(video.title) down"))
                        .accessibilityIdentifier(AccessibilityID.Playlist.reorderMoveDown(video.id))
                    }
                    .accessibilityIdentifier(AccessibilityID.Playlist.reorderRow(video.id))
                }
                .onMove { offsets, destination in
                    moveVideos(fromOffsets: offsets, toOffset: destination)
                }
            }
            .listStyle(.plain)
            #if os(iOS)
            .environment(\.editMode, .constant(isReordering ? .active : .inactive))
            #endif
            .accessibilityIdentifier(AccessibilityID.Playlist.reorderList)
        }
    }

    private func moveReorderItem(at index: Int, by offset: Int) {
        if playlistId == CurrentQueueStore.playlistID {
            moveQueueItem(from: index, by: offset)
        } else if offset < 0 {
            vm.moveUp(at: index)
        } else {
            vm.moveDown(at: index)
        }
    }

    private func moveVideos(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        if playlistId == CurrentQueueStore.playlistID {
            Task { @MainActor in
                await CurrentQueueStore.shared.move(from: offsets, to: destination)
                vm.load(playlistId: playlistId, refresh: true)
            }
        } else if canEditOrder {
            vm.move(fromOffsets: offsets, toOffset: destination)
        }
    }

    private var playlistErrorState: some View {
        VStack(spacing: 14) {
            Image(systemName: AppSymbol.warning)
                .font(.system(size: errorStateIconSize))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Couldn't load this playlist")
                .font(DesignTokens.Typography.headline)
            Text("Check your connection and try again.")
                .font(DesignTokens.Typography.subheadline)
                .foregroundStyle(.secondary)
            Button("Retry") {
                vm.error = nil
                vm.load(playlistId: playlistId, refresh: true)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier(AccessibilityID.Playlist.errorRetryButton)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier(AccessibilityID.Playlist.errorState)
    }

    private var displayVideos: [Video] {
        let policy = ContentFilterPolicy(settings: store.settings)
        return policy.filter(vm.videos.filter { !store.settings.hideShorts || !$0.isShort })
    }

    private var canEditOrder: Bool {
        playlistId == CurrentQueueStore.playlistID || (auth.isSignedIn && vm.canReorder)
    }

    private func moveUpAction(for video: Video) -> (() -> Void)? {
        if playlistId == CurrentQueueStore.playlistID {
            guard let index = video.playlistIndex ?? vm.videos.firstIndex(where: { $0.id == video.id }),
                index > 0
            else { return nil }
            return { moveQueueItem(from: index, by: -1) }
        }
        guard canEditOrder, video.setVideoId != nil,
            let index = vm.videos.firstIndex(where: { $0.id == video.id }), index > 0
        else { return nil }
        return { vm.moveUp(at: index) }
    }

    private var manageMenu: some View {
        Menu {
            Button {
                renameText = playlistTitle
                showRenameAlert = true
            } label: {
                Label("Rename Playlist", systemImage: "pencil")
            }
            Button {
                descriptionText = displayDescription ?? ""
                activeManageSheet = .description
            } label: {
                Label("Edit Description", systemImage: "text.alignleft")
                    .accessibilityIdentifier(AccessibilityID.Playlist.editDescriptionButton)
            }
            Button {
                privacySelection = playlistPrivacy
                activeManageSheet = .privacy
            } label: {
                Label("Privacy", systemImage: AppSymbol.handRaised)
                    // Integrator: centralize this literal in `AccessibilityID.Playlist`.
                    // swiftlint:disable:next raw_accessibility_identifier
                    .accessibilityIdentifier("playlistView.editPrivacyButton")
            }
            #if !os(tvOS) && ENABLE_DOWNLOADS
            Button {
                downloadService.downloadPlaylist(playlistId: playlistId, title: playlistTitle)
            } label: {
                Label("Download Playlist", systemImage: AppSymbol.download)
            }
            .disabled(downloadService.state.isActive)
            #endif
            Button(role: .destructive) {
                showDeleteConfirm = true
            } label: {
                Label("Delete", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .frame(
                    width: DesignTokens.Layout.minTapTarget,
                    height: DesignTokens.Layout.minTapTarget
                )
                .contentShape(Rectangle())
        }
        .disabled(isManagingPlaylist)
        .accessibilityLabel(Text("Manage Playlist"))
        .accessibilityIdentifier(AccessibilityID.Playlist.manageMenu)
    }

    private func renameCurrentPlaylist() {
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canManagePlaylist, !name.isEmpty, !isManagingPlaylist else { return }
        isManagingPlaylist = true
        Task {
            defer { isManagingPlaylist = false }
            do {
                try await api.renamePlaylist(playlistId: playlistId, name: name)
                playlistTitle = name
            } catch {
                manageErrorMessage = error.localizedDescription
            }
        }
    }

    private var editDescriptionSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit Description")
                .font(DesignTokens.Typography.headline)
            #if os(tvOS)
            // TextEditor is unavailable on tvOS; a vertical TextField is the
            // platform-native multi-line editor there.
            TextField("Playlist Description", text: $descriptionText, axis: .vertical)
                .frame(minHeight: 120)
                .accessibilityLabel(Text("Playlist Description"))
                .accessibilityIdentifier(AccessibilityID.Playlist.editDescriptionField)
            #else
            TextEditor(text: $descriptionText)
                .frame(minHeight: 120)
                .accessibilityLabel(Text("Playlist Description"))
                .accessibilityIdentifier(AccessibilityID.Playlist.editDescriptionField)
            #endif
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { activeManageSheet = nil }
                    .accessibilityIdentifier(AccessibilityID.Playlist.editDescriptionCancelButton)
                Button("Save") { saveDescription() }
                    .disabled(isManagingPlaylist)
                    .accessibilityIdentifier(AccessibilityID.Playlist.editDescriptionSaveButton)
            }
        }
        .padding()
        #if os(iOS) || os(macOS)
        .presentationDetents([.medium, .large])
        #endif
    }

    private func saveDescription() {
        guard canManagePlaylist, !isManagingPlaylist else { return }
        let trimmed = descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
        let previousOptimistic = optimisticDescription
        optimisticDescription = trimmed
        activeManageSheet = nil
        isManagingPlaylist = true
        Task {
            defer { isManagingPlaylist = false }
            do {
                try await api.setPlaylistDescription(playlistId: playlistId, description: trimmed)
            } catch {
                optimisticDescription = previousOptimistic
                manageErrorMessage = error.localizedDescription
            }
        }
    }

    /// W18: visibility picker. The current value is fetched lazily (the edit
    /// header is not part of `PlaylistDetails`); choosing a value and saving is
    /// optimistic in the header, with rollback on refusal.
    private var privacySheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Playlist Privacy")
                .font(DesignTokens.Typography.headline)
            if isLoadingPrivacy {
                ProgressView("Reading current privacy…")
                    .frame(maxWidth: .infinity)
            } else {
                ForEach(PlaylistPrivacy.allCases) { option in
                    Button {
                        privacySelection = option
                    } label: {
                        HStack {
                            Text(option.title)
                                .foregroundStyle(.primary)
                            Spacer()
                            if privacySelection == option {
                                Image(systemName: AppSymbol.checkmark)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: DesignTokens.Layout.minTapTarget)
                    .accessibilityAddTraits(privacySelection == option ? .isSelected : [])
                }
                if privacyLoadFailed {
                    Text("Couldn't read the current privacy. Choosing one still applies it.")
                        .font(DesignTokens.Typography.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { activeManageSheet = nil }
                    // Integrator: centralize this literal in `AccessibilityID.Playlist`.
                    // swiftlint:disable:next raw_accessibility_identifier
                    .accessibilityIdentifier("playlistView.privacyCancelButton")
                Button("Save") { savePrivacy() }
                    .disabled(privacySelection == nil || isLoadingPrivacy || isSavingPrivacy)
                    // swiftlint:disable:next raw_accessibility_identifier
                    .accessibilityIdentifier("playlistView.privacySaveButton")
            }
        }
        .padding()
        #if os(iOS) || os(macOS)
        .presentationDetents([.medium])
        #endif
        .task { await loadPrivacy() }
    }

    private func loadPrivacy() async {
        if let playlistPrivacy {
            privacySelection = playlistPrivacy
            return
        }
        guard !isLoadingPrivacy else { return }
        isLoadingPrivacy = true
        privacyLoadFailed = false
        defer { isLoadingPrivacy = false }
        do {
            if let fetched = try await api.fetchPlaylistPrivacy(playlistId: playlistId) {
                playlistPrivacy = fetched
                privacySelection = fetched
            }
        } catch {
            privacyLoadFailed = true
        }
    }

    private func savePrivacy() {
        guard canManagePlaylist, !isSavingPrivacy, let next = privacySelection else { return }
        let previous = playlistPrivacy
        playlistPrivacy = next
        activeManageSheet = nil
        isSavingPrivacy = true
        Task {
            defer { isSavingPrivacy = false }
            do {
                try await api.setPlaylistPrivacy(playlistId: playlistId, privacy: next)
            } catch {
                playlistPrivacy = previous
                manageErrorMessage = error.localizedDescription
            }
        }
    }

    private func deleteCurrentPlaylist() {
        guard canManagePlaylist, !isManagingPlaylist else { return }
        isManagingPlaylist = true
        Task {
            defer { isManagingPlaylist = false }
            do {
                try await api.deletePlaylist(playlistId: playlistId)
                dismiss()
            } catch {
                manageErrorMessage = error.localizedDescription
            }
        }
    }

    private func moveDownAction(for video: Video) -> (() -> Void)? {
        if playlistId == CurrentQueueStore.playlistID {
            guard let index = video.playlistIndex ?? vm.videos.firstIndex(where: { $0.id == video.id }),
                index + 1 < vm.videos.count
            else { return nil }
            return { moveQueueItem(from: index, by: 1) }
        }
        guard canEditOrder, video.setVideoId != nil,
            let index = vm.videos.firstIndex(where: { $0.id == video.id }), index + 1 < vm.videos.count
        else { return nil }
        return { vm.moveDown(at: index) }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: AppSymbol.stackLayers)
                .font(.system(size: emptyStateIconSize))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("No videos in this playlist")
                .font(DesignTokens.Typography.headline)
                .foregroundStyle(.secondary)
            Button("Refresh") { vm.load(playlistId: playlistId, refresh: true) }
                .buttonStyle(.bordered)
                .accessibilityIdentifier(AccessibilityID.Playlist.emptyRefreshButton)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier(AccessibilityID.Playlist.emptyState)
    }
}

private extension PlaylistView {
    func moveQueueItem(from index: Int, by delta: Int) {
        let destination = index + delta
        guard vm.videos.indices.contains(index), vm.videos.indices.contains(destination) else { return }
        Task { @MainActor in
            // Array.move(fromOffsets:toOffset:) uses the post-removal insertion index.
            let toOffset = delta > 0 ? destination + 1 : destination
            await CurrentQueueStore.shared.move(from: IndexSet(integer: index), to: toOffset)
            vm.load(playlistId: playlistId, refresh: true)
        }
    }

    func beginSaveQueue() {
        guard !vm.videos.isEmpty, !isSavingQueue else { return }
        queuePlaylistTitle = "Current Queue"
        showSaveQueueAlert = true
    }

    func saveQueueAsPlaylist(clearQueue: Bool) {
        let title = queuePlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let videoIds = PlaylistDraftBuilder.deduplicatedVideoIds(from: vm.videos)
        guard !title.isEmpty, !videoIds.isEmpty, !isSavingQueue else { return }
        isSavingQueue = true
        Task {
            defer { isSavingQueue = false }
            do {
                guard let newPlaylistId = try await api.createPlaylist(title: title, videoIds: videoIds),
                    !newPlaylistId.isEmpty
                else {
                    throw APIError.unavailable("Playlist could not be created.")
                }
                NotificationCenter.default.post(
                    name: .playlistsDidChange, object: nil, userInfo: ["playlistId": newPlaylistId])
                if clearQueue {
                    await CurrentQueueStore.shared.clear()
                }
                dismiss()
            } catch {
                manageErrorMessage = error.localizedDescription
            }
        }
    }

    func clearQueue() {
        Task {
            await CurrentQueueStore.shared.clear()
            dismiss()
        }
    }

    /// Shuffle-play: seeds the playback queue with a shuffled copy of the
    /// displayed videos and starts at its first item — the exact seeding and
    /// routing tap-to-play uses (`replaceAll` + `videoAt` + `PlayerRouter` on
    /// iOS, `selectedVideo` elsewhere). Only the queue is shuffled; this
    /// playlist's order on the server (and `vm.videos`) is never touched.
    /// Non-destructive to the playlist, so no confirmation.
    func shufflePlay() {
        guard canShufflePlay, !isCloningPlaylist else { return }
        let shuffled = PlaylistShufflePlay.shuffled(
            displayVideos, using: SystemRandomNumberGenerator())
        guard let first = shuffled.first else { return }
        Task { @MainActor in
            await CurrentQueueStore.shared.replaceAll(with: shuffled)
            let toPlay = await CurrentQueueStore.shared.videoAt(index: 0) ?? first
            #if os(iOS)
            playerRouter.open(video: toPlay, api: api)
            #else
            selectedVideo = toPlay
            #endif
        }
    }

    /// Clone this playlist (V5). Fetches every page first (clone order must
    /// not depend on how far the user scrolled), then: signed in → account
    /// copy via the V4 import loop (create empty, add per video, failures
    /// reported by name, `playlistsDidChange` posted for the new playlist);
    /// guest → one bulk local create. Navigation to the clone is not done
    /// here because this view's `playlistId` is fixed by its presenter —
    /// the result alert is the honest endpoint, and the clone appears in
    /// Library. Non-destructive, so no confirmation.
    func clonePlaylist() {
        guard canClonePlaylist, !isCloningPlaylist else { return }
        let sourcePlaylistId = playlistId
        let title = PlaylistCloner.cloneTitle(sourceTitle: playlistTitle, sourcePlaylistId: sourcePlaylistId)
        let signedIn = auth.isSignedIn
        isCloningPlaylist = true
        cloneResultMessage = nil
        cloneErrorMessage = nil
        Task {
            defer { isCloningPlaylist = false }
            do {
                let fetched = try await PlaylistCloner.fetchAllVideos(playlistId: sourcePlaylistId) { pid, token in
                    try await api.fetchPlaylistVideos(playlistId: pid, continuationToken: token)
                }
                let videoIds = PlaylistCloner.orderedVideoIds(from: fetched)
                guard !videoIds.isEmpty else {
                    cloneErrorMessage = String(
                        localized: "This playlist has no videos to clone.", bundle: .module)
                    return
                }
                if signedIn {
                    let outcome = await PlaylistCloner.cloneToAccount(
                        title: title,
                        videos: fetched,
                        videoIds: videoIds,
                        createPlaylist: { newTitle, ids in
                            try await api.createPlaylist(title: newTitle, videoIds: ids)
                        },
                        addVideo: { newPlaylistId, videoId in
                            try await api.addToPlaylist(playlistId: newPlaylistId, videoId: videoId)
                        }
                    )
                    guard let newPlaylistId = outcome.playlistId else {
                        cloneErrorMessage =
                            outcome.failures.first?.message
                            ?? String(localized: "The playlist could not be created.", bundle: .module)
                        return
                    }
                    NotificationCenter.default.post(
                        name: .playlistsDidChange, object: nil, userInfo: ["playlistId": newPlaylistId])
                    let succeeded = outcome.succeededVideoIds.count
                    if outcome.failures.isEmpty {
                        cloneResultMessage = String(
                            localized:
                                "Cloned \"\(title)\" to your account with \(succeeded) video\(succeeded == 1 ? "" : "s").",
                            bundle: .module
                        )
                    } else {
                        let names = outcome.failures.map(\.displayName).joined(separator: ", ")
                        cloneResultMessage = String(
                            localized:
                                "Cloned \"\(title)\" with \(succeeded) of \(outcome.totalCount) videos. Could not add: \(names).",
                            bundle: .module
                        )
                    }
                } else if let created = PlaylistCloner.cloneToLocal(
                    title: title, videoIds: videoIds, into: bookmarksStore)
                {
                    cloneResultMessage = String(
                        localized:
                            "\"\(created.title)\" saved with \(created.videoIds.count) video\(created.videoIds.count == 1 ? "" : "s") on this device.",
                        bundle: .module
                    )
                } else {
                    cloneErrorMessage = String(
                        localized: "The playlist could not be copied on this device. Nothing was saved.",
                        bundle: .module
                    )
                }
            } catch {
                cloneErrorMessage = error.localizedDescription
            }
        }
    }
}
