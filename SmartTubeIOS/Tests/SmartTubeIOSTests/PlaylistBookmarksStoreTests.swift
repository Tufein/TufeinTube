import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - PlaylistBookmarksStoreTests
//
// Covers the W12 guest-local store: bookmark CRUD/dedupe/persistence, local
// playlist membership, migration-safe decoding, and playlist URL → ID
// extraction. No network; each store gets an isolated UserDefaults suite.

private let playlistID1 = "PL1234567890abcdefghijklmnopqrstuv"
private let playlistID2 = "UU1234567890abcdefghijklmnopqrstuv"
private let videoID1 = "dQw4w9WgXcQ"
private let videoID2 = "abc12345678"
private let videoID3 = "XYZ-abc_123"

private func makeDefaults() -> (suiteName: String, defaults: UserDefaults) {
    let suiteName = "playlist-bookmarks-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName) ?? .standard
    return (suiteName, defaults)
}

// MARK: - Bookmarks

@Suite("PlaylistBookmarksStore bookmarks")
@MainActor
struct PlaylistBookmarkStoreTests {

    @Test("add, isBookmarked, remove round-trip")
    func addRemoveRoundTrip() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = PlaylistBookmarksStore(defaults: defaults)

        #expect(store.bookmarks.isEmpty)
        #expect(!store.isBookmarked(playlistID1))
        #expect(store.addBookmark(playlistId: playlistID1, title: "Mix"))
        #expect(store.isBookmarked(playlistID1))
        #expect(store.bookmarks.count == 1)
        #expect(store.bookmarks[0].title == "Mix")

        store.removeBookmark(playlistID1)
        #expect(!store.isBookmarked(playlistID1))
        #expect(store.bookmarks.isEmpty)
    }

    @Test("adding the same playlist twice dedupes and keeps the original addedAt")
    func addDedupes() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = PlaylistBookmarksStore(defaults: defaults)
        let firstDate = Date(timeIntervalSince1970: 1000)
        let secondDate = Date(timeIntervalSince1970: 2000)

        #expect(store.addBookmark(playlistId: playlistID1, title: "First", at: firstDate))
        #expect(!store.addBookmark(playlistId: playlistID1, title: "Updated", at: secondDate))
        #expect(store.bookmarks.count == 1)
        #expect(store.bookmarks[0].addedAt == firstDate)
        // Supplied metadata refreshes on re-add; identity does not duplicate.
        #expect(store.bookmarks[0].title == "Updated")
    }

    @Test("VL-prefixed browse ID and bare ID are the same bookmark")
    func vlPrefixDedupes() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = PlaylistBookmarksStore(defaults: defaults)

        #expect(store.addBookmark(playlistId: "VL\(playlistID1)"))
        #expect(store.isBookmarked(playlistID1))
        #expect(!store.addBookmark(playlistId: playlistID1))
        #expect(store.bookmarks.count == 1)
        #expect(store.bookmarks[0].playlistId == playlistID1)

        store.removeBookmark("VL\(playlistID1)")
        #expect(store.bookmarks.isEmpty)
    }

    @Test("bookmarks list newest first")
    func newestFirst() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = PlaylistBookmarksStore(defaults: defaults)

        store.addBookmark(playlistId: playlistID1, at: Date(timeIntervalSince1970: 1000))
        store.addBookmark(playlistId: playlistID2, at: Date(timeIntervalSince1970: 2000))
        #expect(store.bookmarks.map(\.playlistId) == [playlistID2, playlistID1])
    }

    @Test("invalid playlist IDs are rejected")
    func invalidIDsRejected() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = PlaylistBookmarksStore(defaults: defaults)

        #expect(!store.addBookmark(playlistId: ""))
        #expect(!store.addBookmark(playlistId: "   "))
        #expect(!store.addBookmark(playlistId: "x"))
        #expect(!store.addBookmark(playlistId: "not a playlist!"))
        #expect(!store.addBookmark(playlistId: UUID().uuidString))
        #expect(!store.isBookmarked("not a playlist!"))
        #expect(store.bookmarks.isEmpty)
    }

    @Test("toggle flips bookmark state and reports the new state")
    func toggle() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = PlaylistBookmarksStore(defaults: defaults)

        #expect(store.toggleBookmark(playlistID1, title: "Mix"))
        #expect(store.isBookmarked(playlistID1))
        #expect(!store.toggleBookmark(playlistID1))
        #expect(!store.isBookmarked(playlistID1))
        #expect(store.bookmarks.isEmpty)
    }

    @Test("updateBookmarkMetadata fills title/thumbnail without duplicating")
    func updateMetadata() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = PlaylistBookmarksStore(defaults: defaults)
        let cover = URL(string: "https://i.ytimg.com/vi/x/hqdefault.jpg")

        store.addBookmark(playlistId: playlistID1)
        #expect(store.bookmarks[0].title == nil)
        store.updateBookmarkMetadata(playlistId: playlistID1, title: "Fetched Title", thumbnailURL: cover)
        #expect(store.bookmarks.count == 1)
        #expect(store.bookmarks[0].title == "Fetched Title")
        #expect(store.bookmarks[0].thumbnailURL == cover)

        // Unknown ID is a no-op.
        store.updateBookmarkMetadata(playlistId: playlistID2, title: "Nope")
        #expect(store.bookmarks.count == 1)
    }

    @Test("bookmarks persist across store re-initialization")
    func bookmarksPersist() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let cover = URL(string: "https://i.ytimg.com/vi/x/hqdefault.jpg")

        let store = PlaylistBookmarksStore(defaults: defaults)
        store.addBookmark(playlistId: playlistID1, title: "Keep Me", thumbnailURL: cover)

        let reloaded = PlaylistBookmarksStore(defaults: defaults)
        #expect(reloaded.bookmarks.count == 1)
        #expect(reloaded.bookmarks[0].playlistId == playlistID1)
        #expect(reloaded.bookmarks[0].title == "Keep Me")
        #expect(reloaded.bookmarks[0].thumbnailURL == cover)

        reloaded.removeBookmark(playlistID1)
        #expect(PlaylistBookmarksStore(defaults: defaults).bookmarks.isEmpty)
    }

    @Test("suiteName initializer isolates state per suite")
    func suiteIsolation() {
        let suiteA = "playlist-bookmarks-A-\(UUID().uuidString)"
        let suiteB = "playlist-bookmarks-B-\(UUID().uuidString)"
        defer {
            UserDefaults(suiteName: suiteA)?.removePersistentDomain(forName: suiteA)
            UserDefaults(suiteName: suiteB)?.removePersistentDomain(forName: suiteB)
        }

        let storeA = PlaylistBookmarksStore(suiteName: suiteA)
        storeA.addBookmark(playlistId: playlistID1)
        #expect(PlaylistBookmarksStore(suiteName: suiteA).isBookmarked(playlistID1))
        #expect(!PlaylistBookmarksStore(suiteName: suiteB).isBookmarked(playlistID1))
    }
}

