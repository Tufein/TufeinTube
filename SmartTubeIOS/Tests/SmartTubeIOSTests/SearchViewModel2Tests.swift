import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - SearchViewModel Search 2.0 tests

private func makeSearchVideo(_ id: String) -> Video {
    Video(id: id, title: "Video \(id)", channelTitle: "Channel")
}

@MainActor
private func makeSearch2ViewModel(
    api: MockInnerTubeAPI,
    filterStore: SearchFilterStore = SearchFilterStore(suiteName: "test-filter-\(UUID().uuidString)")
) -> SearchViewModel {
    SearchViewModel(
        api: api,
        historyStore: SearchHistoryStore(suiteName: "test-history-\(UUID().uuidString)"),
        filterStore: filterStore
    )
}

@Suite("SearchViewModel 2.0")
@MainActor
struct SearchViewModel2Tests {

    @Test("performSearch uses searchAll and stores videos, channels, playlists and didYouMean")
    func searchStoresAllResultTypes() async {
        let mock = MockInnerTubeAPI()
        mock.searchAllResult = SearchResultsPage(
            videos: [makeSearchVideo("video_0001")],
            channels: [Channel(id: "UCchan1", title: "Channel One")],
            playlists: [PlaylistInfo(id: "PLone", title: "Playlist One", videoCount: 5)],
            nextPageToken: "next-token",
            didYouMean: "swift concurrency"
        )
        let vm = makeSearch2ViewModel(api: mock)
        vm.query = "swift"
        vm.search()
        await vm.waitForSearch()

        #expect(mock.searchAllCallCount == 1)
        #expect(vm.results.map(\.id) == ["video_0001"])
        #expect(vm.channels.map(\.id) == ["UCchan1"])
        #expect(vm.playlists.map(\.id) == ["PLone"])
        #expect(vm.didYouMean == "swift concurrency")
        #expect(vm.hasMore)
    }

    @Test("loadMore appends videos, channels and playlists from the continuation page")
    func loadMoreAppendsAllTypes() async {
        let mock = MockInnerTubeAPI()
        let page1 = SearchResultsPage(
            videos: [makeSearchVideo("video_p1")],
            channels: [Channel(id: "UCchan1", title: "Channel One")],
            playlists: [PlaylistInfo(id: "PLone", title: "Playlist One")],
            nextPageToken: "page-2"
        )
        let page2 = SearchResultsPage(
            videos: [makeSearchVideo("video_p2")],
            channels: [Channel(id: "UCchan2", title: "Channel Two")],
            playlists: [PlaylistInfo(id: "PLtwo", title: "Playlist Two")],
            nextPageToken: nil
        )
        mock.searchAllHandler = { _, token, _ in
            token == nil ? page1 : page2
        }
        let vm = makeSearch2ViewModel(api: mock)
        vm.query = "swift"
        vm.search()
        await vm.waitForSearch()
        #expect(vm.hasMore)

        vm.loadMore()
        await vm.waitForSearch()

        #expect(mock.searchAllCallCount == 2)
        #expect(vm.results.map(\.id) == ["video_p1", "video_p2"])
        #expect(vm.channels.map(\.id) == ["UCchan1", "UCchan2"])
        #expect(vm.playlists.map(\.id) == ["PLone", "PLtwo"])
        #expect(!vm.hasMore)
    }

    @Test("applyDidYouMean replaces the query, searches the correction and clears the banner")
    func applyDidYouMeanSearchesCorrection() async {
        let mock = MockInnerTubeAPI()
        var queries: [String] = []
        mock.searchAllHandler = { query, _, _ in
            queries.append(query)
            if query == "swift" {
                return SearchResultsPage(didYouMean: "swift concurrency")
            }
            return SearchResultsPage(videos: [makeSearchVideo("corrected_0001")])
        }
        let vm = makeSearch2ViewModel(api: mock)
        vm.query = "swift"
        vm.search()
        await vm.waitForSearch()
        #expect(vm.didYouMean == "swift concurrency")
        #expect(vm.results.isEmpty)

        vm.applyDidYouMean()
        await vm.waitForSearch()

        #expect(vm.query == "swift concurrency")
        #expect(vm.didYouMean == nil)
        #expect(vm.results.map(\.id) == ["corrected_0001"])
        #expect(queries == ["swift", "swift concurrency"])
        #expect(mock.searchAllCallCount == 2)
    }

