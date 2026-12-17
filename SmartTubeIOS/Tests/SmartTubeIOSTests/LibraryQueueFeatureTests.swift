import Foundation
import Testing

@testable import SmartTubeIOSCore

#if !os(tvOS)
@testable import SmartTubeIOS
#endif

// MARK: - LocalWatchHistoryStore remove/notification tests

@MainActor
@Suite("LocalWatchHistoryStore remove/clear notifications")
struct LocalWatchHistoryStoreRemovalTests {
    private struct Fixture {
        let store: LocalWatchHistoryStore
        let defaults: UserDefaults
        let suite: String
    }

    private func makeStore() -> Fixture {
        let suite = "LocalWatchHistoryRemoveTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        return Fixture(store: LocalWatchHistoryStore(defaults: defaults), defaults: defaults, suite: suite)
    }

    @Test("remove(videoId:) removes one entry, persists, and posts a notification")
    func removeOne() {
        let fixture = makeStore()
        let store = fixture.store
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
        store.record(Video(id: "a", title: "A", channelTitle: "Ch"))
        store.record(Video(id: "b", title: "B", channelTitle: "Ch"))

        final class Box: @unchecked Sendable { var notes: [Notification] = [] }
        let box = Box()
        let token = NotificationCenter.default.addObserver(
            forName: .localWatchHistoryDidChange, object: store, queue: nil
        ) { box.notes.append($0) }
        defer { NotificationCenter.default.removeObserver(token) }

        #expect(store.remove(videoId: "a") == true)
        #expect(store.remove(videoId: "missing") == false)
        #expect(store.videos.map(\.id) == ["b"])
        #expect(LocalWatchHistoryStore(defaults: fixture.defaults).videos.map(\.id) == ["b"])
        #expect(box.notes.count == 1)
        #expect(box.notes.first?.userInfo?["action"] as? String == "remove")
        #expect(box.notes.first?.userInfo?["videoId"] as? String == "a")
    }

    @Test("record and clear post notifications too")
    func recordAndClearPost() {
        let fixture = makeStore()
        let store = fixture.store
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
        final class Box: @unchecked Sendable { var actions: [String] = [] }
        let box = Box()
        let token = NotificationCenter.default.addObserver(
            forName: .localWatchHistoryDidChange, object: store, queue: nil
        ) { note in
            if let action = note.userInfo?["action"] as? String { box.actions.append(action) }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        store.record(Video(id: "a", title: "A", channelTitle: "Ch"))
        store.clear()
        #expect(box.actions == ["record", "clear"])
    }

    @Test("recording a placeholder Short preserves richer existing metadata")
    func placeholderPreservesMetadata() {
        let fixture = makeStore()
        let store = fixture.store
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
        store.record(Video(id: "s1", title: "Real title", channelTitle: "Real channel", isShort: true))
        store.record(Video(id: "s1", title: "", channelTitle: "", isShort: true))
        #expect(store.videos.count == 1)
        #expect(store.videos.first?.title == "Real title")
        #expect(store.videos.first?.channelTitle == "Real channel")
        #expect(store.videos.first?.isShort == true)
    }
}

// MARK: - VideoStateStore recent / inProgress / clearAll tests

@Suite("VideoStateStore recent/inProgress/clearAll")
struct VideoStateStoreLibraryTests {
    private func makeStore() -> (VideoStateStore, String) {
        let suite = "VideoStateStoreLibraryTests-\(UUID().uuidString)"
        return (VideoStateStore(suiteName: suite), suite)
    }

    private func state(position: TimeInterval, fraction: Double, timestamp: Date) -> VideoStateStore.State {
        var entry = VideoStateStore.State(position: position, watchedFraction: fraction)
        entry.timestamp = timestamp
        return entry
    }

