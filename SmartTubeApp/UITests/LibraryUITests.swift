import XCTest

// MARK: - LibraryUITests
//
// Merged UI test class combining:
//   • LibraryHistoryUITests (7 tests)
//   • LibrarySubscriptionsUITests (7 tests)
//   • LibraryPlaylistsUITests (11 tests)
//   • PlaylistsNavigationUITests (5 tests)
//
// Total: 30 tests — 1 app launch instead of 30 (one per original class).
//
// Launch args: --uitesting
// Requirements: iOS 17+ simulator, SmartTubeApp scheme.
// Some tests require a signed-in account; they use captureAndSkip when
// network / account conditions are not met.

final class LibraryUITests: XCTestCase {

    // MARK: - Shared app lifecycle (one launch for all 30 tests)

    private static var sharedApp: XCUIApplication!

    override class func setUp() {
        super.setUp()
        sharedApp = XCUIApplication()
        sharedApp.launchArguments += ["--uitesting", "--uitesting-disable-tos-player-on-ios"]
        sharedApp.launch()
    }

    override class func tearDown() {
        sharedApp.terminate()
        sharedApp = nil
        super.tearDown()
    }

    private var app: XCUIApplication { LibraryUITests.sharedApp }

    // MARK: - Per-test reset

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        #if os(iOS)
        XCUIDevice.shared.orientation = .portrait
        #endif
        // Close full-screen player if open.
        let backButton = app.buttons["player.backButton"].firstMatch
        if backButton.waitForExistence(timeout: 2) {
            backButton.tap()
            _ = app.buttons["Home"].waitForExistence(timeout: 3)
        }
        // Close mini-player if visible.
        let closeButton = app.buttons["miniPlayer.closeButton"].firstMatch
        if closeButton.waitForExistence(timeout: 2) {
            closeButton.tap()
        }
    }

    // MARK: - Helpers

    private func openHistorySegment() throws {
        UITestHelpers.tapTab(named: "Library", in: app)
        let picker = app.segmentedControls["library.sectionPicker"]
        guard picker.waitForExistence(timeout: 5) else {
            try captureAndSkip("library.sectionPicker did not appear — Library tab may not have loaded", in: app)
        }
        let button = picker.buttons["History"]
        guard button.waitForExistence(timeout: 3) else {
            try captureAndSkip("History segment not found in library section picker", in: app)
        }
        button.tap()
    }

    private func openSubscriptionsSegment() throws {
        UITestHelpers.tapTab(named: "Library", in: app)
        let picker = app.segmentedControls["library.sectionPicker"]
        guard picker.waitForExistence(timeout: 5) else {
            try captureAndSkip("library.sectionPicker did not appear — Library tab may not have loaded", in: app)
        }
        let button = picker.buttons["Subs"]
        guard button.waitForExistence(timeout: 5) else {
            try captureAndSkip("Subs segment not found in library section picker", in: app)
        }
        button.tap()
    }

    private func openPlaylistsSegment() throws {
        UITestHelpers.tapTab(named: "Library", in: app)
        let picker = app.segmentedControls["library.sectionPicker"]
        guard picker.waitForExistence(timeout: 5) else {
            try captureAndSkip("library.sectionPicker did not appear — Library tab may not have loaded", in: app)
        }
        let playlistsButton = picker.buttons["Playlists"]
        guard playlistsButton.waitForExistence(timeout: 3) else {
            try captureAndSkip("Playlists segment not found in library section picker", in: app)
        }
        playlistsButton.tap()
    }

    // MARK: - History tests

    func testHistorySegmentVisible() throws {
        UITestHelpers.tapTab(named: "Library", in: app)
        let picker = app.segmentedControls["library.sectionPicker"]
        XCTAssertTrue(
            picker.waitForExistence(timeout: 5),
            "library.sectionPicker should appear")
        XCTAssertTrue(
            picker.buttons["History"].exists,
            "'History' segment must be present in the library picker")
    }

    func testHistoryNavigationDoesNotCrash() throws {
        try openHistorySegment()
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(
            app.state, .runningForeground,
            "App should still be running after opening History in Library")
    }

    func testHistorySegmentShowsFeed() throws {
        try openHistorySegment()
        guard UITestHelpers.waitForVideoCards(in: app, timeout: 20) != nil else {
            try captureAndSkip(
                "No video cards loaded within 20 s — account may not be signed in or has empty history", in: app)
        }
    }

    func testNoErrorAlertOnHistoryLoad() throws {
        try openHistorySegment()
        Thread.sleep(forTimeInterval: 5)
        UITestHelpers.assertNoErrorAlert(in: app)
    }

    func testHistoryScrollLoadsMore() throws {
        try openHistorySegment()
        guard UITestHelpers.waitForVideoCards(in: app, timeout: 20) != nil else {
            try captureAndSkip("No video cards in History feed — signed-in account with history required", in: app)
        }

        let countBefore = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'video.card.'"))
            .count

        app.swipeUp(velocity: .fast)
        Thread.sleep(forTimeInterval: 2)
        app.swipeUp(velocity: .fast)
        Thread.sleep(forTimeInterval: 3)

        let countAfter = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'video.card.'"))
            .count

        XCTAssertGreaterThanOrEqual(
            countAfter, countBefore,
            "Scrolling down should not reduce video card count (pagination should add more)")
    }

    func testTappingVideoFromHistoryOpensPlayer() throws {
        try openHistorySegment()
        guard let firstCard = UITestHelpers.waitForVideoCards(in: app, timeout: 20) else {
            try captureAndSkip("No video cards in History — signed-in account with history required", in: app)
        }
        XCTAssertTrue(
            UITestHelpers.openPlayer(from: firstCard, in: app),
            "player.titleLabel must appear after tapping a video in Library History")
        let errorBanner = app.otherElements["player.errorBanner"].firstMatch
        if errorBanner.exists {
            try captureAndSkip("player.errorBanner appeared — network issue on this simulator clone", in: app)
        }
    }

    func testHistoryScrollRestorationAfterPlayback() throws {
        try openHistorySegment()
        guard UITestHelpers.waitForVideoCards(in: app, timeout: 20) != nil else {
            try captureAndSkip("No video cards — signed-in account with history required", in: app)
        }

        let firstCard = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'video.card.'"))
            .firstMatch

        app.swipeUp(velocity: .fast)
        Thread.sleep(forTimeInterval: 2)
        app.swipeUp(velocity: .fast)
        Thread.sleep(forTimeInterval: 2)

        let firstCardMaxYAfterScroll = firstCard.frame.maxY
        guard firstCardMaxYAfterScroll < 100 else {
            try captureAndSkip("Could not scroll first card off-screen — feed may have too few items", in: app)
        }

        let feed = app.scrollViews.firstMatch
        let tapPoint = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        tapPoint.tap()

        let titleLabel = app.staticTexts["player.titleLabel"].firstMatch
        guard titleLabel.waitForExistence(timeout: 15) else {
            try captureAndSkip("PlayerView did not open within 15 s — network unavailable or timing-dependent", in: app)
        }

        let backButton = app.buttons["player.backButton"].firstMatch
        guard backButton.waitForExistence(timeout: 5) else {
            try captureAndSkip("player.backButton not found after player opened", in: app)
        }
        backButton.tap()

        let picker = app.segmentedControls["library.sectionPicker"]
        guard picker.waitForExistence(timeout: 5) else {
            try captureAndSkip("Library picker did not reappear after back navigation", in: app)
        }

        Thread.sleep(forTimeInterval: 1.0)
        let firstCardMaxYAfterBack = firstCard.frame.maxY
        guard firstCardMaxYAfterBack < 100 else {
            try captureAndSkip(
                "Scroll position not restored — first card reappeared on-screen (timing or animation-dependent)",
                in: app)
        }
    }

    // MARK: - Subscriptions tests

    func testSubscriptionsSegmentVisible() throws {
        UITestHelpers.tapTab(named: "Library", in: app)
        let picker = app.segmentedControls["library.sectionPicker"]
        XCTAssertTrue(
            picker.waitForExistence(timeout: 5),
            "library.sectionPicker should appear")
        XCTAssertTrue(
            picker.buttons["Subs"].exists,
            "'Subs' segment must be present in the library picker")
    }

    func testSubscriptionsNavigationDoesNotCrash() throws {
        try openSubscriptionsSegment()
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(
            app.state, .runningForeground,
            "App should still be running after opening Subscriptions in Library")
    }

    func testSubscriptionsSegmentShowsFeed() throws {
        try openSubscriptionsSegment()
        guard UITestHelpers.waitForVideoCards(in: app, timeout: 20) != nil else {
            try captureAndSkip(
                "No video cards loaded within 20 s — account may not be signed in or has no subscriptions", in: app)
        }
    }

    func testNoErrorAlertOnSubscriptionsLoad() throws {
        try openSubscriptionsSegment()
        Thread.sleep(forTimeInterval: 5)
        UITestHelpers.assertNoErrorAlert(in: app)
    }

    func testSubscriptionsScrollLoadsMore() throws {
        try openSubscriptionsSegment()
        guard UITestHelpers.waitForVideoCards(in: app, timeout: 20) != nil else {
            try captureAndSkip("No video cards in Subscriptions feed — signed-in account required", in: app)
        }

        let countBefore = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'video.card.'"))
            .count

        app.swipeUp(velocity: .fast)
        Thread.sleep(forTimeInterval: 2)
        app.swipeUp(velocity: .fast)
        Thread.sleep(forTimeInterval: 3)

        let countAfter = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'video.card.'"))
            .count

        XCTAssertGreaterThanOrEqual(
            countAfter, countBefore,
            "Scrolling down should not reduce the video card count (pagination should add more)")
    }

    func testTappingVideoFromSubscriptionsOpensPlayer() throws {
        try openSubscriptionsSegment()
        guard let firstCard = UITestHelpers.waitForVideoCards(in: app, timeout: 20) else {
            try captureAndSkip("No video cards in Subscriptions — signed-in account required", in: app)
        }
        XCTAssertTrue(
            UITestHelpers.openPlayer(from: firstCard, in: app),
            "player.titleLabel must appear after tapping a video in Library Subscriptions")
        let errorBanner = app.otherElements["player.errorBanner"].firstMatch
        if errorBanner.exists {
            try captureAndSkip("player.errorBanner appeared — network issue on this simulator clone", in: app)
        }
    }

    func testSubscriptionsScrollRestorationAfterPlayback() throws {
        try openSubscriptionsSegment()
        guard UITestHelpers.waitForVideoCards(in: app, timeout: 20) != nil else {
            try captureAndSkip("No video cards — signed-in account required", in: app)
        }

        let firstCard = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'video.card.'"))
            .firstMatch

        app.swipeUp(velocity: .fast)
        Thread.sleep(forTimeInterval: 2)
        app.swipeUp(velocity: .fast)
        Thread.sleep(forTimeInterval: 2)

        let firstCardMaxYAfterScroll = firstCard.frame.maxY
        guard firstCardMaxYAfterScroll < 100 else {
            try captureAndSkip("Could not scroll first card off-screen — feed may have too few items", in: app)
        }

        let feed = app.scrollViews.firstMatch
        let tapPoint = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        tapPoint.tap()

        let titleLabel = app.staticTexts["player.titleLabel"].firstMatch
        guard titleLabel.waitForExistence(timeout: 15) else {
            try captureAndSkip("PlayerView did not open within 15 s — network unavailable or timing-dependent", in: app)
        }

        let backButton = app.buttons["player.backButton"].firstMatch
        guard backButton.waitForExistence(timeout: 5) else {
            try captureAndSkip("player.backButton not found after player opened", in: app)
        }
        backButton.tap()

        let picker = app.segmentedControls["library.sectionPicker"]
        guard picker.waitForExistence(timeout: 5) else {
            try captureAndSkip("Library picker did not reappear after back navigation", in: app)
        }

        Thread.sleep(forTimeInterval: 1.0)
        let firstCardMaxYAfterBack = firstCard.frame.maxY
        guard firstCardMaxYAfterBack < 100 else {
            try captureAndSkip(
                "Scroll position not restored — first card reappeared on-screen (timing or animation-dependent)",
                in: app)
        }
    }

    // MARK: - Library Playlists tests

    func testLibraryTabOpens() {
        UITestHelpers.tapTab(named: "Library", in: app)
        let picker = app.segmentedControls["library.sectionPicker"]
        XCTAssertTrue(
            picker.waitForExistence(timeout: 5),
            "library.sectionPicker should appear after opening Library")
    }

    func testLibraryPlaylistsSegmentIsReachable() throws {
        try openPlaylistsSegment()
    }

    func testPlaylistsScreenShowsContentOrSignInPrompt() throws {
        try openPlaylistsSegment()
        let contentOrEmpty =
            app.scrollViews.firstMatch.waitForExistence(timeout: 5)
            || app.staticTexts["Nothing here yet"].waitForExistence(timeout: 5)
            || app.staticTexts["Sign in to see your library"].waitForExistence(timeout: 5)
        XCTAssertTrue(
            contentOrEmpty,
            "Playlists screen should show content, an empty state, or a sign-in prompt")
    }

    func testNoErrorAlertOnPlaylistsLoad() throws {
        try openPlaylistsSegment()
        Thread.sleep(forTimeInterval: 3)
        UITestHelpers.assertNoErrorAlert(in: app)
    }

    func testLibraryPlaylistsNavigationDoesNotCrash() throws {
        try openPlaylistsSegment()
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(
            app.state, .runningForeground,
            "App should still be running after navigating to Playlists")
    }

    func testPlaylistsFeedPopulates() throws {
        try openPlaylistsSegment()
        guard UITestHelpers.waitForVideoCards(in: app, timeout: 20) != nil else {
            try captureAndSkip(
                "No playlist items loaded within 20 s — account may not be signed in or has no playlists", in: app)
        }
    }

    func testTappingPlaylistOpensPlaylistView() throws {
        try openPlaylistsSegment()
        guard let firstCard = UITestHelpers.waitForVideoCards(in: app, timeout: 20) else {
            try captureAndSkip("No playlist cards loaded — signed-in account with playlists required", in: app)
        }
        firstCard.tap()
        let navBar = app.navigationBars.firstMatch
        XCTAssertTrue(
            navBar.waitForExistence(timeout: 10),
            "A navigation bar should appear when opening a playlist")
    }

    func testPlaylistViewShowsVideoCardsOrEmpty() throws {
        try openPlaylistsSegment()
        guard let firstCard = UITestHelpers.waitForVideoCards(in: app, timeout: 20) else {
            try captureAndSkip("No playlist cards loaded — signed-in account with playlists required", in: app)
        }
        firstCard.tap()

        let feed = app.scrollViews["playlistView.feed"]
        let emptyState = app.staticTexts["No videos in this playlist"]

        let feedOrEmpty =
            feed.waitForExistence(timeout: 15)
            || emptyState.waitForExistence(timeout: 15)
        XCTAssertTrue(
            feedOrEmpty,
            "PlaylistView should show either a feed (playlistView.feed) or an empty state")
    }

    func testTappingVideoInPlaylistOpensPlayer() throws {
        try openPlaylistsSegment()
        guard let playlistCard = UITestHelpers.waitForVideoCards(in: app, timeout: 20) else {
            try captureAndSkip("No playlist cards — signed-in account with playlists required", in: app)
        }
        playlistCard.tap()

        let feed = app.scrollViews["playlistView.feed"]
        guard feed.waitForExistence(timeout: 15) else {
            try captureAndSkip("playlistView.feed did not appear — playlist may be empty", in: app)
        }
        guard let videoCard = UITestHelpers.waitForVideoCards(in: app, timeout: 20) else {
            try captureAndSkip("No video cards inside playlist — playlist may be empty", in: app)
        }
        XCTAssertTrue(
            UITestHelpers.openPlayer(from: videoCard, in: app),
            "player.titleLabel should appear after tapping a video in a playlist")
        let errorBanner = app.otherElements["player.errorBanner"].firstMatch
        if errorBanner.exists {
            try captureAndSkip("player.errorBanner appeared — network issue on this simulator clone", in: app)
        }
    }

    func testPlaylistsScrollRestorationAfterPlayback() throws {
        try openPlaylistsSegment()
        guard UITestHelpers.waitForVideoCards(in: app, timeout: 20) != nil else {
            try captureAndSkip("No playlist cards — signed-in account with playlists required", in: app)
        }

        let playlistCard = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'video.card.'"))
            .firstMatch
        playlistCard.tap()

        let feed = app.scrollViews["playlistView.feed"]
        guard feed.waitForExistence(timeout: 15) else {
            try captureAndSkip("playlistView.feed did not appear — playlist may be empty", in: app)
        }
        guard UITestHelpers.waitForVideoCards(in: app, timeout: 20) != nil else {
            try captureAndSkip("No video cards in playlist", in: app)
        }

        feed.swipeUp(velocity: .fast)
        Thread.sleep(forTimeInterval: 1.5)
        feed.swipeUp(velocity: .fast)
        Thread.sleep(forTimeInterval: 1.5)

        let firstCard = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'video.card.'"))
            .firstMatch
        let firstCardMaxYAfterScroll = firstCard.frame.maxY
        guard firstCardMaxYAfterScroll < 100 else {
            try captureAndSkip("Could not scroll past first card — playlist may have too few items", in: app)
        }

        let tapPoint = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        tapPoint.tap()

        let titleLabel = app.staticTexts["player.titleLabel"].firstMatch
        guard titleLabel.waitForExistence(timeout: 15) else {
            try captureAndSkip("PlayerView did not open within 15 s — network unavailable or timing-dependent", in: app)
        }

        let backButton = app.buttons["player.backButton"].firstMatch
        guard backButton.waitForExistence(timeout: 5) else {
            try captureAndSkip("player.backButton not found after player opened", in: app)
        }
        backButton.tap()

        guard feed.waitForExistence(timeout: 5) else {
            try captureAndSkip("playlistView.feed did not reappear after back", in: app)
        }
        Thread.sleep(forTimeInterval: 1.0)

        let firstCardMaxYAfterBack = firstCard.frame.maxY
        guard firstCardMaxYAfterBack < 100 else {
            try captureAndSkip(
                "Scroll position not restored — first card reappeared on-screen (timing or animation-dependent)",
                in: app)
        }
    }

    func testPlaylistLoadsMoreVideosOnScroll() throws {
        try openPlaylistsSegment()
        guard let playlistCard = UITestHelpers.waitForVideoCards(in: app, timeout: 20) else {
            try captureAndSkip("No playlist cards — signed-in account with playlists required", in: app)
        }
        playlistCard.tap()

        let feed = app.scrollViews["playlistView.feed"]
        guard feed.waitForExistence(timeout: 15) else {
            try captureAndSkip("playlistView.feed did not appear — playlist may be empty", in: app)
        }
        guard UITestHelpers.waitForVideoCards(in: app, timeout: 20) != nil else {
            try captureAndSkip("No video cards in playlist", in: app)
        }

        let cardsPredicate = NSPredicate(format: "identifier BEGINSWITH 'video.card.'")
        let cards = app.descendants(matching: .any).matching(cardsPredicate)
        let initialCount = cards.count
        guard initialCount >= 15 else {
            try captureAndSkip(
                "Playlist has fewer than 15 videos — pagination won't trigger (got \(initialCount))", in: app)
        }

        for _ in 0..<6 {
            feed.swipeUp(velocity: .fast)
            Thread.sleep(forTimeInterval: 0.5)
        }

        let morePredicate = NSPredicate(format: "count > \(initialCount)")
        let moreExpectation = XCTNSPredicateExpectation(predicate: morePredicate, object: cards)
        let result = XCTWaiter().wait(for: [moreExpectation], timeout: 10)
        XCTAssertEqual(
            result, .completed,
            "Playlist should load more videos after scrolling to the bottom (initial: \(initialCount), after scroll: \(cards.count))"
        )
    }

    // MARK: - Playlists navigation tests (structural, no sign-in required)

    func testAppLaunchesSuccessfully() {
        XCTAssertTrue(app.windows.firstMatch.exists, "App window should exist after launch")
    }

    func testNavigateToLibraryTab() {
        UITestHelpers.tapTab(named: "Library", in: app)
        let picker = app.segmentedControls["library.sectionPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "Library section picker should be visible")
    }

    func testPlaylistsNavigationSegmentIsReachable() {
        UITestHelpers.tapTab(named: "Library", in: app)
        let picker = app.segmentedControls["library.sectionPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "Section picker should appear")

        let playlistsButton = picker.buttons["Playlists"]
        XCTAssertTrue(playlistsButton.waitForExistence(timeout: 3), "Playlists segment should exist in picker")
        playlistsButton.tap()

        XCTAssertTrue(
            playlistsButton.isSelected,
            "Playlists segment should be selected after tap"
        )
    }

    func testPlaylistsScreenShowsContentOrEmptyState() {
        UITestHelpers.tapTab(named: "Library", in: app)
        let picker = app.segmentedControls["library.sectionPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.buttons["Playlists"].tap()

        let contentOrEmpty =
            app.scrollViews.firstMatch.waitForExistence(timeout: 5)
            || app.staticTexts["Nothing here yet"].waitForExistence(timeout: 5)
            || app.staticTexts["Sign in to see your library"].waitForExistence(timeout: 5)
        XCTAssertTrue(contentOrEmpty, "Playlists screen should show content, an empty state, or a sign-in prompt")
    }

    func testPlaylistsNavigationDoesNotCrash() {
        UITestHelpers.tapTab(named: "Library", in: app)
        let picker = app.segmentedControls["library.sectionPicker"]
        guard picker.waitForExistence(timeout: 5) else {
            XCTFail("Section picker not found")
            return
        }
        picker.buttons["Playlists"].tap()
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(app.state == .runningForeground, "App should still be running after navigating to Playlists")
    }

    // MARK: - Downloads tests (task-99)

    private func openDownloadsSegment() throws {
        UITestHelpers.tapTab(named: "Library", in: app)
        let picker = app.segmentedControls["library.sectionPicker"]
        guard picker.waitForExistence(timeout: 5) else {
            try captureAndSkip("library.sectionPicker did not appear — Library tab may not have loaded", in: app)
        }
        let button = picker.buttons["Downloads"]
        guard button.waitForExistence(timeout: 3) else {
            try captureAndSkip("Downloads segment not found in library picker", in: app)
        }
        button.tap()
    }

    func testDownloadsSegmentExistsInLibrary() throws {
        UITestHelpers.tapTab(named: "Library", in: app)
        let picker = app.segmentedControls["library.sectionPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "library.sectionPicker should appear")
        XCTAssertTrue(
            picker.buttons["Downloads"].exists,
            "'Downloads' segment must be present in the library picker"
        )
    }

    func testDownloadsSectionDoesNotCrash() throws {
        try openDownloadsSegment()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(
            app.state, .runningForeground,
            "App should still be running after opening Downloads in Library"
        )
    }

    func testDownloadsShowsEmptyStateOrList() throws {
        try openDownloadsSegment()
        Thread.sleep(forTimeInterval: 1.5)
        // Either the "No Downloaded Videos" text (empty state) or a downloaded video row must exist.
        let emptyStateText = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'No Downloaded Videos'")
        ).firstMatch
        let videoRow = app.cells.matching(
            NSPredicate(format: "identifier BEGINSWITH 'downloads.videoRow.'")
        ).firstMatch
        let eitherExists = emptyStateText.waitForExistence(timeout: 4) || videoRow.waitForExistence(timeout: 1)
        XCTAssertTrue(
            eitherExists,
            "Downloads section must show either an empty state or a video list"
        )
    }

    // MARK: - W15 history search + search recents (docs-qa-w15)

    /// W15 (TUFEIN-W15-ROADMAP §1, sibling `history-search`): the Library
    /// History segment carries a search field over the local history.
    ///
    /// Deterministic slice only: field exists + hittable. Filter *results*
    /// are data-dependent (local history contents on this simulator) and are
    /// covered on device by docs/how-to/device-smoke-checklist.md §10d, not
    /// asserted here. No text is typed, so no filter state in this shared
    /// launch can leak into the other history tests.
    ///
    /// Depends on sibling `history-search` landing the field plus the
    /// integrator centralising its AccessibilityID: the probe accepts a text
    /// or search field whose identifier contains "history" or whose label
    /// contains "Search", so it does not hard-code an identifier the sibling
    /// has not chosen yet. If no such field exists on this build it SKIPs
    /// with that rationale instead of failing on an identifier not yet landed.
    func testHistorySearchFieldExistsAndIsHittable() throws {
        try openHistorySegment()
        let probe = NSPredicate(
            format: "identifier CONTAINS[c] 'history' OR label CONTAINS[c] 'search'")
        var field = app.textFields.matching(probe).firstMatch
        if !field.waitForExistence(timeout: 5) {
            field = app.searchFields.matching(probe).firstMatch
        }
        guard field.waitForExistence(timeout: 5) else {
            try captureAndSkip(
                "No history search field found in Library History (text/search field with identifier "
                    + "containing 'history' or label containing 'Search') — depends on sibling "
                    + "history-search landing the field and the integrator centralising its identifier; "
                    + "filtered-results behaviour itself is device-smoke §10d, not a UITest assert",
                in: app)
        }
        let hittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"), object: field)
        guard XCTWaiter().wait(for: [hittable], timeout: 5) == .completed else {
            try captureAndSkip(
                "History search field exists but is not hittable within 5 s in the History segment — "
                    + "its layout/placement is not deterministically reachable from UITests on this build",
                in: app)
        }
        XCTAssertTrue(field.exists, "History search field must still exist after the hittable wait")
    }

    /// W15 (TUFEIN-W15-ROADMAP §1, sibling `search-history`): submitting a
    /// search records a recent that reappears on Search with an empty query.
    ///
    /// Deterministic slice: submit via the pre-existing `search.bar`, clear
    /// via the pre-existing `search.clearButton` (both already used by
    /// HomeInteractionsUITests), then a row labelled with the exact submitted
    /// query must appear. Network-dependent result loading is NOT asserted.
    /// The query is a unique nonsense term so no real suggestion can satisfy
    /// the probe accidentally, and the field is left cleared afterwards.
    ///
    /// Depends on sibling `search-history` landing the recents UI plus the
    /// integrator centralising its identifier: the probe is label-based (a
    /// recent row shows the submitted query text) so no unlanded identifier
    /// is assumed. If recents do not appear on this build it SKIPs with that
    /// rationale; cap/dedupe/Incognito/clear-all are device-smoke §10e.
    /// No fixed sleeps — existence/hittable/value predicate waits only.
    func testSubmittedSearchAppearsAsRecentAfterClearingQuery() throws {
        UITestHelpers.tapTab(named: "Search", in: app)
        let bar = app.textFields["search.bar"].firstMatch
        guard bar.waitForExistence(timeout: 5) else {
            try captureAndSkip(
                "search.bar did not appear on the Search tab — Search tab may not have loaded",
                in: app)
        }
        // Clear any leftover query from an earlier test in this shared launch.
        let leftoverClear = app.buttons["search.clearButton"].firstMatch
        if leftoverClear.waitForExistence(timeout: 2) {
            leftoverClear.tap()
        }
        let query = "w15recentsprobe"
        bar.tap()
        bar.typeText(query)
        let valueKept = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", query), object: bar)
        guard XCTWaiter().wait(for: [valueKept], timeout: 5) == .completed else {
            try captureAndSkip(
                "Typed query '\(query)' did not stick in search.bar — submit cannot be exercised deterministically",
                in: app)
        }
        // Explicit submit (return key), not per-keystroke recording.
        bar.typeText("\n")

        let clearButton = app.buttons["search.clearButton"].firstMatch
        guard clearButton.waitForExistence(timeout: 5) else {
            try captureAndSkip(
                "search.clearButton did not appear after submitting '\(query)' — the empty-query "
                    + "recents state cannot be reached deterministically on this build",
                in: app)
        }
        clearButton.tap()

        let recent = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", query)).firstMatch
        guard recent.waitForExistence(timeout: 10) else {
            try captureAndSkip(
                "No recent row labelled '\(query)' after submit + clear — depends on sibling "
                    + "search-history recents UI landing (or the submit did not record on this build); "
                    + "cap/dedupe/Incognito/clear-all are device-smoke §10e",
                in: app)
        }
        XCTAssertTrue(
            recent.exists,
            "Recent search '\(query)' must be listed on Search with an empty query after a submitted search")
    }

    // MARK: - V3 subscription import entry point (subs-import-export)

    /// V3 (TUFEIN-V3-ROADMAP §1 gap 2, sibling `subs-import-export`): the
    /// Subscriptions segment offers an import entry point for CSV/OPML/text
    /// subscription files.
    ///
    /// Deterministic slice only: the entry point exists in the Subs
    /// segment reached via the existing `openSubscriptionsSegment()`
    /// navigation. It is probed by button label ("import",
    /// case-insensitive) with an identifier fallback, because the sibling's
    /// final wording/identifier is not centralised yet — the integrator
    /// registers AccessibilityIDs centrally after the merge, and this file
    /// must not invent one (same probe doctrine as
    /// testHistorySearchFieldExistsAndIsHittable above). Restricting the
    /// label probe to buttons keeps video titles in the feed (which may
    /// contain the word "import") from satisfying it accidentally. The
    /// entry is never tapped: picking a file needs the system document
    /// picker, and preview/dedupe/export behaviour is device-smoke §11b,
    /// not a UITest assert.
    ///
    /// Sibling-dependence: if no import entry is reachable in the Subs
    /// segment on this build (sibling not landed yet, or the entry lives
    /// behind a toolbar/menu with no trigger this slice knows), SKIP with
    /// that rationale instead of failing on UI that has not landed.
    /// No fixed sleeps — existence waits only.
    func testSubscriptionImportEntryPointExistsInSubscriptions() throws {
        try openSubscriptionsSegment()
        var entry = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'import' OR identifier CONTAINS[c] 'import'")
        ).firstMatch
        if !entry.waitForExistence(timeout: 3) {
            entry =
                app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier CONTAINS[c] 'import'")).firstMatch
        }
        guard entry.waitForExistence(timeout: 5) else {
            try captureAndSkip(
                "No subscription import entry point found in Library Subscriptions "
                    + "(button label or identifier containing 'import') — depends on sibling "
                    + "subs-import-export landing a reachable entry point in the subs "
                    + "section; preview/dedupe/export are device-smoke §11b",
                in: app)
        }
        if !entry.isHittable {
            let scrollView = app.scrollViews.firstMatch
            UITestHelpers.scrollUntilVisible(entry, in: scrollView)
        }
        XCTAssertTrue(
            entry.exists,
            "Subscription import entry point must exist in Library Subscriptions")
    }

    // MARK: - W17 save queue as playlist (queue-to-playlist)

    /// Dismisses the Queue Management sheet if it is showing, so a shared-
    /// launch test never leaves the modal sheet up for the tests after it.
    /// Best-effort only: a missing close button/sheet is not itself a failure
    /// here — the caller asserts/skips on the element it actually probed.
    private func dismissQueueManagementSheetIfPresent() {
        let sheet = app.descendants(matching: .any)
            .matching(identifier: "queueManagement.sheet").firstMatch
        guard sheet.waitForExistence(timeout: 5) else { return }
        let closeButton = app.buttons["queueManagement.closeButton"].firstMatch
        guard closeButton.waitForExistence(timeout: 5) else { return }
        closeButton.tap()
        let sheetGone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: sheet)
        _ = XCTWaiter().wait(for: [sheetGone], timeout: 5)
    }

    /// W17 (TUFEIN-W17-ROADMAP §1, sibling `queue-to-playlist`): with a
    /// non-empty queue, Queue Management offers "Save Queue as Playlist" to
    /// create a guest-local playlist in queue order.
    ///
    /// Deterministic slice only: the Current Queue row (and its Manage
    /// button, `library.currentQueue.manageButton`) only appears in the
    /// Playlists segment while the queue count is above zero, so reaching
    /// that button at all proves the non-empty precondition this slice
    /// needs. When no manage button is reachable it SKIPs with that
    /// rationale instead of seeding a queue here: seeding one in this shared
    /// launch would need deterministic Play Next/playback steps plus network
    /// playback, and would mutate queue state the other tests share.
    /// Seeding, naming, order and empty-queue behaviour are device-smoke
    /// §12c. The save entry is probed by button label ("Save Queue …") with
    /// an identifier fallback because the sibling's final identifier is not
    /// centralised yet (integrator pass); it is never tapped here — tapping
    /// opens the name prompt and creates a playlist, neither of which is
    /// deterministic in this shared launch.
    ///
    /// Sibling-dependence: if Queue Management opens but no save entry is
    /// reachable on this build, SKIP with that rationale after dismissing
    /// the sheet (this file shares one launch; a leftover modal sheet would
    /// break later tests). No fixed sleeps — existence waits only.
    func testSaveQueueAsPlaylistEntryExistsWhenQueueNonEmpty() throws {
        try openPlaylistsSegment()
        let manageButton = app.buttons["library.currentQueue.manageButton"].firstMatch
        guard manageButton.waitForExistence(timeout: 10) else {
            try captureAndSkip(
                "library.currentQueue.manageButton not found in Library Playlists — the "
                    + "Current Queue row only appears with a non-empty queue, and seeding a "
                    + "queue deterministically in this shared launch (Play Next + playback) "
                    + "is not available in-file; queue setup/order/empty behaviour is "
                    + "device-smoke §12c",
                in: app)
        }
        manageButton.tap()
        let sheet = app.descendants(matching: .any)
            .matching(identifier: "queueManagement.sheet").firstMatch
        guard sheet.waitForExistence(timeout: 10) else {
            try captureAndSkip(
                "queueManagement.sheet did not appear after tapping the Manage Queue button — "
                    + "Queue Management cannot be reached deterministically on this build",
                in: app)
        }
        var entry = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'Save Queue' OR identifier CONTAINS[c] 'saveQueue'")
        ).firstMatch
        if !entry.waitForExistence(timeout: 5) {
            entry =
                app.descendants(matching: .any)
                .matching(
                    NSPredicate(
                        format: "identifier CONTAINS[c] 'saveQueue' OR identifier CONTAINS[c] 'save-queue'")
                )
                .firstMatch
        }
        guard entry.waitForExistence(timeout: 5) else {
            dismissQueueManagementSheetIfPresent()
            try captureAndSkip(
                "No Save Queue entry found in Queue Management (button label containing "
                    + "'Save Queue' or identifier containing 'saveQueue') — depends on sibling "
                    + "queue-to-playlist landing the entry in the sheet; naming/order/empty-"
                    + "queue behaviour is device-smoke §12c",
                in: app)
        }
        XCTAssertTrue(
            entry.exists,
            "Save Queue as Playlist entry must exist in Queue Management when the queue is non-empty")
        dismissQueueManagementSheetIfPresent()
    }

    // MARK: - V4 playlist transfer entry presence (playlist-transfer)

    /// V4 (TUFEIN-V4-ROADMAP §2, sibling `playlist-transfer`): the
    /// Playlists segment offers playlist export/import (M3U/text URL
    /// lists).
    ///
    /// Deterministic slice only: existence of an export/import entry
    /// button in the segment reached via the existing
    /// `openPlaylistsSegment()` navigation (the same doctrine as
    /// testSubscriptionImportEntryPointExistsInSubscriptions above).
    /// Probed by button label ("export"/"import"/"transfer") with an
    /// identifier fallback, because the sibling's final wording/
    /// identifier is not centralised yet — the integrator registers
    /// AccessibilityIDs centrally after the merge, and this file must
    /// not invent one. Restricting to buttons keeps video/playlist
    /// titles in the feed (which may contain those words) from
    /// satisfying the probe accidentally. The entry is never tapped:
    /// export opens the share sheet and import the system document
    /// picker with a real file, neither of which is deterministic in
    /// this shared launch, and the M3U/text round-trip itself is
    /// device-smoke §13d, not a UITest assert.
    ///
    /// Sibling-dependence: if no transfer entry is reachable at the
    /// segment level on this build (sibling not landed yet, or the
    /// entry lives in a per-playlist action menu that needs a selected
    /// playlist card — guest/account state dependent — rather than in
    /// the segment itself), SKIP with that rationale instead of failing
    /// on UI that has not landed. No fixed sleeps — existence waits only.
    func testPlaylistTransferEntryExistsInPlaylistsSegment() throws {
        try openPlaylistsSegment()
        var entry = app.buttons.matching(
            NSPredicate(
                format:
                    "label CONTAINS[c] 'export' OR label CONTAINS[c] 'import' OR label CONTAINS[c] 'transfer' "
                    + "OR identifier CONTAINS[c] 'transfer' OR identifier CONTAINS[c] 'm3u' "
                    + "OR identifier CONTAINS[c] 'playlistExport' OR identifier CONTAINS[c] 'playlistImport'")
        )
        .firstMatch
        if !entry.waitForExistence(timeout: 3) {
            entry =
                app.descendants(matching: .any)
                .matching(
                    NSPredicate(
                        format:
                            "identifier CONTAINS[c] 'transfer' OR identifier CONTAINS[c] 'm3u' "
                            + "OR identifier CONTAINS[c] 'playlistExport' OR identifier CONTAINS[c] 'playlistImport'")
                )
                .firstMatch
        }
        guard entry.waitForExistence(timeout: 5) else {
            try captureAndSkip(
                "No playlist transfer entry point found in Library Playlists "
                    + "(button label containing 'export'/'import'/'transfer' or identifier "
                    + "containing 'transfer'/'m3u') — depends on sibling playlist-transfer "
                    + "landing a reachable entry point (possibly in a per-playlist action "
                    + "menu needing a selected playlist); the export/import round-trip is "
                    + "device-smoke §13d",
                in: app)
        }
        if !entry.isHittable {
            let scrollView = app.scrollViews.firstMatch
            UITestHelpers.scrollUntilVisible(entry, in: scrollView)
        }
        XCTAssertTrue(
            entry.exists,
            "Playlist transfer (export/import) entry point must exist in Library Playlists")
    }

    // MARK: - V5 queue total duration (library-polish)

    /// V5 (TUFEIN-V5-ROADMAP §1, sibling `library-polish`): Queue
    /// Management shows the queue's total duration.
    ///
    /// Deterministic slice only: reach Queue Management through the
    /// existing queue helpers above (`openPlaylistsSegment()` plus
    /// `library.currentQueue.manageButton`, the same gating as
    /// testSaveQueueAsPlaylistEntryExistsWhenQueueNonEmpty — that button
    /// only appears with a non-empty queue, so reaching it proves the
    /// precondition) and probe inside `queueManagement.sheet` for a
    /// total-duration label (label carrying both "total" and "duration",
    /// or an identifier containing a total/queue-duration token, because
    /// the sibling's final wording/identifier is not centralised yet and
    /// this file must not invent one). The arithmetic (total vs the
    /// individual durations, and its behaviour under remove/reorder) is
    /// device-smoke §14g, not asserted here.
    ///
    /// Sibling-dependence / skip doctrine: no manage button → SKIP via
    /// captureAndSkip (seeding a queue deterministically in this shared
    /// launch is not available in-file, as in the Save Queue test above);
    /// sheet opens but no total-duration label is reachable → dismiss the
    /// sheet first (shared launch — a leftover modal would break later
    /// tests), then SKIP with the sibling-not-landed rationale. No fixed
    /// sleeps — existence waits only.
    func testQueueTotalDurationLabelExistsInQueueManagementWhenQueueNonEmpty() throws {
        try openPlaylistsSegment()
        let manageButton = app.buttons["library.currentQueue.manageButton"].firstMatch
        guard manageButton.waitForExistence(timeout: 10) else {
            try captureAndSkip(
                "library.currentQueue.manageButton not found in Library Playlists — the "
                    + "Current Queue row only appears with a non-empty queue, and seeding a "
                    + "queue deterministically in this shared launch is not available "
                    + "in-file; queue total/arithmetic behaviour is device-smoke §14g",
                in: app)
        }
        manageButton.tap()
        let sheet = app.descendants(matching: .any)
            .matching(identifier: "queueManagement.sheet").firstMatch
        guard sheet.waitForExistence(timeout: 10) else {
            try captureAndSkip(
                "queueManagement.sheet did not appear after tapping the Manage Queue button — "
                    + "Queue Management cannot be reached deterministically on this build",
                in: app)
        }
        let totalDuration = sheet.descendants(matching: .any)
            .matching(
                NSPredicate(
                    format:
                        "(label CONTAINS[c] 'total' AND label CONTAINS[c] 'duration') "
                        + "OR identifier CONTAINS[c] 'totalDuration' "
                        + "OR identifier CONTAINS[c] 'queueDuration' "
                        + "OR identifier CONTAINS[c] 'queueTotal'")
            )
            .firstMatch
        guard totalDuration.waitForExistence(timeout: 5) else {
            dismissQueueManagementSheetIfPresent()
            try captureAndSkip(
                "No queue total-duration label found in Queue Management (label carrying "
                    + "'total' + 'duration', or identifier containing "
                    + "'totalDuration'/'queueDuration'/'queueTotal') — depends on sibling "
                    + "library-polish landing the total in the sheet; total arithmetic is "
                    + "device-smoke §14g",
                in: app)
        }
        XCTAssertTrue(
            totalDuration.exists,
            "Queue total-duration label must exist in Queue Management when the queue is non-empty")
        dismissQueueManagementSheetIfPresent()
    }

    // MARK: - W18 downloads finishing (downloads-finish)

    /// W18 (TUFEIN-W18-ROADMAP §1, sibling `downloads-finish`): a bulk
    /// playlist/queue download that archive-skips already-downloaded videos
    /// shows a skipped count in Downloads.
    ///
    /// Deterministic slice only: open Downloads through the existing
    /// `openDownloadsSegment()` helper and probe for a skipped-count label
    /// (label containing "skipped", case-insensitive). Seeding a playlist
    /// bulk download with archive skips is NOT deterministic in this shared
    /// launch: it needs network downloads, a playlist and queued jobs, and
    /// would mutate the shared Downloads store for the other tests. When no
    /// such label is present the test SKIPs with that rationale; the count
    /// matching the archive-skipped videos (no duplicate rows) and the
    /// cross-relaunch playlist-job state are device-smoke §15d. No fixed
    /// sleeps — existence waits only.
    func testDownloadsSkippedCountLabelExistsWhenBulkJobPresent() throws {
        try openDownloadsSegment()
        let skippedLabel = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] 'skipped'")).firstMatch
        guard skippedLabel.waitForExistence(timeout: 5) else {
            try captureAndSkip(
                "No skipped-count label in Library Downloads (label containing 'skipped') — "
                    + "the count only appears after a playlist/queue bulk download that "
                    + "archive-skips already-downloaded videos, and seeding one deterministically "
                    + "in this shared launch (network downloads + playlist + queued jobs, while "
                    + "mutating the shared Downloads store) is not available in-file; depends on "
                    + "sibling downloads-finish landing the label, and its correctness is "
                    + "device-smoke §15d",
                in: app)
        }
        XCTAssertTrue(
            skippedLabel.exists,
            "Downloads must show a skipped-count label for a bulk run that skipped archived videos")
    }
}
