import SmartTubeIOSCore
import SwiftUI

// MARK: - PlaylistPickerSheet (#8 — move/copy videos between playlists)
//
// Presented from VideoCardView's "Copy to Playlist" / "Move to Playlist" context menu
// actions. Lists the user's playlists (fetched live — there's no local cache of them),
// lets them pick a destination, and performs the add (copy) or add+remove (move).
// Also supports creating a new private playlist (seeded with this video), renaming
// and deleting user playlists.

struct PlaylistPickerSheet: View {
    enum Mode: Identifiable {
        case copy
        case move

        var id: Self { self }
    }

    let mode: Mode
    let video: Video
    /// The playlist this card is currently being browsed from, if any. Excluded from the
    /// destination list (copying/moving a video into the playlist it's already in is a no-op),
    /// and required (along with `video.setVideoId`) for `.move` to know what to remove from.
    let sourcePlaylistId: String?
    let api: InnerTubeAPI
    let onFinished: (Result<PlaylistInfo, Error>) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var playlists: [PlaylistInfo] = []
    @State private var isLoading = true
    @State private var loadErrorMessage: String?

    @State private var isSubmitting = false
    @State private var isCreatingNew = false
    @State private var newPlaylistTitle = ""
    @State private var renamingPlaylist: PlaylistInfo?
    @State private var renamePlaylistTitle = ""
    @State private var pendingDelete: PlaylistInfo?
    @State private var actionErrorMessage: String?