    @Test("recent returns entries newest-first and respects limit")
    func recentSortedAndLimited() async {
        let (store, suite) = makeStore()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let t1 = Date(timeIntervalSince1970: 100)
        let t2 = Date(timeIntervalSince1970: 200)
        let t3 = Date(timeIntervalSince1970: 300)
        await store.decodeValue([
            "a": state(position: 30, fraction: 0.3, timestamp: t1),
            "b": state(position: 60, fraction: 0.6, timestamp: t2),
            "c": state(position: 90, fraction: 0.9, timestamp: t3),
        ])
        let recentTwo = await store.recent(limit: 2).map(\.videoId)
        let recentZero = await store.recent(limit: 0)
        let recentAll = await store.recent(limit: 10).map(\.videoId)
        #expect(recentTwo == ["c", "b"])
        #expect(recentZero.isEmpty)
        #expect(recentAll == ["c", "b", "a"])
    }

    @Test("inProgress excludes near-start and near-end entries")
    func inProgressFilters() async {
        let (store, suite) = makeStore()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let baseDate = Date(timeIntervalSince1970: 100)
        await store.decodeValue([
            "tooEarly": state(position: 0.5, fraction: 0.005, timestamp: baseDate),
            "good": state(position: 45, fraction: 0.45, timestamp: baseDate.addingTimeInterval(2)),
            "nearEnd": state(position: 96, fraction: 0.96, timestamp: baseDate.addingTimeInterval(3)),
            "zeroFraction": state(position: 30, fraction: 0, timestamp: baseDate.addingTimeInterval(4)),
        ])
        let inProgress = await store.inProgress(limit: 10).map(\.videoId)
        #expect(inProgress == ["good"])
    }

    @Test("clearAll removes all positions and persists empty state")
    func clearAll() async {
        let (store, suite) = makeStore()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        await store.save(videoId: "a", position: 30, duration: 100)
        let saved = await store.state(for: "a")
        #expect(saved != nil)
        await store.clearAll()
        let cleared = await store.state(for: "a")
        #expect(cleared == nil)
        let reloaded = VideoStateStore(suiteName: suite)
        let reloadedState = await reloaded.state(for: "a")
        #expect(reloadedState == nil)
    }
}

// MARK: - ContinueWatchingBuilder tests

@Suite("ContinueWatchingBuilder")
struct ContinueWatchingBuilderTests {
    private func entry(_ id: String, at date: TimeInterval) -> LocalWatchHistoryEntry {
        LocalWatchHistoryEntry(
            video: Video(id: id, title: "Title \(id)", channelTitle: "Ch"),
            watchedAt: Date(timeIntervalSince1970: date))
    }

    private func progress(_ id: String, position: TimeInterval, fraction: Double) -> VideoStateStore.ProgressEntry {
        VideoStateStore.ProgressEntry(
            videoId: id, position: position, watchedFraction: fraction,
            timestamp: Date(timeIntervalSince1970: 1))
    }

    @Test("joins history entries with saved progress, preserving history order")
    func joinsAndFilters() {
        let entries = [
            entry("a", at: 30), entry("b", at: 20), entry("c", at: 10),
        ]
        let states = [
            progress("b", position: 40, fraction: 0.4),
            progress("a", position: 20, fraction: 0.2),
            progress("c", position: 99, fraction: 0.99),
        ]
        let items = ContinueWatchingBuilder.build(entries: entries, states: states)
        #expect(items.map(\.video.id) == ["a", "b"])
        #expect(items.first?.position == 20)
        #expect(items.first?.watchedAt == Date(timeIntervalSince1970: 30))
    }

    @Test("entries without progress and positions at/below 1s are excluded")
    func excludesMissingAndTooEarly() {
        let entries = [entry("a", at: 30), entry("b", at: 20), entry("c", at: 10)]
        let states = [
            progress("a", position: 1, fraction: 0.01),
            progress("b", position: 1.5, fraction: 0.02),
        ]
        let items = ContinueWatchingBuilder.build(entries: entries, states: states)
        #expect(items.map(\.video.id) == ["b"])
    }

