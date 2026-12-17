import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - Helpers

private struct TestFailure: Error {}

@MainActor
private func waitForCondition(
    timeout: TimeInterval = 5,
    _ condition: @MainActor () -> Bool
) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline {
        await Task.yield()
    }
}

private func makeVideo(
    _ id: String,
    channelId: String? = "ch1",
    channelTitle: String = "Channel",
    isShort: Bool = false
) -> Video {
    Video(id: id, title: "Video \(id)", channelTitle: channelTitle, channelId: channelId, isShort: isShort)
}

private func makeIsolatedDefaults() -> (suiteName: String, defaults: UserDefaults) {
    let suiteName = "hidden-video-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName) ?? .standard
    return (suiteName, defaults)
}

// MARK: - HiddenVideoStore

@Suite("HiddenVideoStore persistence")
@MainActor
struct HiddenVideoStoreTests {

    @Test("hide persists across a reloaded store and filter keeps visible videos in order")
    func hidePersistsAndFilters() throws {
        let (suiteName, defaults) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = HiddenVideoStore(defaults: defaults)
        #expect(store.videoIDs.isEmpty)

        store.hide("")
        #expect(store.videoIDs.isEmpty)

        store.hide("hidden1")
        store.hide("hidden2")
        store.hide("hidden1")
        #expect(store.contains("hidden1"))
        #expect(store.contains("hidden2"))
        #expect(store.videoIDs.count == 2)

        let videos = [
            makeVideo("hidden1"), makeVideo("visible1"), makeVideo("hidden2"), makeVideo("visible2"),
        ]
        #expect(store.filter(videos).map(\.id) == ["visible1", "visible2"])

        let reloaded = HiddenVideoStore(defaults: defaults)
        #expect(reloaded.contains("hidden1"))
        #expect(reloaded.contains("hidden2"))

        reloaded.unhide("hidden1")
        #expect(!reloaded.contains("hidden1"))
        #expect(HiddenVideoStore(defaults: defaults).contains("hidden2"))

        reloaded.clear()
        #expect(HiddenVideoStore(defaults: defaults).videoIDs.isEmpty)
    }

    @Test("suiteName convenience initializer reads and writes the isolated suite")
    func suiteNameInitializer() {
        let suiteName = "hidden-video-suite-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }

        let store = HiddenVideoStore(suiteName: suiteName)
        store.hide("v1")
        #expect(HiddenVideoStore(suiteName: suiteName).contains("v1"))
    }
}

// MARK: - HomeViewModel feed feedback/error states

@Suite("HomeViewModel parity: hidden videos and error states")
@MainActor
struct HomeParityTests {

    private func makeVM(
        mock: MockInnerTubeAPI,
        store: HiddenVideoStore,
        center: NotificationCenter
    ) -> HomeViewModel {
        HomeViewModel(api: mock, hiddenVideoStore: store, notificationCenter: center)
    }

    @Test("load filters persisted hidden IDs from sections, merged feed and Shorts")
    func filtersHiddenVideosOnLoad() async throws {
        let (suiteName, defaults) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = HiddenVideoStore(defaults: defaults)
        store.hide("hidden1")
        store.hide("hiddenShort")

        let mock = MockInnerTubeAPI()
        mock.homeRowsResult = [
            VideoGroup(
                title: "Rec",
                videos: [
                    makeVideo("hidden1"), makeVideo("visible1"), makeVideo("hiddenShort", isShort: true),
                    makeVideo("visibleShort", isShort: true),
                ])
        ]
        mock.subscriptionsResult = VideoGroup(
            title: "Subs", videos: [makeVideo("hidden1"), makeVideo("sub1")])
        mock.shortsResult = VideoGroup(
            title: "Shorts", videos: [makeVideo("hiddenShort", isShort: true), makeVideo("sh1", isShort: true)])

        let center = NotificationCenter()
        let vm = makeVM(mock: mock, store: store, center: center)
        defer { vm.cancel() }
        vm.load()
        await waitForCondition { !vm.isRefreshing && !vm.mergedVideos.isEmpty }

        let allMerged = vm.mergedVideos.map(\.id)
        #expect(!allMerged.contains("hidden1"))
        #expect(!allMerged.contains("hiddenShort"))
        #expect(allMerged.contains("visible1"))
        #expect(allMerged.contains("sub1"))

        let sectionVideos = vm.sections.flatMap(\.videos).map(\.id)
        #expect(!sectionVideos.contains("hidden1"))
        #expect(!sectionVideos.contains("hiddenShort"))

        let shorts = vm.homeShortsVideos.map(\.id)
        #expect(!shorts.contains("hiddenShort"))
        #expect(shorts.contains("sh1"))
        #expect(shorts.contains("visibleShort"))
    }

    @Test("hide notifications remove videos immediately from regular and Shorts rows")
    func hideNotificationRemovesImmediately() async throws {
        let (suiteName, defaults) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = HiddenVideoStore(defaults: defaults)
        let mock = MockInnerTubeAPI()
        mock.homeRowsResult = [
            VideoGroup(
                title: "Rec",
                videos: [makeVideo("v1"), makeVideo("s1", isShort: true)])
        ]
        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [])

        let center = NotificationCenter()
        let vm = makeVM(mock: mock, store: store, center: center)
        defer { vm.cancel() }
        vm.load()
        await waitForCondition { !vm.isRefreshing && vm.mergedVideos.count == 2 }

