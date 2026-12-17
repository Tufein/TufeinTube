import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Accessibility identifier registry (UX-03 / UX-06)

@Suite("UX state accessibility identifiers")
struct UXAccessibilityIdentifierTests {

    @Test("Existing identifiers remain byte-compatible")
    func existingIdentifiersPreserved() {
        #expect(AccessibilityID.Search.bar == "search.bar")
        #expect(AccessibilityID.Search.clearButton == "search.clearButton")
        #expect(AccessibilityID.Search.filterButton == "search.filterButton")
        #expect(AccessibilityID.Search.results == "search.results")
        #expect(AccessibilityID.Search.noResults == "search.noResults")
        #expect(AccessibilityID.Search.filterSheet == "search.filterSheet")
        #expect(AccessibilityID.Library.sectionPicker == "library.sectionPicker")
        #expect(AccessibilityID.Library.newPlaylistButton == "library.newPlaylistButton")
        #expect(AccessibilityID.Library.tvChipBar == "library.chipBar")
        #expect(AccessibilityID.Library.picker("RSS Feeds") == "library.picker.rss feeds")
        #expect(AccessibilityID.Library.chip("History") == "library.chip.history")
        #expect(AccessibilityID.Browse.videoCard("abc123") == "video.card.abc123")
        #expect(AccessibilityID.Browse.section == "browse.section")
        #expect(AccessibilityID.Browse.shortsSection == "shorts.section")
        #expect(AccessibilityID.RSS.addFeedButton == "rss.addFeedButton")
        #expect(AccessibilityID.RSS.manageFeedsButton == "rss.manageFeedsButton")
        #expect(AccessibilityID.MiniPlayer.bar == "miniPlayer.bar")
        #expect(AccessibilityID.MiniPlayer.titleLabel == "miniPlayer.titleLabel")
        #expect(AccessibilityID.MiniPlayer.playPauseButton == "miniPlayer.playPauseButton")
        #expect(AccessibilityID.MiniPlayer.closeButton == "miniPlayer.closeButton")
        #expect(AccessibilityID.MainTab.section("Home") == "tab.home")
    }

    @Test("New error and state identifiers are stable and distinct")
    func newStateIdentifiers() {
        let ids = [
            AccessibilityID.LoadState.retryButton,
            AccessibilityID.LoadState.dismissButton,
            AccessibilityID.Search.errorState,
            AccessibilityID.Search.errorBanner,
            AccessibilityID.Library.errorState,
            AccessibilityID.Library.errorBanner,
            AccessibilityID.Library.likedErrorState,
            AccessibilityID.Browse.errorState,
            AccessibilityID.Browse.errorBanner,
            AccessibilityID.RSS.errorState,
            AccessibilityID.RSS.errorBanner,
            AccessibilityID.ChannelSwitcher.noChannelsState,
            AccessibilityID.Settings.appIconPicker,
            AccessibilityID.Settings.appIconUnavailableNote,
        ]
        #expect(Set(ids).count == ids.count)
        #expect(AccessibilityID.LoadState.retryButton == "loadState.retryButton")
        #expect(AccessibilityID.Search.errorState == "search.errorState")
        #expect(AccessibilityID.ChannelSwitcher.row(nil) == "channelSwitcher.row.primary")
        #expect(AccessibilityID.ChannelSwitcher.row("page-1") == "channelSwitcher.row.page-1")
    }

    // MARK: - Player registry (UX-06)