    @Test("caps at 10 items by default")
    func capsAtTen() {
        let entries = (0..<15).map { entry("v\($0)", at: Double(100 - $0)) }
        let states = (0..<15).map { progress("v\($0)", position: 30, fraction: 0.3) }
        let items = ContinueWatchingBuilder.build(entries: entries, states: states)
        #expect(items.count == ContinueWatchingBuilder.maxItems)
        #expect(items.map(\.video.id) == (0..<10).map { "v\($0)" })
        #expect(ContinueWatchingBuilder.build(entries: entries, states: states, limit: 3).count == 3)
    }
}

// MARK: - QueuePlaybackPolicy / AutoplayPlanner tests

@Suite("QueuePlaybackPolicy / AutoplayPlanner")
struct QueuePlaybackPolicyTests {

    @Test("loopEnabled replays current video before queue/autoplay")
    func loopTakesPriority() {
        let decision = QueuePlaybackPolicy().playbackEndDecision(
            context: PlaybackEndContext(
                isQueueContext: true, currentQueueIndex: 0, queueCount: 3,
                loopEnabled: true, queueRepeatMode: .off, queueShuffleEnabled: false,
                autoplayEnabled: true, shuffleEnabled: true, relatedCount: 5))
        #expect(decision == .replayCurrent)
    }

    @Test("queue repeat one replays current at end; manual next advances")
    func repeatOne() {
        let policy = QueuePlaybackPolicy()
        let auto = policy.nextQueueDecision(
            currentIndex: 1, itemCount: 3, repeatMode: .one, shuffleEnabled: false)
        #expect(auto == .replayCurrent)
        let manual = policy.nextQueueDecision(
            currentIndex: 1, itemCount: 3, repeatMode: .one, shuffleEnabled: false,
            includeRepeatOne: false)
        #expect(manual == .playQueueItem(index: 2))
    }

    @Test("queue repeat all wraps to first; repeat off exhausts")
    func repeatAllAndOff() {
        let policy = QueuePlaybackPolicy()
        #expect(
            policy.nextQueueDecision(
                currentIndex: 2, itemCount: 3, repeatMode: .all, shuffleEnabled: false)
                == .playQueueItem(index: 0))
        #expect(
            policy.nextQueueDecision(
                currentIndex: 2, itemCount: 3, repeatMode: .off, shuffleEnabled: false)
                == .queueExhausted)
        #expect(
            policy.nextQueueDecision(
                currentIndex: 0, itemCount: 1, repeatMode: .all, shuffleEnabled: false)
                == .replayCurrent)
    }

    @Test("queue shuffle picks from remaining items and honors repeat all")
    func queueShuffle() {
        let policy = QueuePlaybackPolicy()
        // remaining after index 0 in a 4-item queue: indices 1, 2, 3; pick 1 -> index 2
        let off = policy.nextQueueDecision(
            currentIndex: 0, itemCount: 4, repeatMode: .off, shuffleEnabled: true,
            randomIndex: { _ in 1 })
        #expect(off == .playQueueItem(index: 2))
        // at the last item with repeat off -> exhausted
        let exhausted = policy.nextQueueDecision(
            currentIndex: 3, itemCount: 4, repeatMode: .off, shuffleEnabled: true,
            randomIndex: { _ in 0 })
        #expect(exhausted == .queueExhausted)
        // repeat all + shuffle can pick earlier items (excluding current)
        let all = policy.nextQueueDecision(
            currentIndex: 2, itemCount: 4, repeatMode: .all, shuffleEnabled: true,
            randomIndex: { _ in 0 })
        #expect(all == .playQueueItem(index: 0))
    }

    @Test("autoplay disabled ends; shuffle picks random related when enabled")
    func autoplayGating() {
        let planner = AutoplayPlanner()
        #expect(
            planner.nextSuggestionIndex(count: 3, autoplayEnabled: false, shuffleEnabled: true) == nil)
        #expect(
            planner.nextSuggestionIndex(count: 3, autoplayEnabled: true, shuffleEnabled: false) == 0)
        #expect(
            planner.nextSuggestionIndex(
                count: 3, autoplayEnabled: true, shuffleEnabled: true, randomIndex: { _ in 2 }) == 2)
        #expect(planner.manualSuggestionIndex(count: 0) == nil)
        #expect(planner.manualSuggestionIndex(count: 3) == 0)
    }

    @Test("queue exhaustion clears queue and autoplays fallback; ends when no suggestions")
    func exhaustionDecisions() {
        let policy = QueuePlaybackPolicy()
        let fallback = policy.playbackEndDecision(
            context: PlaybackEndContext(
                isQueueContext: true, currentQueueIndex: 1, queueCount: 2,
                loopEnabled: false, queueRepeatMode: .off, queueShuffleEnabled: false,
                autoplayEnabled: true, shuffleEnabled: false, relatedCount: 2))
        #expect(fallback == .clearQueueAndAutoplay(index: 0))

        let end = policy.playbackEndDecision(
            context: PlaybackEndContext(
                isQueueContext: true, currentQueueIndex: 1, queueCount: 2,
                loopEnabled: false, queueRepeatMode: .off, queueShuffleEnabled: false,
                autoplayEnabled: false, shuffleEnabled: false, relatedCount: 2))
        #expect(end == .clearQueueAndEnd)

        let nonQueue = policy.playbackEndDecision(
            context: PlaybackEndContext(
                isQueueContext: false, currentQueueIndex: nil, queueCount: 0,
                loopEnabled: false, queueRepeatMode: .off, queueShuffleEnabled: false,
                autoplayEnabled: true, shuffleEnabled: true, relatedCount: 2),
            randomIndex: { _ in 1 })
        #expect(nonQueue == .autoplaySuggestion(index: 1))
    }
}

