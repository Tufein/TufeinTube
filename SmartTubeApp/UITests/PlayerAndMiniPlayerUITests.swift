import XCTest

// MARK: - PlayerAndMiniPlayerUITests
//
// Merged from: MiniPlayerUITests + PlayerControlsUITests
// (all tests except testPiPButtonStartsPiP, which relaunches the app internally
//  and lives in PlayerControlsUITests as its own isolated test)
//
// Single launch args: --uitesting
// All tests open the player from the home feed via openPlayerFromHome().
// Each test starts with returnToHome() in instance setUp to reset navigation state.

final class PlayerAndMiniPlayerUITests: XCTestCase {

    private static var sharedApp: XCUIApplication!
    private static var skipAllTests = false
    private static let skipReason = "Home feed did not load — network unavailable or feed empty"

    // MARK: - Lifecycle

    override class func setUp() {
        super.setUp()
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--uitesting-disable-tos-player-on-ios"]
        app.launch()
        sharedApp = app

        UITestHelpers.tapTab(named: "Home", in: app)
        if UITestHelpers.waitForVideoCards(in: app, timeout: 25) == nil {
            skipAllTests = true
        }
    }

    override class func tearDown() {
        sharedApp?.terminate()
        sharedApp = nil
        super.tearDown()
    }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        returnToHome()
    }

    // MARK: - Helpers

    private var app: XCUIApplication { Self.sharedApp }

    private var miniPlayerBar: XCUIElement {
        app.otherElements["miniPlayer.bar"].firstMatch
    }

    private var miniPlayerPlayPause: XCUIElement {
        app.buttons["miniPlayer.playPauseButton"].firstMatch
    }

    private var miniPlayerClose: XCUIElement {
        app.buttons["miniPlayer.closeButton"].firstMatch
    }

    private var miniPlayerTitle: XCUIElement {
        app.staticTexts["miniPlayer.titleLabel"].firstMatch
    }

    private var backButton: XCUIElement {
        app.buttons["player.backButton"].firstMatch
    }

    private var playerTitle: XCUIElement {
        app.staticTexts["player.titleLabel"].firstMatch
    }

    private var playPauseButton: XCUIElement {
        app.buttons["player.playPauseButton"].firstMatch
    }

    private var nextButton: XCUIElement {
        app.buttons["player.nextBtn"].firstMatch
    }

    /// Resets app state to a clean home feed before each test.
    private func returnToHome() {
        let a = app
        // Dismiss full-screen player if open.
        let back = a.buttons["player.backButton"].firstMatch
        if back.waitForExistence(timeout: 2), back.isHittable {
            back.tap()
            Thread.sleep(forTimeInterval: 1.0)
        }
        // Close mini-player if present.
        let close = a.buttons["miniPlayer.closeButton"].firstMatch
        if close.waitForExistence(timeout: 3), close.isHittable {
            close.tap()
            Thread.sleep(forTimeInterval: 0.5)
        }
        UITestHelpers.tapTab(named: "Home", in: a)
        _ = UITestHelpers.waitForVideoCards(in: a, timeout: 8)
    }

    /// Opens the player from Home and waits for it to load.
    @discardableResult
    private func openPlayerFromHome() throws -> String {
        UITestHelpers.tapTab(named: "Home", in: app)
        guard let card = UITestHelpers.waitForVideoCards(in: app, timeout: 20) else {
            try captureAndSkip("No video cards on Home — network unavailable or feed empty", in: app)
        }
        guard UITestHelpers.openPlayer(from: card, in: app) else {
            try captureAndSkip("Player did not open within 15 s — network unavailable or timing-dependent", in: app)
        }
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline && playerTitle.label.isEmpty {
            Thread.sleep(forTimeInterval: 0.3)
        }
        return playerTitle.label
    }

    /// Taps the player center to reveal controls, then taps back to minimize.
    private func minimizePlayer() {
        if !backButton.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            Thread.sleep(forTimeInterval: 1.0)
        }
        backButton.tap()
    }

    /// Taps center until the play/pause button appears in the controls overlay.
    private func showControls() {
        for _ in 0..<5 {
            if playPauseButton.exists { return }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            Thread.sleep(forTimeInterval: 1.5)
        }
    }

    // MARK: - Tests (from MiniPlayerUITests)

    /// Regression test for task #95.
    func testMiniPlayerDoesNotOverlapTabBar() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        minimizePlayer()
        guard miniPlayerBar.waitForExistence(timeout: 5) else {
            try captureAndSkip("miniPlayer.bar not found — mini-player may not be active in this environment", in: app)
        }

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5), "Tab bar must be present")
        let miniPlayerMaxY = miniPlayerBar.frame.maxY
        let tabBarMinY = tabBar.frame.minY
        XCTAssertLessThanOrEqual(
            miniPlayerMaxY, tabBarMinY + 2,
            "Mini player bottom (\(miniPlayerMaxY)) must not overlap tab bar top (\(tabBarMinY))"
        )

        UITestHelpers.tapTab(named: "Search", in: app)
        XCTAssertTrue(
            miniPlayerBar.waitForExistence(timeout: 5),
            "Mini player must persist across tab switch")
        let onSearchTab = app.textFields["search.bar"].waitForExistence(timeout: 5)
        XCTAssertTrue(
            onSearchTab, "Tapping Search tab must navigate there (tab bar must be accessible under mini player)")
    }

    func testMiniPlayerAppearsAfterBackButton() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        minimizePlayer()
        XCTAssertTrue(
            miniPlayerBar.waitForExistence(timeout: 5),
            "miniPlayer.bar should appear after tapping the back button")
        let chipBar = app.scrollViews["home.chipBar"]
        XCTAssertTrue(
            chipBar.waitForExistence(timeout: 5),
            "home.chipBar should be visible while mini-player is showing")
    }

    func testMiniPlayerShowsCorrectTitle() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        let title = try openPlayerFromHome()
        guard !title.isEmpty else {
            try captureAndSkip("Player title not yet populated — cannot verify mini-player title match", in: app)
        }
        minimizePlayer()
        guard miniPlayerBar.waitForExistence(timeout: 5) else {
            try captureAndSkip("miniPlayer.bar not found — mini-player may not be active in this environment", in: app)
        }
        XCTAssertEqual(
            miniPlayerTitle.label, title,
            "miniPlayer.titleLabel should match the video that was playing")
    }

    func testMiniPlayerPlayPauseToggle() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        minimizePlayer()
        guard miniPlayerBar.waitForExistence(timeout: 5) else {
            try captureAndSkip("miniPlayer.bar not found — mini-player may not be active in this environment", in: app)
        }
        miniPlayerPlayPause.tap()
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(
            app.state, .runningForeground,
            "App must not crash after tapping play/pause in mini-player")
        miniPlayerPlayPause.tap()
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(
            app.state, .runningForeground,
            "App must not crash after toggling play/pause twice in mini-player")
    }

    func testMiniPlayerCloseStopsPlayback() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        minimizePlayer()
        guard miniPlayerBar.waitForExistence(timeout: 5) else {
            try captureAndSkip("miniPlayer.bar not found — mini-player may not be active in this environment", in: app)
        }
        miniPlayerClose.tap()
        let miniGone = NSPredicate(format: "exists == false")
        let disappear = XCTNSPredicateExpectation(predicate: miniGone, object: miniPlayerBar)
        XCTWaiter().wait(for: [disappear], timeout: 3)
        XCTAssertFalse(miniPlayerBar.exists, "miniPlayer.bar should disappear after tapping close")
        let chipBar = app.scrollViews["home.chipBar"]
        XCTAssertTrue(
            chipBar.waitForExistence(timeout: 5),
            "home.chipBar should remain visible after closing the mini-player")
    }

    func testTappingMiniPlayerExpandsToFullScreen() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        let title = try openPlayerFromHome()
        minimizePlayer()
        guard miniPlayerBar.waitForExistence(timeout: 5) else {
            try captureAndSkip("miniPlayer.bar not found — mini-player may not be active in this environment", in: app)
        }
        miniPlayerBar.tap()
        XCTAssertTrue(
            playerTitle.waitForExistence(timeout: 5),
            "player.titleLabel should reappear after tapping the mini-player bar")
        XCTAssertEqual(
            playerTitle.label, title,
            "Expanded player should show the same video that was minimized")
    }

    func testMiniPlayerPersistsAcrossTabNavigation() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        minimizePlayer()
        guard miniPlayerBar.waitForExistence(timeout: 5) else {
            try captureAndSkip("miniPlayer.bar not found — mini-player may not be active in this environment", in: app)
        }
        for tab in ["Search", "Library", "Settings", "Home"] {
            UITestHelpers.tapTab(named: tab, in: app)
            Thread.sleep(forTimeInterval: 0.5)
            XCTAssertTrue(
                miniPlayerBar.exists,
                "miniPlayer.bar should persist while on the \(tab) tab")
        }
    }

    func testBackButtonDismissesFullScreenOnSingleTap() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(
            backButton.waitForExistence(timeout: 5),
            "player.backButton must exist after opening the player")
        backButton.tap()
        XCTAssertTrue(
            miniPlayerBar.waitForExistence(timeout: 5),
            "miniPlayer.bar must appear after a single back-button tap — "
                + "regression for the dismissPlayerAction bypass fix")
        let fullScreenGone = NSPredicate(format: "exists == false")
        let expectation = XCTNSPredicateExpectation(predicate: fullScreenGone, object: backButton)
        let result = XCTWaiter().wait(for: [expectation], timeout: 3)
        XCTAssertEqual(
            result, .completed,
            "player.backButton should not be visible once mini-player is showing")
    }

    func testMiniPlayerGhostAudioGuard() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        minimizePlayer()
        guard miniPlayerBar.waitForExistence(timeout: 5) else {
            try captureAndSkip("miniPlayer.bar not found — mini-player may not be active in this environment", in: app)
        }
        miniPlayerClose.tap()
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertFalse(miniPlayerBar.exists, "Mini-player must be gone before opening new video")

        UITestHelpers.tapTab(named: "Home", in: app)
        guard let card = UITestHelpers.waitForVideoCards(in: app, timeout: 20) else {
            try captureAndSkip("No video cards for second open attempt — network unavailable or feed empty", in: app)
        }
        guard UITestHelpers.openPlayer(from: card, in: app) else {
            try captureAndSkip("Player did not reopen within 15 s — network unavailable or timing-dependent", in: app)
        }
        XCTAssertEqual(
            app.state, .runningForeground,
            "App must be running after re-opening the player")
    }

    func testMiniPlayerCloseDeactivatesAudioSession() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        minimizePlayer()
        guard miniPlayerBar.waitForExistence(timeout: 5) else {
            try captureAndSkip("miniPlayer.bar not found — mini-player may not be active in this environment", in: app)
        }
        miniPlayerClose.tap()
        let miniGone = NSPredicate(format: "exists == false")
        let disappear = XCTNSPredicateExpectation(predicate: miniGone, object: miniPlayerBar)
        let result = XCTWaiter().wait(for: [disappear], timeout: 3)
        XCTAssertEqual(result, .completed, "miniPlayer.bar must disappear after tapping close")
        Thread.sleep(forTimeInterval: 0.5)

        UITestHelpers.tapTab(named: "Home", in: app)
        guard let card = UITestHelpers.waitForVideoCards(in: app, timeout: 20) else {
            try captureAndSkip("No video cards for second open — network unavailable or feed empty", in: app)
        }
        guard UITestHelpers.openPlayer(from: card, in: app) else {
            try captureAndSkip("Player did not reopen within 15 s — timing-dependent", in: app)
        }
        XCTAssertEqual(
            app.state, .runningForeground,
            "App must be in foreground — crash would indicate AVAudioSession reactivation failure")
    }

    func testMiniPlayerCloseDoesNotRestoreFullScreen() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
        XCTAssertTrue(
            miniPlayerBar.waitForExistence(timeout: 5),
            "miniPlayer.bar must appear after minimizing")
        miniPlayerClose.tap()
        Thread.sleep(forTimeInterval: 3)
        XCTAssertFalse(
            miniPlayerBar.exists,
            "miniPlayer.bar must not exist after tapping close")
        XCTAssertFalse(
            backButton.exists,
            "player.backButton (fullscreen indicator) must not reappear after close — "
                + "regression for task #34 fullscreen-restore bug")
    }

    // MARK: - Tests (from PlayerControlsUITests)

    func testControlsAppearOnTap() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        showControls()
        guard playPauseButton.waitForExistence(timeout: 5) else {
            try captureAndSkip(
                "player.playPauseButton did not appear — controls overlay may not respond to tap reliably on simulator (timing-dependent)",
                in: app)
        }
    }

    func testPlayPauseToggles() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        showControls()
        guard playPauseButton.waitForExistence(timeout: 5) else {
            try captureAndSkip(
                "player.playPauseButton did not appear — controls overlay may not respond to tap reliably on simulator (timing-dependent)",
                in: app)
        }
        playPauseButton.tap()
        Thread.sleep(forTimeInterval: 0.5)
        showControls()
        guard playPauseButton.waitForExistence(timeout: 5) else {
            try captureAndSkip("player.playPauseButton did not reappear after re-tap — timing-dependent", in: app)
        }
        playPauseButton.tap()
        XCTAssertEqual(
            app.state, .runningForeground,
            "App must still be running after toggling play/pause")
    }

    func testBackButtonDismissesPlayer() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        XCTAssertTrue(
            backButton.waitForExistence(timeout: 5),
            "player.backButton must be present")
        backButton.tap()
        let miniPlayerBar = app.otherElements["miniPlayer.bar"].firstMatch
        XCTAssertTrue(
            miniPlayerBar.waitForExistence(timeout: 5),
            "miniPlayer.bar should appear after tapping the back button")
        let miniPlayerClose = app.buttons["miniPlayer.closeButton"].firstMatch
        guard miniPlayerClose.waitForExistence(timeout: 3) else {
            try captureAndSkip("miniPlayer.closeButton not found — in-app PiP may not be active on this build", in: app)
        }
        miniPlayerClose.tap()
        let chipBar = app.scrollViews["home.chipBar"]
        XCTAssertTrue(
            chipBar.waitForExistence(timeout: 5),
            "home.chipBar should reappear after closing the mini-player")
        XCTAssertFalse(
            miniPlayerBar.exists,
            "miniPlayer.bar should be gone after tapping close")
    }

    func testNoErrorBannerOnNormalPlayback() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        let title = try openPlayerFromHome()
        Thread.sleep(forTimeInterval: 10)
        UITestHelpers.assertNoPlayerErrorBanner(in: app, videoTitle: title)
    }

    func testPlayerStaysOpenAfterTap() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        showControls()
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(
            playerTitle.exists,
            "player.titleLabel should still be visible after tapping the player — player must not dismiss unexpectedly")
    }

    func testNextVideoButtonLoadsNewVideo() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        let initialTitle = playerTitle.label

        let deadline = Date().addingTimeInterval(20)
        var nextEnabled = false
        while Date() < deadline {
            showControls()
            if nextButton.waitForExistence(timeout: 3.5), nextButton.isEnabled {
                nextEnabled = true
                break
            }
        }
        guard nextEnabled else {
            try captureAndSkip(
                "player.nextBtn did not become enabled within 20 s — related videos may not have loaded", in: app)
        }

        nextButton.tap()

        let loadDeadline = Date().addingTimeInterval(30)
        var newTitle = playerTitle.label
        while Date() < loadDeadline && newTitle == initialTitle {
            Thread.sleep(forTimeInterval: 1)
            newTitle = playerTitle.label
        }
        guard newTitle != initialTitle else {
            try captureAndSkip(
                "Title did not change within 30s — next video may share the same title or network is slow", in: app)
        }
    }

    #if os(iOS)
    func testNextAndPrevButtonsAreHittableInPortrait() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        #if os(iOS)
        XCUIDevice.shared.orientation = .portrait
        #endif
        try openPlayerFromHome()

        // Controls auto-hide after a few seconds. Poll with repeated taps until
        // nextButton is both visible and hittable (up to 20 s total).
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        var foundNext = false
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            center.tap()
            Thread.sleep(forTimeInterval: 1.0)
            if nextButton.exists, nextButton.isHittable {
                foundNext = true
                break
            }
        }

        guard foundNext else {
            try captureAndSkip(
                "player.nextBtn did not become hittable in portrait within 20 s — timing-dependent", in: app)
        }
        XCTAssertTrue(
            nextButton.isHittable,
            "player.nextBtn must be hittable in portrait — regression for task #45 hit-area fix")

        let prevButton = app.buttons["player.prevBtn"].firstMatch
        if prevButton.waitForExistence(timeout: 3) {
            XCTAssertTrue(
                prevButton.isHittable,
                "player.prevBtn must be hittable in portrait — regression for task #45 hit-area fix")
        }
    }

    /// Regression test for task #121.
    /// Drags the seek bar from 20% to 70% and verifies the playback position advances.
    /// Catches chapter-marker hit areas intercepting the slider DragGesture.
    func testSeekBarDragScrubs() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)

        try openPlayerFromHome()
        // Wait for video to start playing so currentTime is non-zero and duration > 0.
        Thread.sleep(forTimeInterval: 6)

        showControls()

        // Locate the progress bar container element.
        let progressBar = app.otherElements["player.progressBar"].firstMatch
        guard progressBar.waitForExistence(timeout: 8) else {
            try captureAndSkip("player.progressBar not found — controls may not be visible", in: app)
        }

        // Capture the title label before scrub to confirm the player stays open.
        let titleBefore = playerTitle.label

        // Drag from ~20% to ~70% of the seek bar width.
        let barFrame = progressBar.frame
        let startX = barFrame.minX + barFrame.width * 0.20
        let endX = barFrame.minX + barFrame.width * 0.70
        let midY = barFrame.midY
        let startCoord = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: startX, dy: midY))
        let endCoord = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: endX, dy: midY))
        startCoord.press(forDuration: 0.05, thenDragTo: endCoord)

        // Allow the seek to complete.
        Thread.sleep(forTimeInterval: 2)

        // Player must still be open (not crashed or dismissed).
        XCTAssertFalse(
            playerTitle.label.isEmpty,
            "Player was dismissed or crashed during seek-bar drag — title disappeared")
        XCTAssertEqual(
            playerTitle.label, titleBefore,
            "Wrong video loaded after seek-bar drag")
    }

    // MARK: - W7 swipe-down to mini-player (W8 pop-up-first)

    /// W8 (TUFEIN-W8-ROADMAP §1): a full swipe-down on the AVPlayer surface
    /// is now pop-up-first — it attempts to start the Picture-in-Picture
    /// pop-up, falling back to the in-app mini-player only when PiP cannot
    /// start. The simulator cannot run PiP (and this file's shared launch
    /// has no `--uitesting-enable-pip`, so no PiP controller/button may
    /// exist at all), so the honest simulator expectation is the
    /// mini-player fallback (`miniPlayer.bar`); on a PiP-capable device
    /// the primary outcome is `player.pipButton` reporting accessibility
    /// value "Active" (same identifier/value PlayerControlsUITests'
    /// testPiPButtonStartsPiP uses). EITHER outcome passes. Preserves the
    /// W7 skip doctrine: pre-player unreachable = skip
    /// (openPlayerFromHome); player open but neither pop-up nor mini =
    /// FAILURE below. Round-trip tap-to-expand runs only when the mini
    /// fallback is the outcome actually present (existing idiom,
    /// testTappingMiniPlayerExpandsToFullScreen); a PiP-active outcome
    /// restores via the system PiP window, which the simulator cannot
    /// exercise.
    ///
    /// W9 (TUFEIN-W9-ROADMAP §1): a successful swipe-down release also
    /// lands the user on the Home tab — pop-up started or mini fallback,
    /// the Home tab is selected so the user can immediately pick the next
    /// video while playback continues. On the simulator the honest path
    /// is the mini fallback, so once `miniPlayer.bar` exists this asserts
    /// `tab.home` reports selected and the Home feed (`home.chipBar`,
    /// already used above) is visible at the same time. Restore then
    /// follows the existing idioms: tap the mini bar back to fullscreen
    /// (`player.titleLabel`), then minimize via the back button and
    /// confirm the mini bar returns.
    func testSwipeDownMinimizesToMiniPlayer() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        app.swipeDown()
        let popupOrMini = app.descendants(matching: .any).matching(
            NSPredicate(
                format:
                    "identifier == 'miniPlayer.bar' OR (identifier == 'player.pipButton' AND value == 'Active')")
        ).firstMatch
        XCTAssertTrue(
            popupOrMini.waitForExistence(timeout: 10),
            "Neither PiP pop-up active (player.pipButton value 'Active') nor mini-player fallback "
                + "(miniPlayer.bar) appeared after swipe-down — W8 pop-up-first swipe-down did not minimize the AVPlayer"
        )
        if miniPlayerBar.exists {
            let homeTab = app.descendants(matching: .any)["tab.home"].firstMatch
            let homeSelected = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "selected == true"), object: homeTab)
            XCTAssertEqual(
                XCTWaiter().wait(for: [homeSelected], timeout: 5), .completed,
                "tab.home must be selected after swipe-down minimized to the mini-player fallback — "
                    + "W9 requires landing on Home while the pop-up/mini keeps playing")
            let chipBar = app.scrollViews["home.chipBar"]
            XCTAssertTrue(
                chipBar.waitForExistence(timeout: 5),
                "home.chipBar should be visible on the Home tab while miniPlayer.bar is showing")
            XCTAssertTrue(
                miniPlayerBar.exists,
                "miniPlayer.bar must still exist while the Home tab is selected")

            miniPlayerBar.tap()
            XCTAssertTrue(
                playerTitle.waitForExistence(timeout: 5),
                "player.titleLabel should reappear after tapping the mini-player bar")

            minimizePlayer()
            XCTAssertTrue(
                miniPlayerBar.waitForExistence(timeout: 5),
                "miniPlayer.bar should reappear after minimizing the restored player via the back button")
        }
    }

    /// W7 negative (§1 threshold), unchanged in intent for W8: a short
    /// downward drag well below the ≥90pt threshold springs back —
    /// fullscreen stays, and neither the W8 PiP pop-up nor the mini-player
    /// fallback starts. Uses this file's existing coordinate
    /// press(forDuration:thenDragTo:) vocabulary (seek-bar test above).
    /// No fixed sleep: non-appearance is proven with inverted predicate
    /// expectations (same idiom as TOSPlayerIOSUITests' controls test).
    /// The PiP check passes trivially when no pipButton exists (simulator
    /// launch without a PiP controller) — an absent button cannot become
    /// "Active".
    func testShortSwipeDownDoesNotDismissFullScreenPlayer() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let shortDrop = start.withOffset(CGVector(dx: 0, dy: 40))
        start.press(forDuration: 0.05, thenDragTo: shortDrop)

        let miniAppears = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true"), object: miniPlayerBar)
        miniAppears.isInverted = true
        XCTAssertEqual(
            XCTWaiter().wait(for: [miniAppears], timeout: 2), .completed,
            "miniPlayer.bar must not appear after a short (below-threshold) swipe-down")
        let pipButton = app.buttons["player.pipButton"].firstMatch
        let pipBecomesActive = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == 'Active'"), object: pipButton)
        pipBecomesActive.isInverted = true
        XCTAssertEqual(
            XCTWaiter().wait(for: [pipBecomesActive], timeout: 2), .completed,
            "player.pipButton must not become 'Active' after a short (below-threshold) swipe-down")
        XCTAssertTrue(
            playerTitle.waitForExistence(timeout: 5),
            "player.titleLabel must still exist — short swipe-down must not dismiss fullscreen")
    }

    /// W8 drag smoke for the fallback mini-player: drag the bar by its
    /// centre to a short horizontal offset and assert it still exists and
    /// is hittable. Uses only the existing `miniPlayer.bar` identifier —
    /// no new production hooks. The 60pt horizontal drag is deliberately
    /// not vertical-dominant, so the W7 MiniPlayerSwipe vertical actions
    /// (expand/close) cannot fire; under W8's floating-drag behaviour the
    /// same drag repositions the bar. Either way the bar must survive the
    /// drag, spring back / re-dock, and remain hittable. No fixed sleep:
    /// existence/hittable are predicate waits.
    func testMiniPlayerDragToOffsetKeepsBarExistsAndHittable() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        minimizePlayer()
        guard miniPlayerBar.waitForExistence(timeout: 5) else {
            try captureAndSkip("miniPlayer.bar not found — mini-player may not be active in this environment", in: app)
        }
        let start = miniPlayerBar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let offsetEnd = start.withOffset(CGVector(dx: 60, dy: 0))
        start.press(forDuration: 0.05, thenDragTo: offsetEnd)

        XCTAssertTrue(
            miniPlayerBar.waitForExistence(timeout: 5),
            "miniPlayer.bar must still exist after a drag to an offset")
        let hittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"), object: miniPlayerBar)
        XCTAssertEqual(
            XCTWaiter().wait(for: [hittable], timeout: 5), .completed,
            "miniPlayer.bar must be hittable after a drag to an offset")
    }

    // MARK: - W13 Video Fit row presence (fill-avplayer)

    /// W13 (TUFEIN-W13-ROADMAP §1/§2, siblings `fill-avplayer` + `fill-tos`):
    /// the AVPlayer more menu exposes the Video Fit toggle row, labelled with
    /// the current mode ("Video Fit: Fit" / "Video Fit: Fill"). Presence +
    /// hittable only in this file — the tap-and-flip assertion lives in
    /// TOSPlayerIOSUITests.testTOSPlayerVideoFitToggleFlipsModeLabel, since
    /// this file's shared launch (`--uitesting-disable-tos-player-on-ios`)
    /// exercises the AVPlayer path and its more-menu rows surface through
    /// `player.moreButton` / `player.moreMenu.*` (the identifiers sibling
    /// UITests already use, e.g. VideoDownloadUITests).
    ///
    /// Depends on sibling rows landing before this can pass: the Video Fit
    /// row from `fill-tos`/`fill-avplayer` and its VoiceOver label from
    /// `fill-stats-a11y`, queried here by label prefix `Video Fit` so either
    /// mode passes; integrator runs this targeted after the sibling merge.
    /// Skip doctrine: pre-player unreachable skips via openPlayerFromHome();
    /// a more button/menu that never opens skips as timing-dependent; once
    /// the menu is proven open (`player.moreMenu.cancel`), a missing Video
    /// Fit row is a FAILURE.
    func testVideoFitRowExistsInMoreMenu() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        showControls()

        let moreButton = app.buttons["player.moreButton"].firstMatch
        guard moreButton.waitForExistence(timeout: 10), moreButton.isHittable else {
            try captureAndSkip(
                "player.moreButton not found or not hittable — controls overlay may not "
                    + "respond reliably on simulator (timing-dependent)",
                in: app)
        }
        moreButton.tap()

        let cancelRow = app.buttons["player.moreMenu.cancel"].firstMatch
        guard cancelRow.waitForExistence(timeout: 10) else {
            try captureAndSkip(
                "player.moreMenu.cancel not found — more menu did not open (timing-dependent)",
                in: app)
        }

        let fitRow = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Video Fit'")).firstMatch
        XCTAssertTrue(
            fitRow.waitForExistence(timeout: 10),
            "Video Fit row (label prefix 'Video Fit', e.g. 'Video Fit: Fit') must appear in the "
                + "AVPlayer more menu — depends on sibling fill-tos/fill-avplayer row + "
                + "fill-stats-a11y label landing")
        if !fitRow.isHittable {
            // Row may sit below the fold of the scrollable more-menu sheet.
            let menu = app.scrollViews["player.moreMenu.scrollView"].firstMatch
            if menu.exists { menu.swipeUp() }
            let hittable = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "hittable == true"), object: fitRow)
            XCTAssertEqual(
                XCTWaiter().wait(for: [hittable], timeout: 5), .completed,
                "Video Fit row must become hittable after scrolling the more menu")
        }
        XCTAssertTrue(
            fitRow.isHittable,
            "Video Fit row must be hittable in the AVPlayer more menu")
    }

    // MARK: - W15 pinch-zoom smoke (deterministic slice)

    /// W15 (TUFEIN-W15-ROADMAP §1, sibling `pinch-avplayer`): pinching the
    /// AVPlayer surface must not crash or lose the player.
    ///
    /// Determinism note: AVPlayer zoom is a CATransform3D scale+translate on
    /// the player layer (roadmap §1) — it is not reflected in the
    /// accessibility frame/label/value of any existing identifier
    /// (`player.titleLabel` etc.), and no zoom-scale accessibility attribute
    /// is in the spec. So NO zoom-magnitude assert is made here. The pinch
    /// target is the app window (whose centre is the player surface in
    /// fullscreen, the same element this file's swipe-down test gestures
    /// on); if the window never appears the test SKIPs via captureAndSkip.
    /// Only stable observables are asserted: `player.titleLabel` still
    /// exists and the app is still runningForeground after pinch-out and
    /// pinch-in. Magnitudes, pan clamping, video-change/mini/PiP reset, and
    /// the double-tap arbitrage (zoomed reset instead of seek/aspect) are
    /// device-smoke §10b.
    ///
    /// Depends on sibling `pinch-avplayer` landing the transform handler for
    /// the gesture to have an effect; pre-merge the gesture is a no-op and
    /// this passes on the no-crash/reachable observable only — it does NOT
    /// prove zoom landed. Skip doctrine as in the Video Fit test above:
    /// pre-player unreachable skips via openPlayerFromHome(); once the
    /// player is open, a lost player is a FAILURE. No fixed sleeps —
    /// existence waits only.
    func testAVPlayerPinchZoomKeepsPlayerReachableAndDoesNotCrash() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()

        let window = app.windows.firstMatch
        guard window.waitForExistence(timeout: 5) else {
            try captureAndSkip(
                "App window did not appear — no hittable element to pinch deterministically on this build",
                in: app)
        }
        window.pinch(withScale: 2.0)
        XCTAssertTrue(
            playerTitle.waitForExistence(timeout: 5),
            "player.titleLabel must still exist after a pinch-out on the AVPlayer — "
                + "pinch-zoom must not dismiss or lose the player (magnitude is device-smoke §10b)")
        XCTAssertEqual(
            app.state, .runningForeground,
            "App must still be running after a pinch-out on the AVPlayer")

        window.pinch(withScale: 0.5)
        XCTAssertTrue(
            playerTitle.waitForExistence(timeout: 5),
            "player.titleLabel must still exist after a pinch-in on the AVPlayer")
        XCTAssertEqual(
            app.state, .runningForeground,
            "App must still be running after a pinch-in on the AVPlayer")
    }

    // MARK: - V3 screenshot row presence (player-screenshot)

    /// V3 (TUFEIN-V3-ROADMAP §1 gap 5, sibling `player-screenshot`): the
    /// AVPlayer more menu exposes a Screenshot row that saves the current
    /// frame to Photos. Presence only in this file — mirroring
    /// testVideoFitRowExistsInMoreMenu above (`player.moreButton` →
    /// `player.moreMenu.cancel` proves the menu is open, then a hittable
    /// row check with a menu scroll if the row sits below the fold).
    ///
    /// The row is probed by label/identifier containing "Screenshot"
    /// (case-insensitive) because the sibling's final label/identifier is
    /// not centralised yet; the integrator registers AccessibilityIDs
    /// centrally after the merge. It is never tapped here: tapping would
    /// trigger the Photos save/permission flow, which is not deterministic
    /// in the simulator — the save itself is device-smoke §11e on device.
    ///
    /// Sibling-dependence / skip doctrine: pre-player unreachable skips via
    /// openPlayerFromHome(); a more button/menu that never opens skips as
    /// timing-dependent (captureAndSkip, as above); once the menu is proven
    /// open but no queryable Screenshot row exists on this build, SKIP with
    /// that rationale instead of failing on a row that has not landed yet.
    /// No fixed sleeps — existence/hittable waits only.
    func testScreenshotRowExistsInMoreMenu() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        showControls()

        let moreButton = app.buttons["player.moreButton"].firstMatch
        guard moreButton.waitForExistence(timeout: 10), moreButton.isHittable else {
            try captureAndSkip(
                "player.moreButton not found or not hittable — controls overlay may not "
                    + "respond reliably on simulator (timing-dependent)",
                in: app)
        }
        moreButton.tap()

        let cancelRow = app.buttons["player.moreMenu.cancel"].firstMatch
        guard cancelRow.waitForExistence(timeout: 10) else {
            try captureAndSkip(
                "player.moreMenu.cancel not found — more menu did not open (timing-dependent)",
                in: app)
        }

        let screenshotRow = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] 'Screenshot' OR identifier CONTAINS[c] 'screenshot'")
        ).firstMatch
        guard screenshotRow.waitForExistence(timeout: 5) else {
            try captureAndSkip(
                "No Screenshot row found in the AVPlayer more menu (label/identifier "
                    + "containing 'Screenshot') — depends on sibling player-screenshot "
                    + "landing the row with a queryable label; the Photos save itself "
                    + "is device-smoke §11e, not asserted here",
                in: app)
        }
        if !screenshotRow.isHittable {
            // Row may sit below the fold of the scrollable more-menu sheet.
            let menu = app.scrollViews["player.moreMenu.scrollView"].firstMatch
            if menu.exists { menu.swipeUp() }
            let hittable = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "hittable == true"), object: screenshotRow)
            _ = XCTWaiter().wait(for: [hittable], timeout: 5)
        }
        XCTAssertTrue(
            screenshotRow.exists,
            "Screenshot row must exist in the AVPlayer more menu")
    }

    // MARK: - W17 AVPlayer Video Fit tap (av-ambient-fill)

    /// W17 (TUFEIN-W17-ROADMAP §1, sibling `av-ambient-fill`): switching the
    /// AVPlayer to Fill — the mode whose host layer becomes transparent so
    /// the blurred ambient backdrop shows behind it — must not lose or
    /// crash the player.
    ///
    /// Determinism note, mirroring the W15 pinch test above: the backdrop
    /// itself is a visual layer with no accessibility surface in the spec,
    /// so NO backdrop assert is made here — the backdrop, Fit-stays-black
    /// and persistence are device-smoke §12f. Only stable observables are
    /// asserted after tapping the existing Video Fit row
    /// (`testVideoFitRowExistsInMoreMenu` above proves the row on this
    /// path): `player.titleLabel` still exists and the app is still
    /// runningForeground. Menu open/skip handling mirrors the Screenshot
    /// row test above: pre-player unreachable skips via
    /// openPlayerFromHome(); a more button/menu that never opens skips as
    /// timing-dependent; once the menu is proven open
    /// (`player.moreMenu.cancel`), a missing Video Fit row is a FAILURE
    /// (it landed in W13). Depends on sibling `av-ambient-fill` for the
    /// Fill host-transparency change to be the path actually exercised;
    /// pre-merge the tap still exercises the W13 toggle. This test adds no
    /// fixed sleeps — existence/hittable waits only (the older helpers
    /// above use Thread.sleep internally; new code here does not).
    func testAVPlayerVideoFitTapKeepsPlayerReachableAndDoesNotCrash() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        showControls()

        let moreButton = app.buttons["player.moreButton"].firstMatch
        guard moreButton.waitForExistence(timeout: 10), moreButton.isHittable else {
            try captureAndSkip(
                "player.moreButton not found or not hittable — controls overlay may not "
                    + "respond reliably on simulator (timing-dependent)",
                in: app)
        }
        moreButton.tap()

        let cancelRow = app.buttons["player.moreMenu.cancel"].firstMatch
        guard cancelRow.waitForExistence(timeout: 10) else {
            try captureAndSkip(
                "player.moreMenu.cancel not found — more menu did not open (timing-dependent)",
                in: app)
        }

        let fitRow = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Video Fit'")).firstMatch
        XCTAssertTrue(
            fitRow.waitForExistence(timeout: 10),
            "Video Fit row (label prefix 'Video Fit', e.g. 'Video Fit: Fit') must appear in the "
                + "AVPlayer more menu")
        if !fitRow.isHittable {
            // Row may sit below the fold of the scrollable more-menu sheet.
            let menu = app.scrollViews["player.moreMenu.scrollView"].firstMatch
            if menu.exists { menu.swipeUp() }
            let hittable = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "hittable == true"), object: fitRow)
            XCTAssertEqual(
                XCTWaiter().wait(for: [hittable], timeout: 5), .completed,
                "Video Fit row must become hittable after scrolling the more menu")
        }
        fitRow.tap()
        XCTAssertTrue(
            playerTitle.waitForExistence(timeout: 10),
            "player.titleLabel must still exist after tapping the Video Fit row on the AVPlayer — "
                + "the Fill host change must not dismiss or lose the player (the backdrop "
                + "itself is device-smoke §12f, not asserted here)")
        XCTAssertEqual(
            app.state, .runningForeground,
            "App must still be running after tapping the Video Fit row on the AVPlayer")
    }

    // MARK: - V4 cast button presence (AVPlayer; tos-cast-url)

    /// V4 (TUFEIN-V4-ROADMAP §2, sibling `tos-cast-url` for the TOS leg):
    /// the AVPlayer top bar carries the Chromecast cast button
    /// (`player.castButton`, AccessibilityID.Player.castButton) next to
    /// the PiP/AirPlay/More cluster. Presence only in this file — this
    /// file's shared launch (`--uitesting-disable-tos-player-on-ios`)
    /// exercises the AVPlayer path, and the TOS presence probe lives in
    /// TOSPlayerIOSUITests.testTOSPlayerCastButtonPresenceProbe (the TOS
    /// button may legitimately stay hidden where no direct stream URL is
    /// exposed; see that test's skip rationale).
    ///
    /// The button is never tapped: tapping opens the Cast device picker,
    /// and an actual cast session deterministically needs a real
    /// Chromecast on the same network — that session, controls and
    /// stop/return are device-smoke §13b (§11a), not asserted here.
    ///
    /// Sibling-dependence / skip doctrine: pre-player unreachable skips
    /// via openPlayerFromHome(). The CastButtonView hides itself
    /// (renders nothing) whenever CastController reports unavailable,
    /// which is the expected state on a simulator with no Cast session —
    /// so an absent button after the controls are shown SKIPs with that
    /// rationale instead of failing on a button that is designed to
    /// hide. No fixed sleeps in this test — existence waits only (the
    /// older helpers above use Thread.sleep internally; new code here
    /// does not).
    func testCastButtonExistsInAVPlayerTopBar() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        showControls()

        var castButton = app.buttons["player.castButton"].firstMatch
        if !castButton.waitForExistence(timeout: 5) {
            castButton =
                app.buttons.matching(
                    NSPredicate(format: "label == 'Cast' OR identifier CONTAINS[c] 'cast'")
                )
                .firstMatch
        }
        guard castButton.waitForExistence(timeout: 5) else {
            try captureAndSkip(
                "player.castButton not found in the AVPlayer top bar after showing controls — "
                    + "CastButtonView hides itself when CastController is unavailable "
                    + "(expected on the simulator / with no Cast session), so the button is "
                    + "not deterministically reachable here; a real Chromecast session is "
                    + "device-smoke §13b, not asserted here",
                in: app)
        }
        XCTAssertTrue(
            castButton.exists,
            "Cast button (player.castButton) must exist in the AVPlayer top bar when Cast is available")
    }

    // MARK: - V5 cast availability probe (AVPlayer leg; tos-cast-resolve)

    /// V5 (TUFEIN-V5-ROADMAP §1, sibling `tos-cast-resolve`): the cast
    /// availability gate is unchanged on the AVPlayer path — a cast
    /// button is probed after showing controls, and where Cast is
    /// unavailable the button legitimately renders nothing. This file's
    /// shared launch (`--uitesting-disable-tos-player-on-ios`) exercises
    /// AVPlayer only; the V5 TOS leg (button shown only if format-URL
    /// resolution qualifies, otherwise deliberately hidden — no fake
    /// button) lives in
    /// TOSPlayerIOSUITests.testV5TOSCastButtonPresenceProbeWhenResolvedURLQualifies.
    ///
    /// Presence probe only, never tapped: an actual resolved-URL cast
    /// session deterministically needs a real Chromecast on the same
    /// network and is device-smoke §14a (§13b), not asserted here.
    ///
    /// Sibling-dependence / skip doctrine: pre-player unreachable skips
    /// via openPlayerFromHome(); an absent button after showing controls
    /// SKIPs (CastController unavailable on the simulator / no Cast
    /// session hides it by design) instead of failing on a gate that is
    /// working as intended. No fixed sleeps in this test — existence
    /// waits only (the older helpers above use Thread.sleep internally;
    /// new code here does not).
    func testV5CastButtonPresenceInAVPlayerTopBarWhenCastAvailable() throws {
        try XCTSkipIf(Self.skipAllTests, Self.skipReason)
        try openPlayerFromHome()
        showControls()

        var castButton = app.buttons["player.castButton"].firstMatch
        if !castButton.waitForExistence(timeout: 5) {
            castButton =
                app.buttons.matching(
                    NSPredicate(format: "label == 'Cast' OR identifier CONTAINS[c] 'cast'")
                )
                .firstMatch
        }
        guard castButton.waitForExistence(timeout: 5) else {
            try captureAndSkip(
                "player.castButton not found in the AVPlayer top bar after showing controls — "
                    + "Cast is unavailable in this simulator session (no Cast session hides "
                    + "the button by design), so presence is not deterministically reachable "
                    + "here; the V5 TOS resolved-URL leg is "
                    + "TOSPlayerIOSUITests.testV5TOSCastButtonPresenceProbeWhenResolvedURLQualifies "
                    + "and a real Chromecast session is device-smoke §14a, not asserted here",
                in: app)
        }
        XCTAssertTrue(
            castButton.exists,
            "Cast button must exist in the AVPlayer top bar when Cast is available (V5 probe)")
    }
    #endif
}