        center.post(name: .hideVideoFromFeed, object: nil, userInfo: ["videoId": "v1"])
        await waitForCondition { !vm.mergedVideos.contains { $0.id == "v1" } }
        #expect(!vm.mergedVideos.contains { $0.id == "v1" })
        #expect(vm.homeRegularVideos.contains { $0.id == "s1" } == false)
        #expect(vm.homeShortsVideos.contains { $0.id == "s1" })

        center.post(name: .hideVideoFromFeed, object: nil, userInfo: ["videoId": "s1"])
        await waitForCondition { !vm.homeShortsVideos.contains { $0.id == "s1" } }
        #expect(!vm.homeShortsVideos.contains { $0.id == "s1" })
    }

    @Test("initial fetch failure sets error and keeps feed empty for the explicit error state")
    func initialFailureSetsError() async throws {
        let (suiteName, defaults) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = HiddenVideoStore(defaults: defaults)
        let mock = MockInnerTubeAPI()
        mock.errorToThrow = TestFailure()
        let vm = makeVM(mock: mock, store: store, center: NotificationCenter())
        defer { vm.cancel() }

        vm.load()
        await waitForCondition { !vm.isRefreshing && vm.error != nil }

        #expect(vm.error != nil)
        #expect(vm.mergedVideos.isEmpty)
        #expect(vm.sections.allSatisfy { $0.videos.isEmpty })
        #expect(vm.sections.allSatisfy { !$0.isLoading })
    }

    @Test("empty successful fetch leaves error nil so view shows the explicit empty state")
    func emptySuccessHasNoError() async throws {
        let (suiteName, defaults) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = HiddenVideoStore(defaults: defaults)
        let mock = MockInnerTubeAPI()
        mock.homeRowsResult = []
        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [])
        let vm = makeVM(mock: mock, store: store, center: NotificationCenter())
        defer { vm.cancel() }

        vm.load()
        await waitForCondition { !vm.isRefreshing && !vm.isLoadingAny }

        #expect(vm.error == nil)
        #expect(vm.mergedVideos.isEmpty)
        #expect(vm.shortsVideos.isEmpty)
    }

    @Test("refresh failure preserves the last successful videos and raises a refresh error")
    func refreshFailurePreservesVideos() async throws {
        let (suiteName, defaults) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = HiddenVideoStore(defaults: defaults)
        let mock = MockInnerTubeAPI()
        mock.homeRowsResult = [VideoGroup(title: "Rec", videos: [makeVideo("keep1"), makeVideo("keep2")])]
        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [makeVideo("subKeep")])
        let vm = makeVM(mock: mock, store: store, center: NotificationCenter())
        defer { vm.cancel() }

        vm.load()
        await waitForCondition { !vm.isRefreshing && vm.mergedVideos.count == 3 }
        let originalMerged = vm.mergedVideos.map(\.id)
        let originalHome = vm.sections.first { $0.section.type == .home }?.videos.map(\.id) ?? []
        let originalLoadedAt = vm.loadedAt
        #expect(originalLoadedAt != nil)

        mock.errorToThrow = TestFailure()
        vm.load()
        await waitForCondition { !vm.isRefreshing && vm.error != nil }

        #expect(vm.error != nil)
        #expect(vm.mergedVideos.map(\.id) == originalMerged)
        #expect(vm.sections.first { $0.section.type == .home }?.videos.map(\.id) == originalHome)
        #expect(vm.loadedAt == originalLoadedAt)
    }
}

// MARK: - BrowseViewModel hidden filtering

@Suite("BrowseViewModel hidden videos")
@MainActor
struct BrowseViewModelHiddenParityTests {

    @Test("subscriptions feed filters persisted hidden video IDs on load")
    func subscriptionsFilterHiddenVideos() async throws {
        let (suiteName, defaults) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = HiddenVideoStore(defaults: defaults)
        store.hide("hiddenSub")

        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(
            title: "Subs",
            videos: [makeVideo("hiddenSub"), makeVideo("visibleSub1"), makeVideo("visibleSub2")]
        )
        let section = BrowseSection(id: "subscriptions", title: "Subscriptions", type: .subscriptions)
        let vm = BrowseViewModel(
            api: mock,
            initialSection: section,
            localHistory: LocalWatchHistoryStore(
                defaults: UserDefaults(suiteName: "hist-\(UUID().uuidString)") ?? .standard),
            notificationCenter: NotificationCenter(),
            hiddenVideoStore: store
        )

        await vm.updateAuthToken("fake-token")
        await waitForCondition { !vm.isLoading && vm.loadedAt != nil }

        let ids = vm.videoGroups.flatMap(\.videos).map(\.id)
        #expect(!ids.contains("hiddenSub"))
        #expect(ids.contains("visibleSub1"))
        #expect(ids.contains("visibleSub2"))
    }

    @Test("filters hidden IDs in subscription sections after token refresh")
    func hiddenFilterDropsAllHiddenGroup() async throws {
        let (suiteName, defaults) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = HiddenVideoStore(defaults: defaults)
        store.hide("onlySub")

        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [makeVideo("onlySub")])
        let section = BrowseSection(id: "subscriptions", title: "Subscriptions", type: .subscriptions)
        let vm = BrowseViewModel(
            api: mock,
            initialSection: section,
            localHistory: LocalWatchHistoryStore(
                defaults: UserDefaults(suiteName: "hist-\(UUID().uuidString)") ?? .standard),
            notificationCenter: NotificationCenter(),
            hiddenVideoStore: store
        )
        await vm.updateAuthToken("fake-token")
        await waitForCondition { !vm.isLoading && vm.loadedAt != nil }

        #expect(vm.videoGroups.flatMap(\.videos).map(\.id).isEmpty)
    }
}