// MARK: - PlaylistDraftBuilder tests

@Suite("PlaylistDraftBuilder")
struct PlaylistDraftBuilderTests {
    @Test("dedupes video ids preserving first-seen order and drops empties")
    func dedupeIds() {
        #expect(
            PlaylistDraftBuilder.deduplicatedVideoIds(["b", "a", "b", "", "c", "a"]) == ["b", "a", "c"])
        let videos = [
            Video(id: "x", title: "X", channelTitle: ""),
            Video(id: "y", title: "Y", channelTitle: ""),
            Video(id: "x", title: "X2", channelTitle: ""),
        ]
        #expect(PlaylistDraftBuilder.deduplicatedVideoIds(from: videos) == ["x", "y"])
    }
}

// MARK: - API request-shape tests (URLProtocol)

private class StubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responses: [String: (statusCode: Int, body: Data)] = [:]
    nonisolated(unsafe) static var capturedBodies: [String: [Data]] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let requestURL = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let url = requestURL.absoluteString
        for key in Self.responses.keys where url.contains(key) {
            if let body = request.httpBodyOrAccumulated() {
                Self.capturedBodies[key, default: []].append(body)
            }
        }
        let match = Self.responses.filter { url.contains($0.key) }.max(by: { $0.key.count < $1.key.count })
        let (statusCode, body) = match.map { ($0.value.statusCode, $0.value.body) } ?? (200, Data("{}".utf8))
        guard
            let httpResponse = HTTPURLResponse(
                url: requestURL, statusCode: statusCode, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

extension URLRequest {
    fileprivate func httpBodyOrAccumulated() -> Data? {
        if let body = httpBody { return body }
        guard let stream = httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read > 0 { data.append(buffer, count: read) } else { break }
        }
        return data
    }
}