// MARK: - Local playlists

@Suite("PlaylistBookmarksStore local playlists")
@MainActor
struct LocalPlaylistStoreTests {

    @Test("create trims and dedupes seed videos; empty titles are rejected")
    func create() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = PlaylistBookmarksStore(defaults: defaults)

        #expect(store.createLocalPlaylist(title: "") == nil)
        #expect(store.createLocalPlaylist(title: "   ") == nil)
        #expect(store.localPlaylists.isEmpty)

        let created = store.createLocalPlaylist(
            title: "  Favorites  ",
            videoIds: [videoID1, " \(videoID1) ", "", videoID2]
        )
        #expect(created != nil)
        #expect(created?.title == "Favorites")
        #expect(created?.videoIds == [videoID1, videoID2])
        #expect(store.localPlaylists.count == 1)
    }

    @Test("two local playlists may share a title but never an ID")
    func duplicateTitlesAllowed() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = PlaylistBookmarksStore(defaults: defaults)

        let first = store.createLocalPlaylist(title: "Same")
        let second = store.createLocalPlaylist(title: "Same")
        #expect(first != nil && second != nil)
        #expect(first?.id != second?.id)
        #expect(store.localPlaylists.count == 2)
    }

    @Test("addVideos appends only new videos, preserving order")
    func addVideosMembership() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = PlaylistBookmarksStore(defaults: defaults)
        guard let playlist = store.createLocalPlaylist(title: "List", videoIds: [videoID1]) else {
            Issue.record("createLocalPlaylist unexpectedly returned nil")
            return
        }

        store.addVideos([videoID2, videoID1, videoID3, videoID2], to: playlist.id)
        #expect(store.localPlaylist(id: playlist.id)?.videoIds == [videoID1, videoID2, videoID3])
        #expect(store.contains(videoID2, inLocalPlaylist: playlist.id))
        #expect(!store.contains("missing1234", inLocalPlaylist: playlist.id))

        store.addVideo(videoID3, to: playlist.id)
        #expect(store.localPlaylist(id: playlist.id)?.videoIds == [videoID1, videoID2, videoID3])

        // Unknown playlist ID is a no-op.
        store.addVideos([videoID1], to: UUID())
        #expect(store.localPlaylists.count == 1)
    }

    @Test("removeVideos and removeVideo drop only the named videos")
    func removeVideosMembership() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = PlaylistBookmarksStore(defaults: defaults)
        guard let playlist = store.createLocalPlaylist(title: "List", videoIds: [videoID1, videoID2, videoID3]) else {
            Issue.record("createLocalPlaylist unexpectedly returned nil")
            return
        }

        store.removeVideos([videoID2, "absent"], from: playlist.id)
        #expect(store.localPlaylist(id: playlist.id)?.videoIds == [videoID1, videoID3])

        store.removeVideo(videoID1, from: playlist.id)
        #expect(store.localPlaylist(id: playlist.id)?.videoIds == [videoID3])
        #expect(!store.contains(videoID2, inLocalPlaylist: playlist.id))
    }

    @Test("rename trims and ignores empty titles; delete removes the playlist")
    func renameAndDelete() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = PlaylistBookmarksStore(defaults: defaults)
        guard let playlist = store.createLocalPlaylist(title: "Old") else {
            Issue.record("createLocalPlaylist unexpectedly returned nil")
            return
        }

        store.renameLocalPlaylist(id: playlist.id, title: "   ")
        #expect(store.localPlaylist(id: playlist.id)?.title == "Old")

        store.renameLocalPlaylist(id: playlist.id, title: "  New Name ")
        #expect(store.localPlaylist(id: playlist.id)?.title == "New Name")

        store.deleteLocalPlaylist(id: playlist.id)
        #expect(store.localPlaylist(id: playlist.id) == nil)
        #expect(store.localPlaylists.isEmpty)
    }

    @Test("local playlists persist across store re-initialization")
    func localPlaylistsPersist() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = PlaylistBookmarksStore(defaults: defaults)
        guard let playlist = store.createLocalPlaylist(title: "Keep", videoIds: [videoID1]) else {
            Issue.record("createLocalPlaylist unexpectedly returned nil")
            return
        }
        store.addVideo(videoID2, to: playlist.id)

        let reloaded = PlaylistBookmarksStore(defaults: defaults)
        #expect(reloaded.localPlaylists.count == 1)
        #expect(reloaded.localPlaylists[0].id == playlist.id)
        #expect(reloaded.localPlaylists[0].title == "Keep")
        #expect(reloaded.localPlaylists[0].videoIds == [videoID1, videoID2])
        #expect(reloaded.localPlaylists[0].createdAt == playlist.createdAt)
    }
}