    /// Every constant added for the AVPlayer controls must reproduce the raw
    /// literal it replaced byte-for-byte — XCUITest queries depend on it.
    @Test("Player control identifiers remain byte-identical to legacy literals")
    func playerIdentifiersPreserved() {
        #expect(AccessibilityID.Player.backButton == "player.backButton")
        #expect(AccessibilityID.Player.titleLabel == "player.titleLabel")
        #expect(AccessibilityID.Player.channelName == "player.channelName")
        #expect(AccessibilityID.Player.pipButton == "player.pipButton")
        #expect(AccessibilityID.Player.airPlayButton == "player.airPlayButton")
        #expect(AccessibilityID.Player.moreButton == "player.moreButton")
        #expect(AccessibilityID.Player.prevButton == "player.prevBtn")
        #expect(AccessibilityID.Player.prevChapterButton == "player.prevChapterBtn")
        #expect(AccessibilityID.Player.currentTimeLabel == "player.currentTimeLabel")
        #expect(AccessibilityID.Player.durationLabel == "player.durationLabel")
        #expect(AccessibilityID.Player.nextChapterButton == "player.nextChapterBtn")
        #expect(AccessibilityID.Player.landscapeLockButton == "player.landscapeLockButton")
        #expect(AccessibilityID.Player.audioOnlyButton == "player.audioOnlyButton")
        #expect(AccessibilityID.Player.nextButton == "player.nextBtn")
        #expect(AccessibilityID.Player.playPauseButton == "player.playPauseButton")
        #expect(AccessibilityID.Player.seekBackButton == "player.seekBackButton")
        #expect(AccessibilityID.Player.seekForwardButton == "player.seekForwardButton")
        #expect(AccessibilityID.Player.progressBar == "player.progressBar")
        #expect(AccessibilityID.Player.retryButton == "player.retryButton")
        #expect(AccessibilityID.Player.errorBanner == "player.errorBanner")
        #expect(AccessibilityID.Player.ipBlockBanner == "player.ipBlockBanner")
        #expect(AccessibilityID.Player.signInButton == "player.signInButton")
        #expect(AccessibilityID.Player.quickAccessRow == "player.quickAccessRow")
        #expect(AccessibilityID.Player.quickAccessSpeed == "player.quickAccess.speed")
        #expect(AccessibilityID.Player.quickAccessQuality == "player.quickAccess.quality")
        #expect(AccessibilityID.Player.quickAccessAudioTrack == "player.quickAccess.audioTrack")
        #expect(AccessibilityID.Player.quickAccessSleepTimer == "player.quickAccess.sleepTimer")
        #expect(AccessibilityID.Player.qualityPicker == "player.qualityPicker")
        #expect(AccessibilityID.Player.speedPicker == "player.speedPicker")
        #expect(AccessibilityID.Player.sleepTimerPicker == "player.sleepTimerPicker")
        #expect(AccessibilityID.Player.captionPicker == "player.captionPicker")
        #expect(AccessibilityID.Player.captionPickerOff == "player.captionPicker.off")
        #expect(AccessibilityID.Player.audioTrackPicker == "player.audioTrackPicker")
        #expect(AccessibilityID.Player.audioTrackPickerAuto == "player.audioTrackPicker.auto")
        #expect(AccessibilityID.Player.captionTrack(".en") == "player.captionPicker.track..en")
        #expect(AccessibilityID.Player.audioTrack("en") == "player.audioTrackPicker.track.en")
    }

    @Test("TOS player and mini-player identifiers remain byte-identical to legacy literals")
    func tosPlayerIdentifiersPreserved() {
        #expect(AccessibilityID.TOSPlayer.stateLabel == "tosPlayer.stateLabel")
        #expect(AccessibilityID.TOSPlayer.backButton == "tosPlayer.backButton")
        #expect(AccessibilityID.TOSPlayer.pipButton == "tosPlayer.pipButton")
        #expect(AccessibilityID.TOSPlayer.landscapeLockButton == "tosPlayer.landscapeLockButton")
        #expect(AccessibilityID.TOSPlayer.speedButton == "tosPlayer.speedButton")
        #expect(AccessibilityID.TOSPlayer.moreButton == "tosPlayer.moreButton")
        #expect(AccessibilityID.TOSPlayer.moreMenuLikeRow == "tosPlayer.moreMenu.likeRow")
        #expect(AccessibilityID.TOSPlayer.moreMenuDislikeRow == "tosPlayer.moreMenu.dislikeRow")
        #expect(AccessibilityID.TOSPlayer.moreMenuSleepTimerRow == "tosPlayer.moreMenu.sleepTimerRow")
        #expect(AccessibilityID.TOSPlayer.moreMenuShareRow == "tosPlayer.moreMenu.shareRow")
        #expect(AccessibilityID.TOSPlayer.moreMenuCommentsRow == "tosPlayer.moreMenu.commentsRow")
        #expect(AccessibilityID.TOSPlayer.moreMenuChaptersRow == "tosPlayer.moreMenu.chaptersRow")
        #expect(AccessibilityID.TOSPlayer.moreMenuLoopRow == "tosPlayer.moreMenu.loopRow")
        #expect(AccessibilityID.TOSPlayer.skipToast == "tosPlayer.skipToast")
        #expect(AccessibilityID.TOSPlayer.undoAutoSkipToast == "tosPlayer.undoAutoSkipToast")
        #expect(AccessibilityID.TOSPlayer.reportSegmentButton == "tosPlayer.reportSegmentButton")
        #expect(AccessibilityID.TOSPlayer.commentsOverlay == "tosPlayer.commentsOverlay")
        #expect(AccessibilityID.TOSPlayer.chaptersOverlay == "tosPlayer.chaptersOverlay")
        #expect(AccessibilityID.TOSPlayer.miniPlayerBar == "tosPlayer.miniPlayerBar")
        #expect(AccessibilityID.TOSPlayer.miniPlayerPlayPauseButton == "tosPlayer.miniPlayer.playPauseButton")
        #expect(AccessibilityID.TOSPlayer.miniPlayerExpandButton == "tosPlayer.miniPlayer.expandButton")
        #expect(AccessibilityID.TOSPlayer.miniPlayerCloseButton == "tosPlayer.miniPlayer.closeButton")
    }

