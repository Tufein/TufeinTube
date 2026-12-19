import Foundation
import Observation
import os

private let bookmarksLog = Logger(subsystem: appSubsystem, category: "PlaylistBookmarks")

// MARK: - PlaylistBookmark

/// A remote playlist saved locally, without an account (LibreTube-style
/// playlist bookmark). `title`/`thumbnailURL` are best-effort metadata fetched
/// lazily by the Library UI; the playlist ID alone is enough to open it.
public struct PlaylistBookmark: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var playlistId: String
    public var title: String?
    public var thumbnailURL: URL?
    public var addedAt: Date

    public var id: String { playlistId }

    public init(playlistId: String, title: String? = nil, thumbnailURL: URL? = nil, addedAt: Date = Date()) {
        self.playlistId = playlistId
        self.title = title
        self.thumbnailURL = thumbnailURL
        self.addedAt = addedAt
    }

    // Migration-safe decoding: fields added after v1 (`title`, `thumbnailURL`)
    // decode as nil instead of failing the whole payload.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        playlistId = try container.decode(String.self, forKey: .playlistId)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        thumbnailURL = try container.decodeIfPresent(URL.self, forKey: .thumbnailURL)
        addedAt = try container.decodeIfPresent(Date.self, forKey: .addedAt) ?? .distantPast
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(playlistId, forKey: .playlistId)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(thumbnailURL, forKey: .thumbnailURL)
        try container.encode(addedAt, forKey: .addedAt)
    }

    private enum CodingKeys: String, CodingKey {
        case playlistId, title, thumbnailURL, addedAt
    }
}

// MARK: - LocalPlaylist

/// A guest-local playlist (NewPipe-style local playlist): lives only on this
/// device, holds video IDs, and never touches account APIs.
public struct LocalPlaylist: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: UUID
    public var title: String
    public var videoIds: [String]
    public var createdAt: Date

    public init(id: UUID = UUID(), title: String, videoIds: [String] = [], createdAt: Date = Date()) {
        self.id = id
        self.title = title
        self.videoIds = videoIds
        self.createdAt = createdAt
    }

    // Migration-safe decoding: `videoIds`/`createdAt` default when absent so
    // older payloads (or partial writes) still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? "Untitled Playlist"
        videoIds = try container.decodeIfPresent([String].self, forKey: .videoIds) ?? []
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .distantPast
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(videoIds, forKey: .videoIds)
        try container.encode(createdAt, forKey: .createdAt)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, videoIds, createdAt
    }
}

// MARK: - PlaylistBookmarksStore

/// Persists playlist bookmarks and guest-local playlists on-device in
/// UserDefaults as JSON. Entirely local-only: no account calls, no network.
/// Follows the `HiddenVideoStore` / `WatchLaterMembershipStore` pattern
/// (`@MainActor @Observable`, injectable `UserDefaults`).
@MainActor
@Observable
public final class PlaylistBookmarksStore {

    // MARK: - Singleton

    public static let shared = PlaylistBookmarksStore()

    // MARK: - Storage

    static let defaultsKey = "tufein.playlistBookmarks.v1"

    /// Bookmarked remote playlists, newest first.
    public private(set) var bookmarks: [PlaylistBookmark] = []
    /// Guest-local playlists, oldest first (creation order).
    public private(set) var localPlaylists: [LocalPlaylist] = []

    private let defaults: UserDefaults

    // MARK: - Init

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    /// Designated initializer for unit testing with an isolated defaults suite.
    public convenience init(suiteName: String) {
        let suiteDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        self.init(defaults: suiteDefaults)
    }

    // MARK: - Bookmarks

    public func isBookmarked(_ playlistId: String) -> Bool {
        guard let normalized = YouTubeLinkHandler.validatedPlaylistID(playlistId) else { return false }
        return bookmarks.contains { $0.playlistId == normalized }
    }

