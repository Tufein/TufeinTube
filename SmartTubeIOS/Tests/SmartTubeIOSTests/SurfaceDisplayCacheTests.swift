import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - SurfaceDisplayCacheTests (W5 surfaces-browse)
//
// Cache invalidation/parity for the view-model display lists that replaced
// per-body flatten/filter work in BrowseView/HomeView/LibraryView:
//   - BrowseViewModel.flattenedVideos / displayVideos
//   - HomeViewModel.homeRegularVideos / homeShortsVideos (partitions) and
//     homeDisplayRegularVideos / homeDisplayShortsVideos (display layer)
//
// Parity target is the exact expression the views used to evaluate per body:
//   Browse:  ContentFilterPolicy.filter(groups.flatMap(\.videos).filter { !hideShorts || !$0.isShort })
//   Home:    filterPolicy.filter(homeRegularVideos.filter { !hideMostRelevant || !$0.isMostRelevant })
//            showsHomeShortsShelf ? filterPolicy.filter(homeShortsVideos) : []
// Tests use MockInnerTubeAPI (ViewModelTests) + isolated defaults + an
// injectable settings box. No network, no fixed sleeps (Task.yield polling).

private func surfaceVideo(
    _ id: String,
    title: String? = nil,
    channelId: String? = "ch1",
    channelTitle: String = "Channel",
    isShort: Bool = false,
    isMostRelevant: Bool = false
) -> Video {
    Video(
        id: id,
        title: title ?? "Video \(id)",
        channelTitle: channelTitle,
        channelId: channelId,
        isShort: isShort,
        isMostRelevant: isMostRelevant)
}

private func makeSurfaceIsolatedDefaults() -> (suiteName: String, defaults: UserDefaults) {
    let suiteName = "surface-cache-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName) ?? .standard
    return (suiteName, defaults)
}

@MainActor
private func waitForSurfaceCondition(
    timeout: TimeInterval = 5,
    _ condition: @MainActor () -> Bool
) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline {
        await Task.yield()
    }
}

/// Mutable settings snapshot fed to view models through their
/// `focusSettingsProvider` injection point (mirrors FeedFocusModeTests).
@MainActor
private final class SurfaceSettingsBox {
    var settings = AppSettings()
}

// MARK: - BrowseViewModel display cache

@Suite("BrowseViewModel display-list cache")
@MainActor
struct BrowseDisplayCacheTests {

    private func makeVM(
        mock: MockInnerTubeAPI,
        box: SurfaceSettingsBox,
        hiddenStore: HiddenVideoStore,
        center: NotificationCenter,
        section: BrowseSection
    ) -> BrowseViewModel {
        BrowseViewModel(
            api: mock,
            initialSection: section,
            localHistory: LocalWatchHistoryStore(
                defaults: UserDefaults(suiteName: "surface-hist-\(UUID().uuidString)") ?? .standard),
            watchLaterMembership: WatchLaterMembershipStore(
                defaults: UserDefaults(suiteName: "surface-wl-\(UUID().uuidString)") ?? .standard),
            notificationCenter: center,
            hiddenVideoStore: hiddenStore,
            focusSettingsProvider: { box.settings })
    }

    private func makeMusicVM(
        mock: MockInnerTubeAPI,
        box: SurfaceSettingsBox,
        hiddenStore: HiddenVideoStore
    ) -> BrowseViewModel {
        makeVM(
            mock: mock, box: box, hiddenStore: hiddenStore, center: NotificationCenter(),
            section: BrowseSection(id: "music", title: "Music", type: .music))
    }

    @Test("load populates flattened/display lists with old filter semantics; reads do not rebuild; token preserved")
    func loadParityAndStableReads() async {
        let box = SurfaceSettingsBox()
        let (suiteName, defaults) = makeSurfaceIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let mock = MockInnerTubeAPI()
        mock.musicResult = VideoGroup(
            title: "Music",
            videos: [surfaceVideo("reg1"), surfaceVideo("short1", isShort: true), surfaceVideo("reg2")],
            nextPageToken: "tokMusic")
        let vm = makeMusicVM(mock: mock, box: box, hiddenStore: HiddenVideoStore(defaults: defaults))

        vm.loadContent(for: vm.currentSection, refresh: true, source: "test")
        await waitForSurfaceCondition { !vm.isLoading && vm.loadedAt != nil }

        // hideShorts defaults off and no content-filter rules -> display == flattened == groups flatMap.
        #expect(vm.flattenedVideos.map(\.id) == ["reg1", "short1", "reg2"])
        #expect(vm.displayVideos.map(\.id) == ["reg1", "short1", "reg2"])
        #expect(vm.flattenedVideos.map(\.id) == vm.videoGroups.flatMap(\.videos).map(\.id))
        #expect(vm.videoGroups.last?.nextPageToken == "tokMusic")

        // Plain reads never rebuild.
        let generation = vm.displayVideosGeneration
        _ = vm.displayVideos
        _ = vm.flattenedVideos
        _ = vm.displayVideos
        #expect(vm.displayVideosGeneration == generation)
    }