    @Test("Playlist picker identifiers remain byte-identical to legacy literals")
    func playlistPickerIdentifiersPreserved() {
        #expect(AccessibilityID.PlaylistPicker.newPlaylistButton == "playlistPicker.newPlaylistButton")
        // Legacy values came from "\(identifierPrefix)NameField" /
        // "\(identifierPrefix)ConfirmButton" with prefixes
        // "playlistPicker.rename" and "playlistPicker.new".
        #expect(AccessibilityID.PlaylistPicker.renameNameField == "playlistPicker.renameNameField")
        #expect(AccessibilityID.PlaylistPicker.renameConfirmButton == "playlistPicker.renameConfirmButton")
        #expect(AccessibilityID.PlaylistPicker.newNameField == "playlistPicker.newNameField")
        #expect(AccessibilityID.PlaylistPicker.newConfirmButton == "playlistPicker.newConfirmButton")
        #expect(AccessibilityID.PlaylistPicker.renaming("PL123") == "playlistPicker.renaming.PL123")
        #expect(AccessibilityID.PlaylistPicker.menu("PL123") == "playlistPicker.menu.PL123")
    }

    @Test("Player-related registry values are unique across namespaces")
    func playerRegistryValuesAreUnique() {
        let ids: [String] = [
            AccessibilityID.Player.backButton,
            AccessibilityID.Player.titleLabel,
            AccessibilityID.Player.channelName,
            AccessibilityID.Player.pipButton,
            AccessibilityID.Player.airPlayButton,
            AccessibilityID.Player.moreButton,
            AccessibilityID.Player.prevButton,
            AccessibilityID.Player.prevChapterButton,
            AccessibilityID.Player.currentTimeLabel,
            AccessibilityID.Player.durationLabel,
            AccessibilityID.Player.nextChapterButton,
            AccessibilityID.Player.landscapeLockButton,
            AccessibilityID.Player.audioOnlyButton,
            AccessibilityID.Player.nextButton,
            AccessibilityID.Player.playPauseButton,
            AccessibilityID.Player.seekBackButton,
            AccessibilityID.Player.seekForwardButton,
            AccessibilityID.Player.progressBar,
            AccessibilityID.Player.retryButton,
            AccessibilityID.Player.errorBanner,
            AccessibilityID.Player.ipBlockBanner,
            AccessibilityID.Player.signInButton,
            AccessibilityID.Player.quickAccessRow,
            AccessibilityID.Player.quickAccessSpeed,
            AccessibilityID.Player.quickAccessQuality,
            AccessibilityID.Player.quickAccessAudioTrack,
            AccessibilityID.Player.quickAccessSleepTimer,
            AccessibilityID.Player.qualityPicker,
            AccessibilityID.Player.speedPicker,
            AccessibilityID.Player.sleepTimerPicker,
            AccessibilityID.Player.captionPicker,
            AccessibilityID.Player.captionPickerOff,
            AccessibilityID.Player.audioTrackPicker,
            AccessibilityID.Player.audioTrackPickerAuto,
            AccessibilityID.Player.captionTrack("en"),
            AccessibilityID.Player.audioTrack("en"),
            AccessibilityID.Player.skipToast,
            AccessibilityID.Player.undoAutoSkipToast,
            AccessibilityID.Player.reportSegmentButton,
            AccessibilityID.TOSPlayer.stateLabel,
            AccessibilityID.TOSPlayer.backButton,
            AccessibilityID.TOSPlayer.pipButton,
            AccessibilityID.TOSPlayer.landscapeLockButton,
            AccessibilityID.TOSPlayer.speedButton,
            AccessibilityID.TOSPlayer.moreButton,
            AccessibilityID.TOSPlayer.moreMenuLikeRow,
            AccessibilityID.TOSPlayer.moreMenuDislikeRow,
            AccessibilityID.TOSPlayer.moreMenuSleepTimerRow,
            AccessibilityID.TOSPlayer.moreMenuShareRow,
            AccessibilityID.TOSPlayer.moreMenuCommentsRow,
            AccessibilityID.TOSPlayer.moreMenuChaptersRow,
            AccessibilityID.TOSPlayer.moreMenuLoopRow,
            AccessibilityID.TOSPlayer.skipToast,
            AccessibilityID.TOSPlayer.undoAutoSkipToast,
            AccessibilityID.TOSPlayer.reportSegmentButton,
            AccessibilityID.TOSPlayer.commentsOverlay,
            AccessibilityID.TOSPlayer.chaptersOverlay,
            AccessibilityID.TOSPlayer.miniPlayerBar,
            AccessibilityID.TOSPlayer.miniPlayerPlayPauseButton,
            AccessibilityID.TOSPlayer.miniPlayerExpandButton,
            AccessibilityID.TOSPlayer.miniPlayerCloseButton,
            AccessibilityID.MiniPlayer.bar,
            AccessibilityID.MiniPlayer.titleLabel,
            AccessibilityID.MiniPlayer.playPauseButton,
            AccessibilityID.MiniPlayer.closeButton,
            AccessibilityID.PlaylistPicker.newPlaylistButton,
            AccessibilityID.PlaylistPicker.renameNameField,
            AccessibilityID.PlaylistPicker.renameConfirmButton,
            AccessibilityID.PlaylistPicker.newNameField,
            AccessibilityID.PlaylistPicker.newConfirmButton,
            AccessibilityID.PlaylistPicker.renaming("PL123"),
            AccessibilityID.PlaylistPicker.menu("PL123"),
        ]
        #expect(Set(ids).count == ids.count)
        #expect(ids.allSatisfy { !$0.isEmpty })
    }
}

