import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - FeedFocusModeTests (S2/W4)
//
// Persisted feed focus mode: predicate semantics per mode, forward-compatible
// decode (payloads predating the key), interface-reset scoping, and
// VM-level filtering in HomeViewModel / BrowseViewModel using the existing
// MockInnerTubeAPI pattern (no network, no fixed sleeps).

private func focusVideo(
    _ id: String,
    isShort: Bool = false,
    isLive: Bool = false,
    isUpcoming: Bool = false,
    isMostRelevant: Bool = false,
    watchProgress: Double? = nil
) -> Video {
    Video(
        id: id,
        title: "Video \(id)",
        channelTitle: "Channel",
        channelId: "ch1",
        isLive: isLive,
        isUpcoming: isUpcoming,
        isShort: isShort,
        isMostRelevant: isMostRelevant,
        watchProgress: watchProgress)
}

private func makeFocusIsolatedDefaults() -> (suiteName: String, defaults: UserDefaults) {
    let suiteName = "feed-focus-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName) ?? .standard
    return (suiteName, defaults)
}

@MainActor
private func waitForFocusCondition(
    timeout: TimeInterval = 5,
    _ condition: @MainActor () -> Bool
) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline {
        await Task.yield()
    }
}

/// Mutable settings snapshot fed to view models through their
/// `focusSettingsProvider` injection point.
@MainActor
private final class FocusSettingsBox {
    var settings = AppSettings()
}

// MARK: - Predicate

@Suite("FeedFocusMode predicate")
struct FeedFocusModePredicateTests {

    private let regular = focusVideo("regular")
    private let short = focusVideo("short", isShort: true)
    private let live = focusVideo("live", isLive: true)
    private let upcoming = focusVideo("upcoming", isUpcoming: true)
    private let premieringShort = focusVideo("premShort", isShort: true, isUpcoming: true)
    private let watched = focusVideo("watched", watchProgress: 0.95)
    private let partlyWatched = focusVideo("partly", watchProgress: 0.5)
    private let allVideos: [Video] = []

    private var fixtures: [Video] {
        [regular, short, live, upcoming, premieringShort, watched, partlyWatched]
    }

    @Test("raw values are stable and cover exactly the four modes")
    func rawValues() {
        #expect(AppSettings.FeedFocusMode.allCases.map(\.rawValue) == ["all", "noShorts", "noLive", "calm"])
    }

    @Test(".all shows everything")
    func allShowsEverything() {
        let mode = AppSettings.FeedFocusMode.all
        #expect(mode.filter(fixtures, watchedThreshold: 0.9) == fixtures)
        #expect(!mode.hidesShorts)
    }

    @Test(".noShorts hides only Shorts")
    func noShortsHidesShortsOnly() {
        let mode = AppSettings.FeedFocusMode.noShorts
        #expect(
            mode.filter(fixtures, watchedThreshold: 0.9).map(\.id) == [
                "regular", "live", "upcoming", "watched", "partly",
            ])
        #expect(mode.hidesShorts)
    }

    @Test(".noLive hides live and upcoming/premiere, keeps Shorts and watched")
    func noLiveHidesLiveAndUpcoming() {
        let mode = AppSettings.FeedFocusMode.noLive
        #expect(mode.filter(fixtures, watchedThreshold: 0.9).map(\.id) == ["regular", "short", "watched", "partly"])
        #expect(!mode.hidesShorts)
    }

    @Test(".calm hides Shorts, live/upcoming and watched-at-threshold, keeps the rest")
    func calmHidesShortsLiveUpcomingAndWatched() {
        let mode = AppSettings.FeedFocusMode.calm
        #expect(mode.filter(fixtures, watchedThreshold: 0.9).map(\.id) == ["regular", "partly"])
        #expect(mode.hidesShorts)
    }

    @Test(".calm uses the caller-supplied watched threshold")
    func calmUsesCallerThreshold() {
        let mode = AppSettings.FeedFocusMode.calm
        // 0.5-watched counts as watched at a 0.5 threshold, not at 0.9.
        #expect(!mode.shouldShow(partlyWatched, watchedThreshold: 0.5))
        #expect(mode.shouldShow(partlyWatched, watchedThreshold: 0.9))
        // No progress signal is never treated as watched.
        #expect(mode.shouldShow(regular, watchedThreshold: 0.0))
    }

    @Test("empty input stays empty for every mode")
    func emptyInput() {
        for mode in AppSettings.FeedFocusMode.allCases {
            #expect(mode.filter(allVideos, watchedThreshold: 0.9).isEmpty)
        }
    }
}

// MARK: - Persistence / migration / reset

@Suite("FeedFocusMode persistence")
struct FeedFocusModePersistenceTests {

    @Test("default settings use .all")
    func defaultIsAll() {
        #expect(AppSettings().feedFocusMode == .all)
    }

