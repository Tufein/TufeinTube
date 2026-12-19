import SmartTubeIOSCore
import SwiftUI

// MARK: - PlaylistView
//
// Shows the videos inside a user playlist.
// Mirrors the Android `PlaylistFragment`.

public struct PlaylistView: View {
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
    @State private var showEditDescriptionSheet = false
    @State private var descriptionText = ""
    /// Optimistic description shown while a save is in flight (and retained after
    /// success until the next server fetch); cleared on failure to roll back.
    @State private var optimisticDescription: String?
    @State private var showDeleteConfirm = false
    @State private var isManagingPlaylist = false
    @State private var manageErrorMessage: String?
    @State private var showSaveQueueAlert = false
    @State private var queuePlaylistTitle = ""
    @State private var showClearQueueConfirm = false
    @State private var isSavingQueue = false
    @State private var isReordering = false
    @State private var bookmarksStore = PlaylistBookmarksStore.shared
    #if os(iOS)
    @Environment(PlayerRouter.self) private var playerRouter
    #endif

    public init(playlistId: String, playlistTitle: String, api: InnerTubeAPI) {
        self.playlistId = playlistId
        _playlistTitle = State(initialValue: playlistTitle)
        _vm = State(initialValue: PlaylistViewModel(api: api))
    }

    private var canManagePlaylist: Bool {
        auth.isSignedIn && vm.canReorder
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
        .sheet(isPresented: $showEditDescriptionSheet) {
            editDescriptionSheet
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
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.Playlist.header)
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
                showEditDescriptionSheet = true
            } label: {
                Label("Edit Description", systemImage: "text.alignleft")
                    .accessibilityIdentifier(AccessibilityID.Playlist.editDescriptionButton)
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
                Button("Cancel", role: .cancel) { showEditDescriptionSheet = false }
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
        showEditDescriptionSheet = false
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
}