// MARK: - Design tokens / semantic palette (UX-01 / UX-08)

@Suite("DesignTokens semantic palette")
struct DesignTokensSemanticTests {

    private static let allThemes: [AppTheme] = [.dark, .light, .oled]

    @Test("Semantic status colors meet WCAG AA against every theme surface", arguments: allThemes)
    func semanticColorsMeetContrast(theme: AppTheme) {
        let surfaces: [(String, UInt32)] = [
            ("background", theme.backgroundHex),
            ("surface", theme.surfaceHex),
            ("elevated", theme.elevatedSurfaceHex),
        ]
        let colors: [(String, UInt32)] = [
            ("error", theme.semanticColors.errorHex),
            ("warning", theme.semanticColors.warningHex),
            ("success", theme.semanticColors.successHex),
            ("info", theme.semanticColors.infoHex),
        ]
        for (colorName, colorHex) in colors {
            for (surfaceName, surfaceHex) in surfaces {
                #expect(
                    DesignTokens.meetsWCAGAA(foregroundHex: colorHex, backgroundHex: surfaceHex),
                    "\(colorName) on \(surfaceName) failed contrast")
            }
        }
    }

    @Test("Primary and secondary text meet WCAG AA on all surfaces", arguments: allThemes)
    func textMeetsContrast(theme: AppTheme) {
        let surfaces: [(String, UInt32)] = [
            ("background", theme.backgroundHex),
            ("surface", theme.surfaceHex),
            ("elevated", theme.elevatedSurfaceHex),
        ]
        for (surfaceName, surfaceHex) in surfaces {
            #expect(
                DesignTokens.meetsWCAGAA(foregroundHex: theme.primaryTextHex, backgroundHex: surfaceHex),
                "primary text on \(surfaceName) failed contrast")
            #expect(
                DesignTokens.meetsWCAGAA(foregroundHex: theme.secondaryTextHex, backgroundHex: surfaceHex),
                "secondary text on \(surfaceName) failed contrast")
        }
    }

    @Test("Contrast helper matches known WCAG reference values")
    func contrastReferenceValues() {
        #expect(abs(DesignTokens.contrastRatio(0xFFFFFF, 0x000000) - 21.0) < 0.001)
        #expect(abs(DesignTokens.contrastRatio(0xFFFFFF, 0xFFFFFF) - 1.0) < 0.001)
        #expect(DesignTokens.Layout.minTapTarget == 44)
    }
}