    @Test("payload without the feedFocusMode key decodes as .all and preserves other fields")
    func decodeWithoutKeyDefaultsToAll() throws {
        let json = Data(
            """
            {"preferredQuality": "1080p", "hideWatchedThreshold": 0.75}
            """.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(settings.feedFocusMode == .all)
        #expect(settings.preferredQuality == .q1080)
        #expect(abs(settings.hideWatchedThreshold - 0.75) < 0.0001)
    }

    @Test("completely empty payload decodes as .all")
    func emptyPayloadDefaultsToAll() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(settings.feedFocusMode == .all)
    }

    @Test("type-mismatched feedFocusMode falls back to .all, other fields preserved")
    func mismatchedTypeDefaultsToAll() throws {
        let json = Data(
            """
            {"feedFocusMode": 42, "preferredQuality": "720p"}
            """.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(settings.feedFocusMode == .all)
        #expect(settings.preferredQuality == .q720)
    }

    @Test("encode/decode round-trips a non-default mode under the feedFocusMode key")
    func roundTrip() throws {
        var original = AppSettings()
        original.feedFocusMode = .calm
        let encoded = try JSONEncoder().encode(original)
        let json = String(data: encoded, encoding: .utf8) ?? ""
        #expect(json.contains("\"feedFocusMode\":\"calm\""))
        let decoded = try JSONDecoder().decode(AppSettings.self, from: encoded)
        #expect(decoded.feedFocusMode == .calm)
    }

    @Test("settings export/import carries the mode automatically via Codable")
    func exportImportRoundTrip() throws {
        var original = AppSettings()
        original.feedFocusMode = .noLive
        let data = try SettingsTransferCodec.encodeExport(settings: original)
        let imported = try SettingsTransferCodec.decodeImport(data, preservingPINHash: nil)
        #expect(imported.feedFocusMode == .noLive)
    }

    @Test("interface reset returns the mode to .all")
    func interfaceResetReturnsToAll() {
        var settings = AppSettings()
        settings.feedFocusMode = .calm
        settings.themeName = .oled
        settings.reset(.interface)
        #expect(settings.feedFocusMode == .all)
        #expect(settings.themeName == AppSettings().themeName)
    }

    @Test("resetting another section leaves the mode untouched")
    func otherSectionResetLeavesMode() {
        var settings = AppSettings()
        settings.feedFocusMode = .noShorts
        settings.reset(.player)
        #expect(settings.feedFocusMode == .noShorts)
    }
}

// MARK: - HomeViewModel integration

@Suite("HomeViewModel feed focus mode")
@MainActor
struct HomeViewModelFeedFocusTests {

    @Test("calm filters sections, merged feed and Shorts shelf; subscription token survives")
    func calmFiltersHomeFeed() async {
        let (suiteName, defaults) = makeFocusIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = HiddenVideoStore(defaults: defaults)
        let box = FocusSettingsBox()
        box.settings.feedFocusMode = .calm

        let mock = MockInnerTubeAPI()
        mock.homeRowsResult = [
            VideoGroup(
                title: "Rec",
                videos: [
                    focusVideo("regular1"),
                    focusVideo("short1", isShort: true),
                    focusVideo("live1", isLive: true),
                    focusVideo("upcoming1", isUpcoming: true),
                    focusVideo("watched1", watchProgress: 0.95),
                    focusVideo("regular2"),
                ])
        ]
        mock.subscriptionsResult = VideoGroup(
            title: "Subs",
            videos: [focusVideo("subShort", isShort: true), focusVideo("subWatched", watchProgress: 0.99)],
            nextPageToken: "tokSubs")
        mock.shortsResult = VideoGroup(title: "Shorts", videos: [focusVideo("sh1", isShort: true)])

        let center = NotificationCenter()
        let vm = HomeViewModel(
            api: mock, hiddenVideoStore: store, notificationCenter: center,
            focusSettingsProvider: { box.settings })
        defer { vm.cancel() }
        vm.load()
        await waitForFocusCondition { !vm.isRefreshing && vm.loadedAt != nil }

        #expect(vm.mergedVideos.map(\.id) == ["regular1", "regular2"])
        #expect(vm.sections.first { $0.section.type == .subscriptions }?.videos.isEmpty == true)
        // Pagination token lives outside the filtered videos and must survive.
        #expect(vm.sections.first { $0.section.type == .subscriptions }?.nextPageToken == "tokSubs")
        #expect(vm.shortsVideos.isEmpty)
        #expect(vm.homeShortsVideos.isEmpty)
        #expect(!mock.calls.contains { $0.method == "fetchShortsMore" })
        #expect(vm.feedFocusMode == .calm)
    }