    @Test(
        "updateDisplaySettings toggles hideShorts and content filters without mutating groups; unchanged snapshot is a no-op"
    )
    func displaySettingsInvalidation() async {
        let box = SurfaceSettingsBox()
        let (suiteName, defaults) = makeSurfaceIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let mock = MockInnerTubeAPI()
        mock.musicResult = VideoGroup(
            title: "Music",
            videos: [
                surfaceVideo("reg1"),
                surfaceVideo("short1", isShort: true),
                surfaceVideo("spam1", title: "Spam giveaway"),
                surfaceVideo("bad1", channelId: "chBad", channelTitle: "BadChannel"),
            ],
            nextPageToken: "tokMusic")
        let vm = makeMusicVM(mock: mock, box: box, hiddenStore: HiddenVideoStore(defaults: defaults))
        vm.loadContent(for: vm.currentSection, refresh: true, source: "test")
        await waitForSurfaceCondition { !vm.isLoading && vm.loadedAt != nil }
        #expect(vm.displayVideos.count == 4)

        var settings = AppSettings()
        settings.hideShorts = true
        let generationBefore = vm.displayVideosGeneration
        vm.updateDisplaySettings(settings)
        #expect(vm.displayVideosGeneration > generationBefore)
        #expect(vm.displayVideos.map(\.id) == ["reg1", "spam1", "bad1"])
        // Display filtering never mutates the source groups or their token.
        #expect(vm.flattenedVideos.count == 4)
        #expect(vm.videoGroups.flatMap(\.videos).count == 4)
        #expect(vm.videoGroups.last?.nextPageToken == "tokMusic")

        // Same relevant settings again -> no rebuild.
        let generationAfterHide = vm.displayVideosGeneration
        vm.updateDisplaySettings(settings)
        #expect(vm.displayVideosGeneration == generationAfterHide)

        // Content-filter rules (keyword + blocked channel) apply on the next push.
        settings.contentFiltersEnabled = true
        settings.blockedKeywords = ["spam"]
        settings.blockedChannels = ["chBad": "BadChannel"]
        vm.updateDisplaySettings(settings)
        #expect(vm.displayVideos.map(\.id) == ["reg1"])
        #expect(vm.flattenedVideos.count == 4)

        // Turning filters back off restores from the preserved groups, no reload.
        vm.updateDisplaySettings(AppSettings())
        #expect(vm.displayVideos.map(\.id) == ["reg1", "short1", "spam1", "bad1"])
    }

    @Test("removeVideo updates flattened/display lists immediately")
    func removeVideoInvalidates() async {
        let box = SurfaceSettingsBox()
        let (suiteName, defaults) = makeSurfaceIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let mock = MockInnerTubeAPI()
        mock.musicResult = VideoGroup(
            title: "Music", videos: [surfaceVideo("reg1"), surfaceVideo("reg2")])
        let vm = makeMusicVM(mock: mock, box: box, hiddenStore: HiddenVideoStore(defaults: defaults))
        vm.loadContent(for: vm.currentSection, refresh: true, source: "test")
        await waitForSurfaceCondition { !vm.isLoading && vm.loadedAt != nil }

        let generation = vm.displayVideosGeneration
        vm.removeVideo(id: "reg1")
        #expect(vm.displayVideosGeneration > generation)
        #expect(vm.flattenedVideos.map(\.id) == ["reg2"])
        #expect(vm.displayVideos.map(\.id) == ["reg2"])
    }