// MARK: - Migration-safe decoding

@Suite("PlaylistBookmarksStore migration")
@MainActor
struct PlaylistBookmarksMigrationTests {

    @Test("older payloads missing optional fields still decode")
    func missingOptionalFieldsDecode() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let localID = UUID()
        // v0-style payload: no title/thumbnailURL/addedAt on the bookmark,
        // no videoIds/createdAt on the local playlist.
        let json = """
            {"bookmarks":[{"playlistId":"\(playlistID1)"}],"localPlaylists":[{"id":"\(localID.uuidString)","title":"Old"}]}
            """
        defaults.set(Data(json.utf8), forKey: PlaylistBookmarksStore.defaultsKey)

        let store = PlaylistBookmarksStore(defaults: defaults)
        #expect(store.bookmarks.count == 1)
        #expect(store.bookmarks[0].playlistId == playlistID1)
        #expect(store.bookmarks[0].title == nil)
        #expect(store.bookmarks[0].thumbnailURL == nil)
        #expect(store.localPlaylists.count == 1)
        #expect(store.localPlaylists[0].id == localID)
        #expect(store.localPlaylists[0].title == "Old")
        #expect(store.localPlaylists[0].videoIds.isEmpty)
    }

    @Test("payload with a missing top-level array decodes the other as empty")
    func missingTopLevelArrayDecodes() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let json = "{\"bookmarks\":[{\"playlistId\":\"\(playlistID1)\"}]}"
        defaults.set(Data(json.utf8), forKey: PlaylistBookmarksStore.defaultsKey)

        let store = PlaylistBookmarksStore(defaults: defaults)
        #expect(store.bookmarks.count == 1)
        #expect(store.localPlaylists.isEmpty)
    }

    @Test("corrupt payload starts empty instead of crashing")
    func corruptPayloadStartsEmpty() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(Data("not json".utf8), forKey: PlaylistBookmarksStore.defaultsKey)

        let store = PlaylistBookmarksStore(defaults: defaults)
        #expect(store.bookmarks.isEmpty)
        #expect(store.localPlaylists.isEmpty)
        // Store remains usable afterwards.
        #expect(store.addBookmark(playlistId: playlistID1))
    }
}