    @Test("noLive keeps Shorts while removing live/upcoming from the merged feed")
    func noLiveKeepsShorts() async {
        let (suiteName, defaults) = makeFocusIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = HiddenVideoStore(defaults: defaults)
        let box = FocusSettingsBox()
        box.settings.feedFocusMode = .noLive

        let mock = MockInnerTubeAPI()
        mock.homeRowsResult = [
            VideoGroup(
                title: "Rec",
                videos: [
                    focusVideo("regular"),
                    focusVideo("live1", isLive: true),
                    focusVideo("upcoming1", isUpcoming: true),
                    focusVideo("short1", isShort: true),
                ])
        ]
        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [])

        let vm = HomeViewModel(
            api: mock, hiddenVideoStore: store, notificationCenter: NotificationCenter(),
            focusSettingsProvider: { box.settings })
        defer { vm.cancel() }
        vm.load()
        await waitForFocusCondition { !vm.isRefreshing && vm.loadedAt != nil }

        #expect(vm.mergedVideos.map(\.id) == ["regular", "short1"])
        #expect(vm.homeShortsVideos.map(\.id).contains("short1"))
    }

    @Test("feedFocusModeDidChange reloads the Home feed under the new mode")
    func focusModeChangeReloadsFeed() async {
        let (suiteName, defaults) = makeFocusIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = HiddenVideoStore(defaults: defaults)
        let box = FocusSettingsBox()
        box.settings.feedFocusMode = .calm

        let mock = MockInnerTubeAPI()
        mock.homeRowsResult = [
            VideoGroup(
                title: "Rec",
                videos: [focusVideo("regular"), focusVideo("short1", isShort: true)])
        ]
        mock.subscriptionsResult = VideoGroup(title: "Subs", videos: [])
        mock.shortsResult = VideoGroup(title: "Shorts", videos: [focusVideo("sh1", isShort: true)])

        let center = NotificationCenter()
        let vm = HomeViewModel(
            api: mock, hiddenVideoStore: store, notificationCenter: center,
            focusSettingsProvider: { box.settings })
        defer { vm.cancel() }
        vm.load()
        await waitForFocusCondition { !vm.isRefreshing && vm.loadedAt != nil }
        #expect(vm.mergedVideos.map(\.id) == ["regular"])
        #expect(vm.shortsVideos.isEmpty)

        box.settings.feedFocusMode = .all
        center.post(name: .feedFocusModeDidChange, object: nil, userInfo: ["feedFocusMode": "all"])
        await waitForFocusCondition {
            vm.mergedVideos.map(\.id).contains("short1") && vm.shortsVideos.map(\.id).contains("sh1")
        }

        #expect(vm.mergedVideos.map(\.id) == ["regular", "short1"])
        #expect(vm.shortsVideos.map(\.id).contains("sh1"))
    }
}

// MARK: - BrowseViewModel integration

@Suite("BrowseViewModel feed focus mode")
@MainActor
struct BrowseViewModelFeedFocusTests {

    private func makeFocusBrowseVM(
        mock: MockInnerTubeAPI,
        box: FocusSettingsBox,
        store: HiddenVideoStore,
        center: NotificationCenter,
        section: BrowseSection
    ) -> BrowseViewModel {
        BrowseViewModel(
            api: mock,
            initialSection: section,
            localHistory: LocalWatchHistoryStore(
                defaults: UserDefaults(suiteName: "focus-hist-\(UUID().uuidString)") ?? .standard),
            watchLaterMembership: WatchLaterMembershipStore(
                defaults: UserDefaults(suiteName: "focus-wl-\(UUID().uuidString)") ?? .standard),
            notificationCenter: center,
            hiddenVideoStore: store,
            focusSettingsProvider: { box.settings })
    }

    @Test("calm filters the subscriptions feed and its most-relevant shelf")
    func calmFiltersSubscriptions() async {
        let (suiteName, defaults) = makeFocusIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = HiddenVideoStore(defaults: defaults)
        let box = FocusSettingsBox()
        box.settings.feedFocusMode = .calm

        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(
            title: "Subs",
            videos: [
                focusVideo("reg1"),
                focusVideo("subShort", isShort: true),
                focusVideo("subLive", isLive: true),
                focusVideo("subUpcoming", isUpcoming: true),
                focusVideo("subWatched", isMostRelevant: true, watchProgress: 0.95),
                focusVideo("reg2", isMostRelevant: true),
            ])
        let section = BrowseSection(id: "subscriptions", title: "Subscriptions", type: .subscriptions)
        let vm = makeFocusBrowseVM(
            mock: mock, box: box, store: store, center: NotificationCenter(), section: section)

        await vm.updateAuthToken("fake-token")
        await waitForFocusCondition { !vm.isLoading && vm.loadedAt != nil }

        let ids = vm.videoGroups.flatMap(\.videos).map(\.id)
        #expect(Set(ids) == ["reg1", "reg2"])
        #expect(vm.mostRelevantVideos.map(\.id) == ["reg2"])
    }