    @Test("hidden-store filtering at load is reflected in the cached lists")
    func hiddenStoreReflectedAfterLoad() async {
        let box = SurfaceSettingsBox()
        let (suiteName, defaults) = makeSurfaceIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let hiddenStore = HiddenVideoStore(defaults: defaults)
        hiddenStore.hide("hidden1")
        let mock = MockInnerTubeAPI()
        mock.musicResult = VideoGroup(
            title: "Music",
            videos: [surfaceVideo("hidden1"), surfaceVideo("visible1")])
        let vm = makeMusicVM(mock: mock, box: box, hiddenStore: hiddenStore)
        vm.loadContent(for: vm.currentSection, refresh: true, source: "test")
        await waitForSurfaceCondition { !vm.isLoading && vm.loadedAt != nil }
        #expect(vm.flattenedVideos.map(\.id) == ["visible1"])
        #expect(vm.displayVideos.map(\.id) == ["visible1"])
    }

    @Test("focus-mode filtering at load (applyHiddenFilter) is reflected in the cached lists")
    func focusModeReflectedAfterLoad() async {
        let box = SurfaceSettingsBox()
        box.settings.feedFocusMode = .noShorts
        let (suiteName, defaults) = makeSurfaceIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(
            title: "Subs",
            videos: [surfaceVideo("reg1"), surfaceVideo("short1", isShort: true)],
            nextPageToken: "tokSubs")
        let section = BrowseSection(id: "subscriptions", title: "Subscriptions", type: .subscriptions)
        let vm = makeVM(
            mock: mock, box: box, hiddenStore: HiddenVideoStore(defaults: defaults),
            center: NotificationCenter(), section: section)

        await vm.updateAuthToken("fake-token")
        await waitForSurfaceCondition { !vm.isLoading && vm.loadedAt != nil }

        #expect(vm.displayVideos.map(\.id) == ["reg1"])
        #expect(vm.flattenedVideos.map(\.id) == ["reg1"])
        #expect(vm.videoGroups.last?.nextPageToken == "tokSubs")
    }
}

// MARK: - HomeViewModel display cache

@Suite("HomeViewModel display-list cache")
@MainActor
struct HomeDisplayCacheTests {

    private func makeHomeVM(
        mock: MockInnerTubeAPI,
        box: SurfaceSettingsBox,
        hiddenStore: HiddenVideoStore
    ) -> HomeViewModel {
        HomeViewModel(
            api: mock, hiddenVideoStore: hiddenStore, notificationCenter: NotificationCenter(),
            focusSettingsProvider: { box.settings })
    }

    private func standardMock() -> MockInnerTubeAPI {
        let mock = MockInnerTubeAPI()
        mock.homeRowsResult = [
            VideoGroup(
                title: "Rec",
                videos: [
                    surfaceVideo("reg1"),
                    surfaceVideo("short1", isShort: true),
                    surfaceVideo("regMR", isMostRelevant: true),
                ])
        ]
        mock.subscriptionsResult = VideoGroup(
            title: "Subs", videos: [surfaceVideo("sub1")], nextPageToken: "tokSubs")
        mock.shortsResult = VideoGroup(title: "Shorts", videos: [surfaceVideo("sh1", isShort: true)])
        return mock
    }

    @Test("load populates partitions and display lists; reads do not rebuild; tokens preserved")
    func loadPartitionsParity() async {
        let box = SurfaceSettingsBox()
        let (suiteName, defaults) = makeSurfaceIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let vm = makeHomeVM(
            mock: standardMock(), box: box, hiddenStore: HiddenVideoStore(defaults: defaults))
        defer { vm.cancel() }
        vm.load()
        await waitForSurfaceCondition { !vm.isRefreshing && vm.loadedAt != nil }

        // Partitions split mergedVideos by isShort; Shorts dedup across sources.
        #expect(!vm.homeRegularVideos.map(\.id).contains("short1"))
        #expect(vm.homeRegularVideos.map(\.id).contains("reg1"))
        #expect(vm.homeRegularVideos.map(\.id).contains("regMR"))
        #expect(vm.homeShortsVideos.map(\.id).contains("short1"))
        #expect(vm.homeShortsVideos.map(\.id).contains("sh1"))
        #expect(vm.homeShortsVideos.allSatisfy { $0.isShort })

        // Default settings: display lists equal the partitions (old homeShelves derivation).
        #expect(vm.homeDisplayRegularVideos.map(\.id) == vm.homeRegularVideos.map(\.id))
        #expect(vm.homeDisplayShortsVideos.map(\.id) == vm.homeShortsVideos.map(\.id))
        #expect(vm.sections.first { $0.section.type == .subscriptions }?.nextPageToken == "tokSubs")

        let generation = vm.homeDisplayGeneration
        _ = vm.homeDisplayRegularVideos
        _ = vm.homeRegularVideos
        _ = vm.homeDisplayShortsVideos
        _ = vm.homeShortsVideos
        #expect(vm.homeDisplayGeneration == generation)
    }