    private var trimmedNewTitle: String {
        newPlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedRenameTitle: String {
        renamePlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView()
                } else if let loadErrorMessage {
                    ContentUnavailableView(
                        String(localized: "Could Not Load Playlists", bundle: .module),
                        systemImage: "exclamationmark.triangle",
                        description: Text(loadErrorMessage)
                    )
                } else {
                    playlistList
                        .overlay(alignment: .top) {
                            if isSubmitting {
                                ProgressView().controlSize(.small).padding(.top, 6)
                            }
                        }
                }
            }
            .navigationTitle(
                mode == .copy
                    ? String(localized: "Copy to Playlist", bundle: .module)
                    : String(localized: "Move to Playlist", bundle: .module)
            )
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel", bundle: .module)) { dismiss() }
                }
            }
        }
        .task { await load() }
        .alert(
            String(localized: "Delete Playlist?", bundle: .module),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            presenting: pendingDelete
        ) { playlist in
            Button(String(localized: "Delete", bundle: .module), role: .destructive) {
                deleteSelected(playlist)
            }
            Button(String(localized: "Cancel", bundle: .module), role: .cancel) { pendingDelete = nil }
        } message: { playlist in
            Text(String(format: String(localized: "\"%@\" will be deleted.", bundle: .module), playlist.title))
        }
    }

    private var playlistList: some View {
        List {
            if let actionErrorMessage {
                Section {
                    Text(actionErrorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section {
                if let renaming = renamingPlaylist {
                    inlineEditor(
                        title: String(localized: "Rename Playlist", bundle: .module),
                        placeholder: String(localized: "Playlist Name", bundle: .module),
                        text: $renamePlaylistTitle,
                        primaryTitle: String(localized: "Save", bundle: .module),
                        primaryDisabled: isSubmitting || trimmedRenameTitle.isEmpty,
                        primaryAction: { renameSelected() },
                        identifierPrefix: "playlistPicker.rename",
                        onCancel: {
                            renamingPlaylist = nil
                            renamePlaylistTitle = ""
                        }
                    )
                    .accessibilityIdentifier("playlistPicker.renaming.\(renaming.id)")
                } else if isCreatingNew {
                    inlineEditor(
                        title: String(localized: "New Playlist", bundle: .module),
                        placeholder: String(localized: "Playlist Name", bundle: .module),
                        text: $newPlaylistTitle,
                        primaryTitle: String(localized: "Create", bundle: .module),
                        primaryDisabled: isSubmitting || trimmedNewTitle.isEmpty,
                        primaryAction: { createPlaylistAndSelect() },
                        identifierPrefix: "playlistPicker.new",
                        onCancel: {
                            isCreatingNew = false
                            newPlaylistTitle = ""
                        }
                    )
                } else {
                    Button {
                        isCreatingNew = true
                        newPlaylistTitle = ""
                        actionErrorMessage = nil
                    } label: {
                        Label(String(localized: "New Playlist", bundle: .module), systemImage: "plus.circle")
                    }
                    .disabled(isSubmitting)
                    .accessibilityIdentifier("playlistPicker.newPlaylistButton")
                }
            }

            Section {
                if playlists.isEmpty {
                    ContentUnavailableView(
                        String(localized: "No Playlists", bundle: .module),
                        systemImage: "list.bullet.rectangle"
                    )
                } else {
                    ForEach(playlists) { playlist in
                        HStack(spacing: 8) {
                            Button {
                                select(playlist)
                            } label: {
                                HStack {
                                    Text(playlist.title)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if let count = playlist.videoCount {
                                        Text("\(count)")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(isSubmitting)

                            if !isSystemPlaylist(playlist) {
                                Menu {
                                    Button {
                                        beginRename(playlist)
                                    } label: {
                                        Label(String(localized: "Rename", bundle: .module), systemImage: "pencil")
                                    }
                                    Button(role: .destructive) {
                                        pendingDelete = playlist
                                    } label: {
                                        Label(String(localized: "Delete", bundle: .module), systemImage: "trash")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .font(.body)
                                        .frame(width: 32, height: 32)
                                        .contentShape(Rectangle())
                                }
                                .accessibilityIdentifier("playlistPicker.menu.\(playlist.id)")
                            }
                        }
                    }
                }
            }
        }
    }

    private func inlineEditor(
        title: String,
        placeholder: String,
        text: Binding<String>,
        primaryTitle: String,
        primaryDisabled: Bool,
        primaryAction: @escaping () -> Void,
        identifierPrefix: String,
        onCancel: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(LocalizedStringKey(placeholder), text: text)
                .disabled(isSubmitting)
                .accessibilityIdentifier("\(identifierPrefix)NameField")
            HStack {
                Button(primaryTitle) { primaryAction() }
                    .disabled(primaryDisabled)
                    .accessibilityIdentifier("\(identifierPrefix)ConfirmButton")
                Button(String(localized: "Cancel", bundle: .module), role: .cancel) { onCancel() }
            }
        }
        .padding(.vertical, 2)
    }

    private func isSystemPlaylist(_ playlist: PlaylistInfo) -> Bool {
        playlist.id == "WL" || playlist.id == "LL"
    }

    private func load() async {
        do {
            var fetched = try await api.fetchUserPlaylists()
            if let sourcePlaylistId {
                fetched.removeAll { $0.id == sourcePlaylistId }
            }
            playlists = fetched
        } catch {
            loadErrorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func select(_ playlist: PlaylistInfo) {
        isSubmitting = true
        actionErrorMessage = nil
        Task {
            do {
                try await api.addToPlaylist(playlistId: playlist.id, videoId: video.id)
                if playlist.id == "WL" { WatchLaterMembershipStore.shared.markSaved(video, setVideoId: nil) }
                if mode == .move, let sourcePlaylistId, let setVideoId = video.setVideoId {
                    try await api.removeFromPlaylist(playlistId: sourcePlaylistId, setVideoId: setVideoId)
                    if sourcePlaylistId == "WL" { WatchLaterMembershipStore.shared.markRemoved(video.id) }
                }
                onFinished(.success(playlist))
                dismiss()
            } catch {
                isSubmitting = false
                actionErrorMessage = error.localizedDescription
            }
        }
    }

    private func createPlaylistAndSelect() {
        let title = trimmedNewTitle
        guard !title.isEmpty, !isSubmitting else { return }
        isSubmitting = true
        actionErrorMessage = nil
        Task {
            do {
                guard let id = try await api.createPlaylist(title: title, videoIds: [video.id]), !id.isEmpty else {
                    throw APIError.unavailable("Playlist could not be created.")
                }
                if mode == .move, let sourcePlaylistId, let setVideoId = video.setVideoId {
                    try? await api.removeFromPlaylist(playlistId: sourcePlaylistId, setVideoId: setVideoId)
                    if sourcePlaylistId == "WL" { WatchLaterMembershipStore.shared.markRemoved(video.id) }
                }
                let created = PlaylistInfo(id: id, title: title, videoCount: 1, thumbnailURL: nil)
                onFinished(.success(created))
                dismiss()
            } catch {
                isSubmitting = false
                actionErrorMessage = error.localizedDescription
            }
        }
    }

    private func beginRename(_ playlist: PlaylistInfo) {
        isCreatingNew = false
        renamingPlaylist = playlist
        renamePlaylistTitle = playlist.title
        actionErrorMessage = nil
    }

    private func renameSelected() {
        guard let playlist = renamingPlaylist else { return }
        let name = trimmedRenameTitle
        guard !name.isEmpty, !isSubmitting else { return }
        isSubmitting = true
        actionErrorMessage = nil
        Task {
            do {
                try await api.renamePlaylist(playlistId: playlist.id, name: name)
                if let idx = playlists.firstIndex(where: { $0.id == playlist.id }) {
                    var updated = playlists[idx]
                    updated.title = name
                    playlists[idx] = updated
                }
                renamingPlaylist = nil
                renamePlaylistTitle = ""
            } catch {
                actionErrorMessage = error.localizedDescription
            }
            isSubmitting = false
        }
    }

    private func deleteSelected(_ playlist: PlaylistInfo) {
        guard !isSubmitting else { return }
        isSubmitting = true
        actionErrorMessage = nil
        pendingDelete = nil
        Task {
            do {
                try await api.deletePlaylist(playlistId: playlist.id)
                playlists.removeAll { $0.id == playlist.id }
            } catch {
                actionErrorMessage = error.localizedDescription
            }
            isSubmitting = false
        }
    }
}
