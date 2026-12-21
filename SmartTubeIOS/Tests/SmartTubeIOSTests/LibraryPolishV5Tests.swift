import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - LibraryPolishV5Tests (V5 library polish)
//
// Covers the three pure pieces behind the V5 library wins, with no network,
// no sleeps, and no shared (`static`/`shared`) state:
//   • QueueDurationSummary — total queue runtime math (unknown durations,
//     empty queues, hour formatting).
//   • PlaylistCloner — clone ordering, page-following, the account
//     create+per-video-add loop (per-item failure reporting, mirrors the V4
//     import apply loop), and the guest bulk-create path.
//   • PlaylistShufflePlay — shuffled-copy ordering with an injected
//     generator (deterministic, a true permutation, source untouched).
// The SwiftUI chrome itself is exercised by UI tests, not here.

@Suite("V5 Library Polish — Queue Duration / Playlist Clone / Shuffle-Play")
@MainActor
struct LibraryPolishV5Tests {

    // MARK: - Helpers

    private func makeVideo(id: String, duration: TimeInterval? = nil) -> Video {
        Video(id: id, title: "Video \(id)", channelTitle: "Channel", duration: duration)
    }

    // MARK: - QueueDurationSummary

    @Test("duration summary of an empty queue is zero with nothing known or unknown")
    func durationSummaryEmpty() {
        let summary = QueueDurationSummary.summarize([])
        #expect(summary.totalSeconds == 0)
        #expect(summary.knownCount == 0)
        #expect(summary.unknownCount == 0)
        #expect(summary.hasKnownDuration == false)
        #expect(summary.formattedTotal == "0:00")
    }

    @Test("duration summary sums every known duration")
    func durationSummaryAllKnown() {
        let summary = QueueDurationSummary.summarize([
            makeVideo(id: "a", duration: 61),
            makeVideo(id: "b", duration: 5),
            makeVideo(id: "c", duration: 34),
        ])
        #expect(summary.totalSeconds == 100)
        #expect(summary.knownCount == 3)
        #expect(summary.unknownCount == 0)
        #expect(summary.formattedTotal == "1:40")
    }

    @Test("duration summary excludes unknown durations from the total but counts them")
    func durationSummaryMixedKnownUnknown() {
        let summary = QueueDurationSummary.summarize([
            makeVideo(id: "a", duration: 120),
            makeVideo(id: "b"),  // nil duration (live / unfetched)
            makeVideo(id: "c", duration: 60),
            makeVideo(id: "d"),
        ])
        #expect(summary.totalSeconds == 180)
        #expect(summary.knownCount == 2)
        #expect(summary.unknownCount == 2)
        #expect(summary.hasKnownDuration == true)
        #expect(summary.formattedTotal == "3:00")
    }

    @Test("duration summary with no known durations reports zero known (honest unknown)")
    func durationSummaryAllUnknown() {
        let summary = QueueDurationSummary.summarize([
            makeVideo(id: "a"),
            makeVideo(id: "b"),
        ])
        #expect(summary.totalSeconds == 0)
        #expect(summary.knownCount == 0)
        #expect(summary.unknownCount == 2)
        #expect(summary.hasKnownDuration == false)
    }

    @Test("duration summary formats totals past an hour as h:mm:ss")
    func durationSummaryHourFormatting() {
        let summary = QueueDurationSummary.summarize([
            makeVideo(id: "a", duration: 3600),
            makeVideo(id: "b", duration: 61),
            makeVideo(id: "c", duration: 2),
        ])
        #expect(summary.totalSeconds == 3663)
        #expect(summary.formattedTotal == "1:01:03")

        let multiHour = QueueDurationSummary.summarize([
            makeVideo(id: "a", duration: 7200),
            makeVideo(id: "b", duration: 120),
        ])
        #expect(multiHour.formattedTotal == "2:02:00")
    }