    /// Adds a bookmark. Dedupes by normalized playlist ID (a bare `VL…` browse
    /// ID and its stripped form are the same bookmark); re-adding refreshes any
    /// supplied title/thumbnail and keeps the original `addedAt`.
    /// - Returns: `true` when a new bookmark was inserted.
    @discardableResult
    public func addBookmark(
        playlistId rawPlaylistId: String,
        title: String? = nil,
        thumbnailURL: URL? = nil,
        at date: Date = Date()
    ) -> Bool {
        guard let playlistId = YouTubeLinkHandler.validatedPlaylistID(rawPlaylistId) else { return false }
        if let index = bookmarks.firstIndex(where: { $0.playlistId == playlistId }) {
            updateBookmarkMetadata(playlistId: playlistId, title: title, thumbnailURL: thumbnailURL)
            return false
        }
        bookmarks.insert(
            PlaylistBookmark(
                playlistId: playlistId,
                title: Self.cleanedTitle(title),
                thumbnailURL: thumbnailURL,
                addedAt: date
            ),
            at: 0
        )
        persist()
        return true
    }

    public func removeBookmark(_ rawPlaylistId: String) {
        guard let playlistId = YouTubeLinkHandler.validatedPlaylistID(rawPlaylistId) else { return }
        let originalCount = bookmarks.count
        bookmarks.removeAll { $0.playlistId == playlistId }
        if bookmarks.count != originalCount { persist() }
    }

    /// Toggles bookmark state for the header button in `PlaylistView`.
    /// - Returns: the new bookmarked state.
    @discardableResult
    public func toggleBookmark(
        _ playlistId: String,
        title: String? = nil,
        thumbnailURL: URL? = nil,
        at date: Date = Date()
    ) -> Bool {
        if isBookmarked(playlistId) {
            removeBookmark(playlistId)
            return false
        }
        return addBookmark(playlistId: playlistId, title: title, thumbnailURL: thumbnailURL, at: date)
    }

    /// Best-effort metadata refresh (called after a lazy playlist fetch).
    /// Only non-nil, non-empty values overwrite existing metadata.
    public func updateBookmarkMetadata(playlistId rawPlaylistId: String, title: String? = nil, thumbnailURL: URL? = nil)
    {
        guard let playlistId = YouTubeLinkHandler.validatedPlaylistID(rawPlaylistId),
            let index = bookmarks.firstIndex(where: { $0.playlistId == playlistId })
        else { return }
        var changed = false
        if let cleaned = Self.cleanedTitle(title), cleaned != bookmarks[index].title {
            bookmarks[index].title = cleaned
            changed = true
        }
        if let thumbnailURL, thumbnailURL != bookmarks[index].thumbnailURL {
            bookmarks[index].thumbnailURL = thumbnailURL
            changed = true
        }
        if changed { persist() }
    }

    // MARK: - Local playlists

