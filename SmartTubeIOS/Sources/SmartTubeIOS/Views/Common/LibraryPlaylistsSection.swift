// Bookmarks/guest-local playlists and playlist import/export for
// LibraryView, extracted to a separate file (W18 mechanical split).
// Accessibility identifiers below are literals pending the AccessibilityID
// centralization (integrator, W18); this extraction must not edit that file.
// swiftlint:disable file_length
import SmartTubeIOSCore
import SwiftUI

#if !os(tvOS)
import UniformTypeIdentifiers
#endif

// MARK: - LibraryBookmarksContent (W12)
//
// Account-free section: LibreTube-style bookmarks of any remote playlist by
// URL/ID, plus NewPipe-style guest-local playlists. Bookmarked remote
// playlists open in the existing `PlaylistView`; guest-local playlists hold
// only video IDs, so they render in `LocalPlaylistDetailView` below instead
// of `PlaylistView` (whose view model always performs a `VL…` browse fetch
// against the account API). No account call is made for local playlists.

// swiftlint:disable raw_accessibility_identifier
struct LibraryBookmarksContent: View {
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
// swiftlint:enable raw_accessibility_identifier

// MARK: - LocalPlaylistDetailView (W12)

// swiftlint:disable raw_accessibility_identifier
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
// swiftlint:enable raw_accessibility_identifier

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
#endif

// MARK: - Current queue entry

extension LibraryView {
    @ViewBuilder var currentQueueRow: some View {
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
}