// MARK: - SearchViewModel error / retry (UX-03)

private struct UXSearchTestError: LocalizedError {
    var errorDescription: String? { "Search request failed." }
}

@Suite("SearchViewModel error and retry")
@MainActor
struct SearchViewModelErrorRetryTests {

    private func makeViewModel(api: MockInnerTubeAPI) -> SearchViewModel {
        SearchViewModel(
            api: api,
            historyStore: SearchHistoryStore(suiteName: "test-search-ux-history-\(UUID().uuidString)"),
            filterStore: SearchFilterStore(suiteName: "test-search-ux-filter-\(UUID().uuidString)")
        )
    }

    @Test("Search failure sets error; retry clears it and loads results")
    func retryAfterFailureLoadsResults() async {
        let mock = MockInnerTubeAPI()
        mock.errorToThrow = UXSearchTestError()
        let vm = makeViewModel(api: mock)
        vm.query = "swift"
        vm.search()
        await vm.waitForSearch()

        #expect(vm.error != nil)
        #expect(!vm.isLoading)
        #expect(vm.results.isEmpty)
        #expect(mock.searchAllCallCount == 1)

        mock.errorToThrow = nil
        mock.searchAllResult = SearchResultsPage(
            videos: [Video(id: "video-1", title: "Video 1", channelTitle: "Channel")]
        )
        vm.retry()
        #expect(vm.error == nil)
        await vm.waitForSearch()

        #expect(vm.error == nil)
        #expect(vm.results.map(\.id) == ["video-1"])
        #expect(mock.searchAllCallCount == 2)
    }

    @Test("Retry with a blank query does not start a search")
    func retryWithBlankQueryIsNoOp() async {
        let mock = MockInnerTubeAPI()
        let vm = makeViewModel(api: mock)
        vm.query = "   "
        vm.retry()
        await vm.waitForSearch()

        #expect(mock.searchAllCallCount == 0)
        #expect(vm.error == nil)
    }
}

// MARK: - RSSFeedsViewModel errors (UX-03)