    /// Creates a guest-local playlist. Returns `nil` for an empty title.
    /// Video IDs are trimmed, empties dropped, and deduped preserving order.
    @discardableResult
    public func createLocalPlaylist(
        title: String,
        videoIds: [String] = [],
        at date: Date = Date()
    ) -> LocalPlaylist? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return nil }
        let playlist = LocalPlaylist(
            title: trimmedTitle,
            videoIds: Self.deduplicatedVideoIds(videoIds),
            createdAt: date
        )
        localPlaylists.append(playlist)
        persist()
        return playlist
    }

    public func localPlaylist(id: UUID) -> LocalPlaylist? {
        localPlaylists.first { $0.id == id }
    }

    /// Appends videos not already present, preserving existing order first.
    /// No-op for an unknown playlist ID.
    public func addVideos(_ videoIds: [String], to playlistId: UUID) {
        guard let index = localPlaylists.firstIndex(where: { $0.id == playlistId }) else { return }
        let existing = Self.deduplicatedVideoIds(localPlaylists[index].videoIds + videoIds)
        guard existing != localPlaylists[index].videoIds else { return }
        localPlaylists[index].videoIds = existing
        persist()
    }

    public func addVideo(_ videoId: String, to playlistId: UUID) {
        addVideos([videoId], to: playlistId)
    }

    public func removeVideos(_ videoIds: [String], from playlistId: UUID) {
        guard let index = localPlaylists.firstIndex(where: { $0.id == playlistId }) else { return }
        let removed = Set(videoIds)
        let kept = localPlaylists[index].videoIds.filter { !removed.contains($0) }
        guard kept != localPlaylists[index].videoIds else { return }
        localPlaylists[index].videoIds = kept
        persist()
    }

    public func removeVideo(_ videoId: String, from playlistId: UUID) {
        removeVideos([videoId], from: playlistId)
    }

    public func contains(_ videoId: String, inLocalPlaylist playlistId: UUID) -> Bool {
        localPlaylist(id: playlistId)?.videoIds.contains(videoId) ?? false
    }

    public func deleteLocalPlaylist(id: UUID) {
        let originalCount = localPlaylists.count
        localPlaylists.removeAll { $0.id == id }
        if localPlaylists.count != originalCount { persist() }
    }

    /// Renames a local playlist. Empty/whitespace titles are ignored.
    public func renameLocalPlaylist(id: UUID, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = localPlaylists.firstIndex(where: { $0.id == id }) else { return }
        guard localPlaylists[index].title != trimmed else { return }
        localPlaylists[index].title = trimmed
        persist()
    }

    // MARK: - Persistence

    private struct PersistedState: Codable {
        var bookmarks: [PlaylistBookmark]
        var localPlaylists: [LocalPlaylist]

        init(bookmarks: [PlaylistBookmark], localPlaylists: [LocalPlaylist]) {
            self.bookmarks = bookmarks
            self.localPlaylists = localPlaylists
        }

        // Migration-safe: a missing array decodes as empty instead of failing.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            bookmarks = try container.decodeIfPresent([PlaylistBookmark].self, forKey: .bookmarks) ?? []
            localPlaylists = try container.decodeIfPresent([LocalPlaylist].self, forKey: .localPlaylists) ?? []
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(bookmarks, forKey: .bookmarks)
            try container.encode(localPlaylists, forKey: .localPlaylists)
        }

        private enum CodingKeys: String, CodingKey {
            case bookmarks, localPlaylists
        }
    }

    private func load() {
        guard let data = defaults.data(forKey: Self.defaultsKey) else { return }
        do {
            let state = try JSONDecoder().decode(PersistedState.self, from: data)
            // Normalize on load so duplicates/invalid IDs from older or
            // hand-edited payloads can never wedge the UI lists.
            var seenBookmarkIds = Set<String>()
            bookmarks = state.bookmarks.compactMap { bookmark in
                guard let normalized = YouTubeLinkHandler.validatedPlaylistID(bookmark.playlistId),
                    seenBookmarkIds.insert(normalized).inserted
                else { return nil }
                var copy = bookmark
                copy.playlistId = normalized
                return copy
            }
            .sorted { $0.addedAt > $1.addedAt }
            localPlaylists = state.localPlaylists.map { playlist in
                var copy = playlist
                copy.videoIds = Self.deduplicatedVideoIds(playlist.videoIds)
                return copy
            }
        } catch {
            bookmarksLog.error(
                "[\(Self.defaultsKey, privacy: .public)] load failed, starting empty: \(error.localizedDescription, privacy: .public)"
            )
            bookmarks = []
            localPlaylists = []
        }
    }

    private func persist() {
        do {
            let state = PersistedState(bookmarks: bookmarks, localPlaylists: localPlaylists)
            let data = try JSONEncoder().encode(state)
            defaults.set(data, forKey: Self.defaultsKey)
        } catch {
            bookmarksLog.error(
                "[\(Self.defaultsKey, privacy: .public)] persist failed: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    // MARK: - Helpers

    private static func cleanedTitle(_ title: String?) -> String? {
        guard let title else { return nil }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func deduplicatedVideoIds(_ videoIds: [String]) -> [String] {
        var seen = Set<String>()
        return videoIds.compactMap { rawVideoId in
            let trimmed = rawVideoId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return nil }
            return trimmed
        }
    }
}

// MARK: - YouTubeLinkHandler playlist extraction
//
// `YouTubeLinkHandler` shipped with video-ID extraction only; playlist
// bookmarks need the mirror image for the `list` query parameter. Kept in
// this file (W12 owns it) so the original handler file stays untouched.

extension YouTubeLinkHandler {

    /// Validates and normalizes a raw playlist ID: trims whitespace, strips a
    /// leading `VL` browse prefix, and checks length/charset. Rejects
    /// UUID-shaped strings (those are guest-local playlist IDs, not remote
    /// playlists). Returns `nil` for anything that is not a plausible ID.
    public static func validatedPlaylistID(_ rawValue: String) -> String? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate =
            trimmed.hasPrefix("VL") && trimmed.count > 2 ? String(trimmed.dropFirst(2)) : trimmed
        guard (2...64).contains(candidate.count) else { return nil }
        guard UUID(uuidString: candidate) == nil else { return nil }
        let allowedChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard candidate.unicodeScalars.allSatisfy({ allowedChars.contains($0) }) else { return nil }
        return candidate
    }

    /// Extracts a playlist ID from a YouTube URL, e.g.
    /// `https://www.youtube.com/playlist?list=PL…`, a `watch?v=…&list=PL…`
    /// URL, or a `youtube://` deep link. Non-YouTube hosts are rejected.
    public static func playlistID(from url: URL) -> String? {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "youtube" || scheme == "vnd.youtube" {
            guard let list = playlistQueryParam("list", in: url) else { return nil }
            return validatedPlaylistID(list)
        }
        guard scheme == "https" || scheme == "http" else { return nil }
        guard let host = url.host?.lowercased() else { return nil }
        guard
            host == "youtube.com" || host == "www.youtube.com" || host == "m.youtube.com"
                || host == "youtu.be" || host == "music.youtube.com"
                || host == "youtube-nocookie.com" || host == "www.youtube-nocookie.com"
                || host == "m.youtube-nocookie.com"
        else {
            return nil
        }
        guard let list = playlistQueryParam("list", in: url) else { return nil }
        return validatedPlaylistID(list)
    }

    /// Extracts a playlist ID from free-form user input: a playlist URL, a
    /// scheme-less host URL (`youtube.com/playlist?list=…`), or a raw playlist
    /// ID. Returns `nil` for anything else (including watch URLs with no
    /// `list` parameter and non-YouTube URLs).
    public static func playlistID(from string: String) -> String? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), url.scheme != nil {
            return playlistID(from: url)
        }
        if trimmed.contains("?") || trimmed.contains("/"),
            let url = URL(string: "https://\(trimmed)"),
            let playlistId = playlistID(from: url)
        {
            return playlistId
        }
        return validatedPlaylistID(trimmed)
    }

    /// Extracts a video ID from free-form user input: a watch/shorts/live URL,
    /// a scheme-less host URL, or a raw 11-character video ID. Used by the
    /// guest-local playlist "add video" field.
    public static func videoID(from string: String) -> String? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), url.scheme != nil {
            return videoID(from: url)
        }
        if trimmed.contains("/") || trimmed.contains("?"),
            let url = URL(string: "https://\(trimmed)"),
            let videoId = videoID(from: url)
        {
            return videoId
        }
        guard trimmed.count == 11 else { return nil }
        let allowedChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard trimmed.unicodeScalars.allSatisfy({ allowedChars.contains($0) }) else { return nil }
        return trimmed
    }

    private static func playlistQueryParam(_ name: String, in url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        return components.queryItems?.first(where: { $0.name == name })?.value
    }
}