    @Test("calm does not filter the History section")
    func calmLeavesHistoryAlone() async {
        let (suiteName, defaults) = makeFocusIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = HiddenVideoStore(defaults: defaults)
        let box = FocusSettingsBox()
        box.settings.feedFocusMode = .calm

        let mock = MockInnerTubeAPI()
        mock.historyResult = VideoGroup(
            title: "History",
            videos: [
                focusVideo("histShort", isShort: true),
                focusVideo("histLive", isLive: true),
                focusVideo("histWatched", watchProgress: 0.99),
            ])
        let section = BrowseSection(id: "history", title: "History", type: .history)
        let vm = makeFocusBrowseVM(
            mock: mock, box: box, store: store, center: NotificationCenter(), section: section)

        vm.loadContent(for: section, refresh: true, source: "test")
        await waitForFocusCondition {
            !vm.isLoading && vm.loadedAt != nil
                && Set(vm.videoGroups.flatMap(\.videos).map(\.id)) == ["histShort", "histLive", "histWatched"]
        }

        let ids = vm.videoGroups.flatMap(\.videos).map(\.id)
        #expect(Set(ids) == ["histShort", "histLive", "histWatched"])
    }

    @Test("calm does not filter the dedicated Shorts section")
    func calmLeavesShortsSectionAlone() async {
        let (suiteName, defaults) = makeFocusIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = HiddenVideoStore(defaults: defaults)
        let box = FocusSettingsBox()
        box.settings.feedFocusMode = .calm

        let mock = MockInnerTubeAPI()
        mock.shortsResult = VideoGroup(
            title: "Shorts",
            videos: [focusVideo("s1", isShort: true), focusVideo("s2", isShort: true, isLive: true)])
        let section = BrowseSection(id: "shorts", title: "Shorts", type: .shorts)
        let vm = makeFocusBrowseVM(
            mock: mock, box: box, store: store, center: NotificationCenter(), section: section)

        vm.loadContent(for: section, refresh: true, source: "test")
        await waitForFocusCondition { !vm.isLoading && vm.loadedAt != nil }

        let ids = vm.videoGroups.flatMap(\.videos).map(\.id)
        #expect(Set(ids) == ["s1", "s2"])
    }

    @Test("home row emptied by focus filtering transfers its token to the last surviving row")
    func emptiedHomeRowPreservesPaginationToken() async {
        let (suiteName, defaults) = makeFocusIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = HiddenVideoStore(defaults: defaults)
        let box = FocusSettingsBox()
        box.settings.feedFocusMode = .calm

        let mock = MockInnerTubeAPI()
        mock.homeRowsResult = [
            VideoGroup(title: "Row1", videos: [focusVideo("regular")]),
            VideoGroup(
                title: "Row2",
                videos: [focusVideo("onlyShort", isShort: true)],
                nextPageToken: "tokHome2"),
        ]
        let section = BrowseSection(id: "home", title: "Home", type: .home)
        let vm = makeFocusBrowseVM(
            mock: mock, box: box, store: store, center: NotificationCenter(), section: section)

        vm.loadContent(for: section, refresh: true, source: "test")
        await waitForFocusCondition { !vm.isLoading && vm.loadedAt != nil }

        #expect(vm.videoGroups.count == 1)
        #expect(vm.videoGroups.flatMap(\.videos).map(\.id) == ["regular"])
        #expect(vm.videoGroups.last?.nextPageToken == "tokHome2")
    }

    @Test("feedFocusModeDidChange reloads a focus-filtered section under the new mode")
    func focusModeChangeReloadsSection() async {
        let (suiteName, defaults) = makeFocusIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = HiddenVideoStore(defaults: defaults)
        let box = FocusSettingsBox()
        box.settings.feedFocusMode = .noShorts

        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(
            title: "Subs",
            videos: [focusVideo("reg1"), focusVideo("short1", isShort: true)])
        let section = BrowseSection(id: "subscriptions", title: "Subscriptions", type: .subscriptions)
        let center = NotificationCenter()
        let vm = makeFocusBrowseVM(mock: mock, box: box, store: store, center: center, section: section)

        await vm.updateAuthToken("fake-token")
        await waitForFocusCondition { !vm.isLoading && vm.loadedAt != nil }
        #expect(vm.videoGroups.flatMap(\.videos).map(\.id) == ["reg1"])

        box.settings.feedFocusMode = .all
        center.post(name: .feedFocusModeDidChange, object: nil, userInfo: ["feedFocusMode": "all"])
        await waitForFocusCondition {
            Set(vm.videoGroups.flatMap(\.videos).map(\.id)) == ["reg1", "short1"]
        }
        #expect(Set(vm.videoGroups.flatMap(\.videos).map(\.id)) == ["reg1", "short1"])
    }
}