    @Test("applyDidYouMean is a no-op when no correction is available")
    func applyDidYouMeanNoOpWithoutCorrection() async {
        let mock = MockInnerTubeAPI()
        let vm = makeSearch2ViewModel(api: mock)
        vm.query = "swift"
        vm.applyDidYouMean()
        await vm.waitForSearch()

        #expect(vm.query == "swift")
        #expect(mock.searchAllCallCount == 0)
    }

    @Test("Filter selection persists across SearchViewModel instances using the same store")
    func filterPersistsAcrossViewModels() async {
        let suite = "test-filter-persist-\(UUID().uuidString)"
        let mock = MockInnerTubeAPI()
        let vm1 = makeSearch2ViewModel(api: mock, filterStore: SearchFilterStore(suiteName: suite))
        var filter = SearchFilter()
        filter.sortOrder = .viewCount
        filter.uploadDate = .thisWeek
        filter.type = .channel
        filter.duration = .long
        vm1.query = "swift"
        vm1.applyFilter(filter)
        await vm1.waitForSearch()

        let vm2 = makeSearch2ViewModel(api: mock, filterStore: SearchFilterStore(suiteName: suite))
        #expect(vm2.filter == filter)
        #expect(vm2.filter.encodedParams() == filter.encodedParams())
    }

    @Test("Default filter resets the persisted selection")
    func defaultFilterClearsPersistence() {
        let suite = "test-filter-reset-\(UUID().uuidString)"
        let store = SearchFilterStore(suiteName: suite)
        var filter = SearchFilter()
        filter.type = .playlist
        store.save(filter)
        #expect(SearchFilterStore(suiteName: suite).load() == filter)

        store.save(.default)
        #expect(SearchFilterStore(suiteName: suite).load() == .default)
    }

    @Test("search() records the submitted query in history by default")
    func searchRecordsHistoryByDefault() async {
        let mock = MockInnerTubeAPI()
        mock.searchAllResult = SearchResultsPage(
            videos: [makeSearchVideo("video_0001")],
            channels: [],
            playlists: [],
            nextPageToken: nil,
            didYouMean: nil
        )
        let vm = makeSearch2ViewModel(api: mock)
        vm.query = "swift concurrency"
        vm.search()
        await vm.waitForSearch()
        #expect(vm.history.map(\.query) == ["swift concurrency"])
    }

    @Test("search(recordInHistory: false) runs the search without recording (Incognito)")
    func searchWithoutRecordingSkipsHistory() async {
        let mock = MockInnerTubeAPI()
        mock.searchAllResult = SearchResultsPage(
            videos: [makeSearchVideo("video_0001")],
            channels: [],
            playlists: [],
            nextPageToken: nil,
            didYouMean: nil
        )
        let vm = makeSearch2ViewModel(api: mock)
        vm.query = "incognito query"
        vm.search(recordInHistory: false)
        await vm.waitForSearch()
        #expect(vm.history.isEmpty)
    }

    @Test("SearchFilter survives Codable round-trip")
    func filterCodableRoundTrip() throws {
        var filter = SearchFilter()
        filter.sortOrder = .uploadDate
        filter.uploadDate = .today
        filter.type = .playlist
        filter.duration = .medium

        let data = try JSONEncoder().encode(filter)
        let decoded = try JSONDecoder().decode(SearchFilter.self, from: data)
        #expect(decoded == filter)
    }
}