    @Test("a zero duration is known, negative and non-finite durations are unknown")
    func durationSummaryEdgeDurations() {
        let summary = QueueDurationSummary.summarize([
            makeVideo(id: "a", duration: 0),
            makeVideo(id: "b", duration: -30),
            makeVideo(id: "c", duration: .nan),
            makeVideo(id: "d", duration: .infinity),
            makeVideo(id: "e", duration: 30),
        ])
        #expect(summary.totalSeconds == 30)
        #expect(summary.knownCount == 2)
        #expect(summary.unknownCount == 3)
    }

    // MARK: - PlaylistCloner.cloneTitle

    @Test("clone title keeps a real source title, trimmed")
    func cloneTitleKeepsSourceTitle() {
        #expect(PlaylistCloner.cloneTitle(sourceTitle: "  Favorites  ", sourcePlaylistId: "PLabc") == "Favorites")
        #expect(PlaylistCloner.cloneTitle(sourceTitle: "Favorites", sourcePlaylistId: "PLabc") == "Favorites")
    }

    @Test("clone title falls back when the source title is blank or just the playlist ID")
    func cloneTitleFallsBack() {
        #expect(PlaylistCloner.cloneTitle(sourceTitle: "", sourcePlaylistId: "PLabc") == "Cloned Playlist")
        #expect(PlaylistCloner.cloneTitle(sourceTitle: "   ", sourcePlaylistId: "PLabc") == "Cloned Playlist")
        #expect(PlaylistCloner.cloneTitle(sourceTitle: "PLabc", sourcePlaylistId: "PLabc") == "Cloned Playlist")
    }

    // MARK: - PlaylistCloner.orderedVideoIds

    @Test("clone order dedupes preserving first occurrence, trims, and drops empties")
    func cloneOrderDedupesPreservingOrder() {
        let videos = ["b", "a", "b", "", "  c  ", "a", " "].map { makeVideo(id: $0) }
        #expect(PlaylistCloner.orderedVideoIds(from: videos) == ["b", "a", "c"])
        #expect(PlaylistCloner.orderedVideoIds(from: []).isEmpty)
    }

    // MARK: - PlaylistCloner.fetchAllVideos

    @Test("fetchAllVideos follows continuations to the last page in order")
    func fetchAllFollowsPages() async throws {
        let pages: [String?: VideoGroup] = [
            nil: VideoGroup(
                title: "P", videos: [makeVideo(id: "a"), makeVideo(id: "b")], nextPageToken: "t2"),
            "t2": VideoGroup(title: "P", videos: [makeVideo(id: "c")], nextPageToken: nil),
        ]
        var requestedTokens: [String?] = []
        let videos = try await PlaylistCloner.fetchAllVideos(playlistId: "PLx") { _, token in
            requestedTokens.append(token)
            return pages[token] ?? VideoGroup(title: "P", videos: [])
        }
        #expect(videos.map(\.id) == ["a", "b", "c"])
        #expect(requestedTokens == [nil, "t2"])
    }

    @Test("fetchAllVideos stops when a continuation token repeats (cycle guard)")
    func fetchAllStopsOnTokenCycle() async throws {
        var calls = 0
        let videos = try await PlaylistCloner.fetchAllVideos(playlistId: "PLx") { _, _ in
            calls += 1
            // Every page hands back the same token: without the guard this
            // loop would never terminate.
            return VideoGroup(title: "P", videos: [makeVideo(id: "a")], nextPageToken: "same")
        }
        #expect(videos.map(\.id) == ["a", "a"])
        #expect(calls == 2)
    }

    @Test("fetchAllVideos stops on an empty continuation token")
    func fetchAllStopsOnEmptyToken() async throws {
        let videos = try await PlaylistCloner.fetchAllVideos(playlistId: "PLx") { _, _ in
            VideoGroup(title: "P", videos: [makeVideo(id: "a")], nextPageToken: "")
        }
        #expect(videos.map(\.id) == ["a"])
    }

    @Test("fetchAllVideos propagates a page fetch failure")
    func fetchAllPropagatesFailure() async {
        do {
            _ = try await PlaylistCloner.fetchAllVideos(playlistId: "PLx") { _, _ in
                throw APIError.unavailable("offline")
            }
            #expect(Bool(false), "expected fetchAllVideos to throw")
        } catch {
            #expect(error.localizedDescription.contains("offline"))
        }
    }