@Suite("Playlist API shapes — multi-add, create, LL injection", .serialized)
struct PlaylistAPIRequestTests {
    private func makeAPI() -> InnerTubeAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        return InnerTubeAPI(authToken: "fake-token", session: session)
    }

    private func bodies(_ key: String) -> [[String: Any]] {
        (StubURLProtocol.capturedBodies[key] ?? []).compactMap {
            try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
        }
    }

    @Test("addToPlaylist(videoIds:) sends one browse/edit_playlist with multiple ACTION_ADD_VIDEO actions")
    func multiAddShape() async throws {
        StubURLProtocol.responses = ["browse/edit_playlist": (200, Data("{}".utf8))]
        StubURLProtocol.capturedBodies = [:]
        let api = makeAPI()
        try await api.addToPlaylist(playlistId: "PLmulti", videoIds: ["v1", "v2", "v1", "v3"])

        let requests = bodies("browse/edit_playlist")
        #expect(requests.count == 1)
        let body = try #require(requests.first)
        #expect(body["playlistId"] as? String == "PLmulti")
        let actions = try #require(body["actions"] as? [[String: Any]])
        #expect(actions.count == 3)
        #expect(actions.compactMap { $0["addedVideoId"] as? String } == ["v1", "v2", "v3"])
        #expect(actions.allSatisfy { $0["action"] as? String == "ACTION_ADD_VIDEO" })
    }

    @Test("addToPlaylist(videoIds:) with empty list sends no request")
    func multiAddEmptyNoOp() async throws {
        StubURLProtocol.responses = ["browse/edit_playlist": (200, Data("{}".utf8))]
        StubURLProtocol.capturedBodies = [:]
        let api = makeAPI()
        try await api.addToPlaylist(playlistId: "PLmulti", videoIds: [])
        #expect((StubURLProtocol.capturedBodies["browse/edit_playlist"] ?? []).isEmpty)
    }

    @Test("createPlaylist sends title, privacyStatus, and videoIds")
    func createPlaylistShape() async throws {
        StubURLProtocol.responses = [
            "playlist/create": (200, Data(#"{"playlistId":"PLcreated"}"#.utf8))
        ]
        StubURLProtocol.capturedBodies = [:]
        let api = makeAPI()
        let id = try await api.createPlaylist(title: "  Queue Save  ", videoIds: ["a", "b"])
        #expect(id == "PLcreated")
        let body = try #require(bodies("playlist/create").first)
        #expect(body["title"] as? String == "Queue Save")
        #expect(body["privacyStatus"] as? String == "PRIVATE")
        #expect(body["videoIds"] as? [String] == ["a", "b"])
    }

    @Test("fetchUserPlaylists prepends both Watch Later and Liked videos when missing")
    func fetchUserPlaylistsInjectsLL() async throws {
        StubURLProtocol.responses = ["browse": (200, Data("{}".utf8))]
        StubURLProtocol.capturedBodies = [:]
        let api = makeAPI()
        let playlists = try await api.fetchUserPlaylists()
        #expect(playlists.map(\.id) == ["WL", "LL"])
        #expect(playlists.first { $0.id == "LL" }?.title == "Liked videos")
        let body = try #require(bodies("browse").first)
        #expect(body["browseId"] as? String == "FElibrary")
    }
}

// MARK: - BrowseViewModel library tests

private func makeTestDefaults(_ prefix: String) -> UserDefaults {
    UserDefaults(suiteName: "\(prefix)-\(UUID().uuidString)") ?? .standard
}

@MainActor
private func waitUntil(_ timeoutIterations: Int = 300, _ condition: @MainActor () -> Bool) async {
    for _ in 0..<timeoutIterations {
        if condition() { return }
        await Task.yield()
    }
}

#if !os(tvOS)
@MainActor
@Suite("Shorts watch-history transition")
struct ShortsWatchHistoryTransitionTests {
    @Test("transitionWatchHistory records the Short in LocalWatchHistoryStore")
    func transitionRecordsLocalHistory() {
        let videoId = "short-\(UUID().uuidString)"
        defer {
            LocalWatchHistoryStore.shared.remove(videoId: videoId)
            Task { await VideoStateStore.shared.clear(videoId: videoId) }
        }
        let vm = ShortsEmbedPlayerViewModel(api: InnerTubeAPI())
        var settings = AppSettings()
        settings.historyState = .enabled
        vm.updateSettings(settings)
        vm.transitionWatchHistory(to: videoId)

        let entry = LocalWatchHistoryStore.shared.entries.first { $0.video.id == videoId }
        #expect(entry != nil)
        #expect(entry?.video.isShort == true)
    }

    @Test("transitionWatchHistory records real Short metadata for local history")
    func transitionRecordsRealMetadata() {
        let suite = "ShortsHistoryMetadata-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Unable to create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }
        let local = LocalWatchHistoryStore(defaults: defaults)
        let mute = ShortsMutePreferenceStore(defaults: defaults)
        let vm = ShortsEmbedPlayerViewModel(api: InnerTubeAPI(), mutePreferenceStore: mute, historyStore: local)
        var settings = AppSettings()
        settings.historyState = .enabled
        vm.updateSettings(settings)
        let video = Video(
            id: "short-real-1", title: "Actual Short Title", channelTitle: "Actual Channel",
            channelId: "UC-actual", thumbnailURL: URL(string: "https://i.ytimg.com/vi/short-real-1/hq.jpg"),
            isShort: true)
        vm.transitionWatchHistory(to: video.id, videoMetadata: video)

        let entry = local.entries.first { $0.video.id == video.id }
        #expect(entry?.video.title == "Actual Short Title")
        #expect(entry?.video.channelTitle == "Actual Channel")
        #expect(entry?.video.channelId == "UC-actual")
        #expect(entry?.video.thumbnailURL?.absoluteString == "https://i.ytimg.com/vi/short-real-1/hq.jpg")
        #expect(entry?.video.isShort == true)
    }
}
#endif

@MainActor
@Suite("BrowseViewModel library 2.0")
struct BrowseViewModelLibraryTests {

    @Test("Watch Later pagination passes the continuation token and stamps playlistId")
    func watchLaterPagination() async {
        let mock = MockInnerTubeAPI()
        let first = Video(id: "wl_first", title: "First", channelTitle: "Ch")
        let second = Video(id: "wl_second", title: "Second", channelTitle: "Ch")
        mock.playlistVideosResult = VideoGroup(
            title: "Watch Later", videos: [first], nextPageToken: "wl-page-2")
        let section = BrowseSection(id: "watchLater", title: "Watch Later", type: .watchLater)
        let local = LocalWatchHistoryStore(defaults: makeTestDefaults("wl-local"))
        let membership = WatchLaterMembershipStore(defaults: makeTestDefaults("wl-mem"))
        let vm = BrowseViewModel(
            api: mock, initialSection: section, localHistory: local, watchLaterMembership: membership)
        await vm.updateAuthToken("fake-token")
        await waitUntil { vm.videoGroups.first?.videos.first?.id == "wl_first" }

        mock.playlistVideosResult = VideoGroup(title: "Watch Later", videos: [second])
        vm.loadMoreIfNeeded(lastVideo: first)
        await waitUntil { vm.videoGroups.first?.videos.count == 2 }

        #expect(mock.calls.contains { $0.method == "fetchPlaylistVideos" && $0.args == ["WL", "wl-page-2"] })
        #expect(vm.videoGroups.first?.videos.map(\.id) == ["wl_first", "wl_second"])
        #expect(vm.videoGroups.first?.videos.last?.playlistId == "WL")
    }

    @Test("removeHistoryItem and clearHistory update local store and visible list")
    func historyRemoveAndClear() async {
        let mock = MockInnerTubeAPI()
        let localVideo = Video(id: "local_hist", title: "Local", channelTitle: "Ch")
        let remoteVideo = Video(id: "remote_hist", title: "Remote", channelTitle: "Ch")
        mock.historyResult = VideoGroup(title: "History", videos: [remoteVideo, localVideo])
        let local = LocalWatchHistoryStore(defaults: makeTestDefaults("hist"))
        local.record(localVideo)
        let section = BrowseSection(id: "history", title: "History", type: .history)
        let vm = BrowseViewModel(api: mock, initialSection: section, localHistory: local)
        vm.loadContent(for: section, refresh: true, source: "test")
        await waitUntil { vm.videoGroups.first?.videos.count == 2 }

        vm.removeHistoryItem(videoId: "local_hist")
        #expect(!local.videos.contains { $0.id == "local_hist" })
        #expect(!(vm.videoGroups.first?.videos.contains { $0.id == "local_hist" } ?? true))

        vm.clearHistory()
        #expect(local.videos.isEmpty)
        #expect(vm.videoGroups.isEmpty)
    }
}