private final class UXRSSStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var statusCode = 200
    nonisolated(unsafe) static var payload = Data()
    nonisolated(unsafe) static var requestCount = 0

    static func reset() {
        statusCode = 200
        payload = Data()
        requestCount = 0
    }

    override static func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "www.youtube.com"
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.requestCount += 1
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        guard
            let response = HTTPURLResponse(
                url: url,
                statusCode: Self.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/atom+xml"]
            )
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !Self.payload.isEmpty {
            client?.urlProtocol(self, didLoad: Self.payload)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private func uxRSSXML(videoID: String) -> Data {
    let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns:yt="http://www.youtube.com/xml/schemas/2015" xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <yt:videoId>\(videoID)</yt:videoId>
            <title>Video \(videoID)</title>
            <author><name>Test Channel</name></author>
          </entry>
        </feed>
        """
    return Data(xml.utf8)
}

@Suite("RSSFeedsViewModel error states", .serialized)
@MainActor
struct RSSFeedsViewModelErrorTests {

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [UXRSSStubURLProtocol.self]
        return URLSession(configuration: config)
    }

    @Test("All feed failures surface an error and retry recovers")
    func failedLoadSurfacesErrorThenRecovers() async throws {
        UXRSSStubURLProtocol.reset()
        defer { UXRSSStubURLProtocol.reset() }

        let feedURL = try #require(
            URL(string: "https://www.youtube.com/feeds/videos.xml?channel_id=UCtest123"))
        let suite = "test-rss-ux-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = RSSFeedStore(suiteName: suite)
        await store.addFeed(RSSFeedInfo(title: "Test Feed", feedURL: feedURL))
        let vm = RSSFeedsViewModel(feedStore: store, session: makeSession())

        UXRSSStubURLProtocol.statusCode = 500
        await vm.loadAsync()
        #expect(vm.error != nil)
        #expect(vm.videos.isEmpty)
        #expect(!vm.isLoading)

        UXRSSStubURLProtocol.statusCode = 200
        UXRSSStubURLProtocol.payload = uxRSSXML(videoID: "abc123")
        await vm.loadAsync()
        #expect(vm.error == nil)
        #expect(vm.videos.map(\.id) == ["abc123"])
        #expect(!vm.isLoading)
        #expect(UXRSSStubURLProtocol.requestCount == 2)
    }

    @Test("No active feeds stays on the empty CTA without an error")
    func noActiveFeedsHasNoError() async {
        UXRSSStubURLProtocol.reset()
        defer { UXRSSStubURLProtocol.reset() }

        let suite = "test-rss-ux-empty-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = RSSFeedStore(suiteName: suite)
        let vm = RSSFeedsViewModel(feedStore: store, session: makeSession())

        await vm.loadAsync()
        #expect(vm.error == nil)
        #expect(vm.videos.isEmpty)
        #expect(!vm.isLoading)
        #expect(UXRSSStubURLProtocol.requestCount == 0)
    }
}

// MARK: - App icon setting prep (VX-07)

@Suite("AppSettings alternate app icon")
struct AppSettingsAppIconTests {

    @Test("Defaults to the primary icon")
    func defaultsToPrimaryIcon() {
        #expect(AppSettings().appIconName == nil)
    }

    @Test("Encode/decode round-trip preserves appIconName")
    func roundTripPreservesIconName() throws {
        var original = AppSettings()
        original.appIconName = "AppIcon-Dark"
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(decoded.appIconName == "AppIcon-Dark")
    }

    @Test("Legacy JSON without appIconName decodes to nil and keeps other values")
    func legacyJSONDecodesToDefault() throws {
        let settings = try JSONDecoder().decode(
            AppSettings.self, from: Data(#"{"themeName": "OLED", "playbackSpeed": 1.5}"#.utf8))
        #expect(settings.appIconName == nil)
        #expect(settings.themeName == .oled)
        #expect(settings.playbackSpeed == 1.5)
    }

    @Test("Mismatched appIconName type falls back to nil")
    func mismatchedTypeFallsBack() throws {
        let settings = try JSONDecoder().decode(
            AppSettings.self, from: Data(#"{"appIconName": 123, "playbackSpeed": 1.25}"#.utf8))
        #expect(settings.appIconName == nil)
        #expect(settings.playbackSpeed == 1.25)
    }

    @Test("Interface reset clears the icon selection and leaves other sections alone")
    func interfaceResetClearsIconSelection() {
        var settings = AppSettings()
        settings.appIconName = "AppIcon-Light"
        settings.themeName = .oled
        settings.playbackSpeed = 1.5
        settings.safeModeEnabled = true

        settings.reset(.interface)

        #expect(settings.appIconName == nil)
        #expect(settings.themeName == AppSettings().themeName)
        #expect(settings.playbackSpeed == 1.5)
        #expect(settings.safeModeEnabled)
    }

    @Test("Settings export/import preserves the selected icon")
    func exportImportPreservesIcon() throws {
        var settings = AppSettings()
        settings.appIconName = "AppIcon-Dark"
        let encoded = try SettingsTransferCodec.encodeExport(settings: settings)
        let imported = try SettingsTransferCodec.decodeImport(encoded, preservingPINHash: nil)
        #expect(imported.appIconName == "AppIcon-Dark")
    }
}