    // MARK: - PlaylistCloner.cloneToAccount

    @Test("account clone creates empty first, then adds every video in order")
    func accountCloneAddsInOrder() async {
        var createdWith: [(title: String, ids: [String])] = []
        var added: [(playlistId: String, videoId: String)] = []
        let videos = ["a", "b", "c"].map { makeVideo(id: $0) }

        let outcome = await PlaylistCloner.cloneToAccount(
            title: "Favorites",
            videos: videos,
            videoIds: ["a", "b", "c"],
            createPlaylist: { title, ids in
                createdWith.append((title, ids))
                return "PLclone"
            },
            addVideo: { playlistId, videoId in
                added.append((playlistId, videoId))
            }
        )

        #expect(outcome.playlistId == "PLclone")
        #expect(outcome.succeededVideoIds == ["a", "b", "c"])
        #expect(outcome.failures.isEmpty)
        #expect(outcome.totalCount == 3)
        #expect(createdWith.count == 1)
        #expect(createdWith.first?.title == "Favorites")
        #expect(createdWith.first?.ids.isEmpty == true)
        #expect(added.map(\.videoId) == ["a", "b", "c"])
        #expect(added.allSatisfy { $0.playlistId == "PLclone" })
    }

    @Test("account clone continues past a per-video failure and reports it by title")
    func accountCloneReportsPerItemFailures() async {
        let videos = [
            makeVideo(id: "good1"),
            Video(id: "bad", title: "Broken Video", channelTitle: "Channel"),
            makeVideo(id: "good2"),
        ]
        var attempted: [String] = []

        let outcome = await PlaylistCloner.cloneToAccount(
            title: "Mix",
            videos: videos,
            videoIds: ["good1", "bad", "good2"],
            createPlaylist: { _, _ in "PLclone" },
            addVideo: { _, videoId in
                attempted.append(videoId)
                if videoId == "bad" { throw APIError.unavailable("video unavailable") }
            }
        )

        #expect(attempted == ["good1", "bad", "good2"])
        #expect(outcome.playlistId == "PLclone")
        #expect(outcome.succeededVideoIds == ["good1", "good2"])
        #expect(outcome.totalCount == 3)
        #expect(outcome.failures.count == 1)
        #expect(outcome.failures.first?.videoId == "bad")
        #expect(outcome.failures.first?.displayName == "Broken Video")
        #expect(outcome.failures.first?.message.contains("video unavailable") == true)
    }

    @Test("account clone with a nil created playlist ID adds nothing and reports the failure")
    func accountCloneNilCreatedId() async {
        var addCalls = 0
        let outcome = await PlaylistCloner.cloneToAccount(
            title: "Mix",
            videos: [makeVideo(id: "a")],
            videoIds: ["a"],
            createPlaylist: { _, _ in nil },
            addVideo: { _, _ in addCalls += 1 }
        )
        #expect(outcome.playlistId == nil)
        #expect(outcome.succeededVideoIds.isEmpty)
        #expect(outcome.failures.count == 1)
        #expect(addCalls == 0)
    }

    @Test("account clone propagates a creation throw as a single failure with no adds")
    func accountCloneCreationThrows() async {
        var addCalls = 0
        let outcome = await PlaylistCloner.cloneToAccount(
            title: "Mix",
            videos: [makeVideo(id: "a"), makeVideo(id: "b")],
            videoIds: ["a", "b"],
            createPlaylist: { _, _ in throw APIError.unavailable("nope") },
            addVideo: { _, _ in addCalls += 1 }
        )
        #expect(outcome.playlistId == nil)
        #expect(outcome.failures.first?.message.contains("nope") == true)
        #expect(outcome.totalCount == 2)
        #expect(addCalls == 0)
    }