// MARK: - Playlist URL / ID extraction

@Suite("Playlist ID extraction")
struct PlaylistIDExtractionTests {

    @Test("watch URL with list parameter extracts the playlist ID")
    func watchWithList() throws {
        let input = "https://www.youtube.com/watch?v=\(videoID1)&list=\(playlistID1)"
        #expect(YouTubeLinkHandler.playlistID(from: input) == playlistID1)
        let url = try #require(URL(string: input))
        #expect(YouTubeLinkHandler.playlistID(from: url) == playlistID1)
    }

    @Test("/playlist?list= URL extracts the playlist ID")
    func playlistPath() {
        let input = "https://www.youtube.com/playlist?list=\(playlistID1)"
        #expect(YouTubeLinkHandler.playlistID(from: input) == playlistID1)
    }

    @Test("mobile and music hosts extract the playlist ID")
    func mobileAndMusicHosts() {
        #expect(
            YouTubeLinkHandler.playlistID(from: "https://m.youtube.com/playlist?list=\(playlistID2)")
                == playlistID2
        )
        #expect(
            YouTubeLinkHandler.playlistID(from: "https://music.youtube.com/playlist?list=\(playlistID1)")
                == playlistID1
        )
        #expect(
            YouTubeLinkHandler.playlistID(from: "https://youtu.be/\(videoID1)?list=\(playlistID1)")
                == playlistID1
        )
    }

    @Test("VL-prefixed list values are normalized to the bare playlist ID")
    func vlPrefixNormalized() {
        #expect(
            YouTubeLinkHandler.playlistID(from: "https://www.youtube.com/playlist?list=VL\(playlistID1)")
                == playlistID1
        )
    }

    @Test("raw playlist IDs pass through (including WL/LL)")
    func rawIDs() {
        #expect(YouTubeLinkHandler.playlistID(from: playlistID1) == playlistID1)
        #expect(YouTubeLinkHandler.playlistID(from: "  \(playlistID2)  ") == playlistID2)
        #expect(YouTubeLinkHandler.playlistID(from: "WL") == "WL")
        #expect(YouTubeLinkHandler.playlistID(from: "LL") == "LL")
    }

    @Test("scheme-less host URLs extract the playlist ID")
    func schemelessURL() {
        #expect(
            YouTubeLinkHandler.playlistID(from: "www.youtube.com/playlist?list=\(playlistID1)")
                == playlistID1
        )
    }

    @Test("invalid inputs return nil")
    func invalidInputs() {
        #expect(YouTubeLinkHandler.playlistID(from: "") == nil)
        #expect(YouTubeLinkHandler.playlistID(from: "   ") == nil)
        #expect(YouTubeLinkHandler.playlistID(from: "not a playlist!!") == nil)
        #expect(YouTubeLinkHandler.playlistID(from: "x") == nil)
        // Watch URL with no list parameter is a video, not a playlist.
        #expect(
            YouTubeLinkHandler.playlistID(from: "https://www.youtube.com/watch?v=\(videoID1)") == nil
        )
        // Playlist path with no list parameter.
        #expect(YouTubeLinkHandler.playlistID(from: "https://www.youtube.com/playlist") == nil)
        // Non-YouTube host, even with a list parameter.
        #expect(
            YouTubeLinkHandler.playlistID(from: "https://vimeo.com/playlist?list=\(playlistID1)") == nil
        )
        // Invalid characters in the list value.
        #expect(
            YouTubeLinkHandler.playlistID(from: "https://www.youtube.com/playlist?list=PL!!!bad") == nil
        )
        #expect(
            YouTubeLinkHandler.playlistID(from: "https://www.youtube.com/playlist?list=") == nil
        )
    }

    @Test("videoID(from:) accepts video URLs and raw IDs for local playlists")
    func videoIDFromString() {
        #expect(YouTubeLinkHandler.videoID(from: videoID1) == videoID1)
        #expect(YouTubeLinkHandler.videoID(from: "https://www.youtube.com/watch?v=\(videoID1)") == videoID1)
        #expect(YouTubeLinkHandler.videoID(from: "https://youtu.be/\(videoID1)") == videoID1)
        #expect(YouTubeLinkHandler.videoID(from: "www.youtube.com/watch?v=\(videoID1)") == videoID1)
        #expect(YouTubeLinkHandler.videoID(from: "too-short") == nil)
        #expect(YouTubeLinkHandler.videoID(from: "") == nil)
        // A playlist URL is not a video.
        #expect(
            YouTubeLinkHandler.videoID(from: "https://www.youtube.com/playlist?list=\(playlistID1)") == nil
        )
    }
}