    @Test(
        "updateHomeDisplaySettings applies hideMostRelevant, Shorts-shelf gate and content filters to display lists only"
    )
    func displaySettingsInvalidation() async {
        let box = SurfaceSettingsBox()
        let (suiteName, defaults) = makeSurfaceIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let vm = makeHomeVM(
            mock: standardMock(), box: box, hiddenStore: HiddenVideoStore(defaults: defaults))
        defer { vm.cancel() }
        vm.load()
        await waitForSurfaceCondition { !vm.isRefreshing && vm.loadedAt != nil }
        #expect(vm.homeDisplayRegularVideos.map(\.id).contains("regMR"))

        var settings = AppSettings()
        settings.hideMostRelevantSection = true
        let generation = vm.homeDisplayGeneration
        vm.updateHomeDisplaySettings(settings)
        #expect(vm.homeDisplayGeneration > generation)
        #expect(!vm.homeDisplayRegularVideos.map(\.id).contains("regMR"))
        // Partition preserved: toggling back off restores without a reload.
        #expect(vm.homeRegularVideos.map(\.id).contains("regMR"))

        // Unchanged snapshot is a no-op.
        let generationAfter = vm.homeDisplayGeneration
        vm.updateHomeDisplaySettings(settings)
        #expect(vm.homeDisplayGeneration == generationAfter)

        // Shorts-shelf gate empties the Shorts display list only.
        settings.hideShortsRow = true
        vm.updateHomeDisplaySettings(settings)
        #expect(vm.homeDisplayShortsVideos.isEmpty)
        #expect(!vm.homeShortsVideos.isEmpty)

        // Blocked channel applies to both display lists, tokens untouched.
        settings.hideShortsRow = false
        settings.blockedChannels = ["ch1": "Channel"]
        vm.updateHomeDisplaySettings(settings)
        #expect(vm.homeDisplayRegularVideos.isEmpty)
        #expect(vm.homeDisplayShortsVideos.isEmpty)
        #expect(!vm.homeRegularVideos.isEmpty)
        #expect(vm.sections.first { $0.section.type == .subscriptions }?.nextPageToken == "tokSubs")

        vm.updateHomeDisplaySettings(AppSettings())
        #expect(vm.homeDisplayRegularVideos.map(\.id) == vm.homeRegularVideos.map(\.id))
        #expect(vm.homeDisplayShortsVideos.map(\.id) == vm.homeShortsVideos.map(\.id))
    }

    @Test("removeVideo updates partitions and display lists immediately")
    func removeVideoInvalidates() async {
        let box = SurfaceSettingsBox()
        let (suiteName, defaults) = makeSurfaceIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let vm = makeHomeVM(
            mock: standardMock(), box: box, hiddenStore: HiddenVideoStore(defaults: defaults))
        defer { vm.cancel() }
        vm.load()
        await waitForSurfaceCondition { !vm.isRefreshing && vm.loadedAt != nil }

        let generation = vm.homeDisplayGeneration
        vm.removeVideo(id: "reg1")
        #expect(vm.homeDisplayGeneration > generation)
        #expect(!vm.homeRegularVideos.map(\.id).contains("reg1"))
        #expect(!vm.homeDisplayRegularVideos.map(\.id).contains("reg1"))

        vm.removeVideo(id: "sh1")
        #expect(!vm.homeShortsVideos.map(\.id).contains("sh1"))
        #expect(!vm.homeDisplayShortsVideos.map(\.id).contains("sh1"))
        // Merged shorts from the home rows are a separate source and remain.
        #expect(vm.homeShortsVideos.map(\.id).contains("short1"))
    }
}

// MARK: - Token compatibility (pure)

@Suite("Surface token constants")
struct SurfaceTokenConstantTests {

    @Test("hex constants backing the routed tokens are unchanged")
    func tokenHexConstants() {
        #expect(DesignTokens.Overlay.onMediaTextHex == 0xFFFFFF)
        #expect(DesignTokens.Overlay.scrimHex == 0x000000)
        #expect(DesignTokens.Brand.selectedChipTextHex == 0x080D17)
        #expect(AppTheme.dark.backgroundHex == 0x06080D)
        #expect(AppTheme.light.backgroundHex == 0xF5F6F8)
        #expect(AppTheme.oled.backgroundHex == 0x000000)
        #expect(DesignTokens.Layout.minTapTarget == 44)
    }
}