    @Test("account clone of an empty video list creates nothing")
    func accountCloneEmptyCreatesNothing() async {
        var createCalls = 0
        let outcome = await PlaylistCloner.cloneToAccount(
            title: "Empty",
            videos: [],
            videoIds: [],
            createPlaylist: { _, _ in
                createCalls += 1
                return "PLclone"
            },
            addVideo: { _, _ in }
        )
        #expect(outcome.playlistId == nil)
        #expect(outcome.totalCount == 0)
        #expect(outcome.failures.count == 1)
        #expect(createCalls == 0)
    }

    // MARK: - PlaylistCloner.cloneToLocal

    @Test("guest clone creates one local playlist in clone order (bulk, persisted)")
    func guestCloneCreatesLocalPlaylist() {
        let suite = "library-polish-guest-clone-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PlaylistBookmarksStore(defaults: defaults)

        let created = PlaylistCloner.cloneToLocal(
            title: "Copy of Mix", videoIds: ["b", "a", "b", ""], into: store)

        #expect(created?.title == "Copy of Mix")
        #expect(created?.videoIds == ["b", "a"])
        #expect(store.localPlaylists.count == 1)

        let reloaded = PlaylistBookmarksStore(defaults: defaults)
        #expect(reloaded.localPlaylists.first?.videoIds == ["b", "a"])
    }

    @Test("guest clone with an empty video list creates nothing")
    func guestCloneEmptyCreatesNothing() {
        let suite = "library-polish-guest-empty-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PlaylistBookmarksStore(defaults: defaults)

        let created = PlaylistCloner.cloneToLocal(title: "Copy", videoIds: [], into: store)
        #expect(created == nil)
        #expect(store.localPlaylists.isEmpty)
    }

    @Test("guest clone with a blank title creates nothing (store rejects it)")
    func guestCloneBlankTitleCreatesNothing() {
        let suite = "library-polish-guest-blank-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PlaylistBookmarksStore(defaults: defaults)

        let created = PlaylistCloner.cloneToLocal(title: "  ", videoIds: ["a"], into: store)
        #expect(created == nil)
        #expect(store.localPlaylists.isEmpty)
    }

    // MARK: - PlaylistShufflePlay

    @Test("shuffle-play with equal generator state is deterministic and a permutation")
    func shufflePlayDeterministicPermutation() {
        let ids = ["a", "b", "c", "d", "e", "f", "g", "h"]
        let videos = ids.map { makeVideo(id: $0) }

        let first = PlaylistShufflePlay.shuffled(videos, using: LCG(state: 42)).map(\.id)
        let second = PlaylistShufflePlay.shuffled(videos, using: LCG(state: 42)).map(\.id)

        #expect(first == second)
        #expect(first.count == ids.count)
        #expect(Set(first) == Set(ids))
        // The source array is untouched — shuffle-play must not mutate the playlist.
        #expect(videos.map(\.id) == ids)
    }

    @Test("shuffle-play of empty and single-video lists is unchanged")
    func shufflePlayShortListsUnchanged() {
        #expect(PlaylistShufflePlay.shuffled([], using: LCG(state: 1)).isEmpty)
        let single = [makeVideo(id: "only")]
        #expect(PlaylistShufflePlay.shuffled(single, using: LCG(state: 1)).map(\.id) == ["only"])
    }

    @Test("shuffle-play keeps duplicate video IDs (a real playlist can repeat a video)")
    func shufflePlayKeepsDuplicates() {
        let videos = [makeVideo(id: "a"), makeVideo(id: "a"), makeVideo(id: "b")]
        let shuffled = PlaylistShufflePlay.shuffled(videos, using: LCG(state: 7)).map(\.id)
        #expect(shuffled.count == 3)
        #expect(Set(shuffled) == Set(["a", "b"]))
        #expect(shuffled.filter { $0 == "a" }.count == 2)
    }
}

// MARK: - LCG

/// Minimal deterministic generator proving `PlaylistShufflePlay` injectability
/// (mirrors the fixture in CurrentQueueStoreQueueManagementTests).
private struct LCG: RandomNumberGenerator {
    private var state: UInt64

    init(state: UInt64) {
        self.state = state
    }

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state >> 32
    }
}
