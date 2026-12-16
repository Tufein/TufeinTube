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
    @State private var vm: PlaylistViewModel
    @State private var selectedVideo: Video?
    @State private var channelDestination: ChannelDestination?
    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var showDeleteConfirm = false
    @State private var isManagingPlaylist = false
    @State private var manageErrorMessage: String?
    @State private var showSaveQueueAlert = false
    @State private var queuePlaylistTitle = ""
    @State private var showClearQueueConfirm = false
    @State private var isSavingQueue = false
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

    public var body: some View {
        Group {
            if vm.isLoading && vm.videos.isEmpty {
                ProgressView("Loading…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.videos.isEmpty {
                emptyState
            } else {
                content
            }
        }
        .navigationTitle(playlistTitle)
        .toolbar {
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
                    .accessibilityIdentifier("playlistView.saveQueueButton")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        showClearQueueConfirm = true
                    } label: {
                        Label("Clear Queue", systemImage: "trash")
                    }
                    .disabled(vm.videos.isEmpty)
                    .accessibilityIdentifier("playlistView.clearQueueButton")
                }
                #else
                ToolbarItem {
                    Button {
                        beginSaveQueue()
                    } label: {
                        Label("Save as Playlist", systemImage: "square.and.arrow.down")
                    }
                    .disabled(isSavingQueue || vm.videos.isEmpty)
                    .accessibilityIdentifier("playlistView.saveQueueButton")
                }
                ToolbarItem {
                    Button(role: .destructive) {
                        showClearQueueConfirm = true
                    } label: {
                        Label("Clear Queue", systemImage: "trash")
                    }
                    .disabled(vm.videos.isEmpty)
                    .accessibilityIdentifier("playlistView.clearQueueButton")
                }
                #endif
            }
        }
        .onAppear {
            vm.load(playlistId: playlistId)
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
        .alert("Error", isPresented: .constant(vm.error != nil), presenting: vm.error) { _ in
            Button("Retry") { vm.load(playlistId: playlistId) }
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
    }

    private var content: some View {
        ScrollView {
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
                                        video.playlistIndex ?? captured.firstIndex(where: { $0.id == video.id }) ?? 0
                                    selectedVideo = await CurrentQueueStore.shared.videoAt(index: startIdx) ?? video
                                }
                            },
                            onMoveUp: moveUpAction(for: video), onMoveDown: moveDownAction(for: video)
                        )
                        .padding(.horizontal)
                        .padding(.vertical, 6)
                        .accessibilityIdentifier("video.card.\(video.id)")
                        .onAppear { vm.loadMoreIfNeeded(lastVideo: video) }
                        #else
                        VideoCardView(
                            video: video, compact: true, currentPlaylistId: playlistId,
                            onMoveUp: moveUpAction(for: video), onMoveDown: moveDownAction(for: video)
                        )
                        .padding(.horizontal)
                        .padding(.vertical, 6)
                        .accessibilityIdentifier("video.card.\(video.id)")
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
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(stride(from: 0, to: displayVideos.count, by: columnCount)), id: \.self) { startIdx in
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
                                                video.playlistIndex ?? captured.firstIndex(where: { $0.id == video.id })
                                                ?? 0
                                            selectedVideo =
                                                await CurrentQueueStore.shared.videoAt(index: startIdx) ?? video
                                        }
                                    },
                                    onMoveUp: moveUpAction(for: video), onMoveDown: moveDownAction(for: video)
                                )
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
                        .accessibilityIdentifier("video.card.\(video.id)")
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
        .accessibilityIdentifier("playlistView.feed")
        .refreshable { vm.load(playlistId: playlistId, refresh: true) }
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
            Button(role: .destructive) {
                showDeleteConfirm = true
            } label: {
                Label("Delete", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .disabled(isManagingPlaylist)
        .accessibilityIdentifier("playlistView.manageMenu")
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
                .font(.system(size: 60))
                .foregroundStyle(.secondary)
            Text("No videos in this playlist")
                .font(.headline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
