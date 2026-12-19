import XCTest

// MARK: - SettingsUITests
//
// All tests except testSignInButtonVisibleWhenSignedOut have moved to
// HomeFeedAndSettingsUITests.swift (combined with HomeFeedNoDuplicatesUITests
// for a single shared app launch).
//
// testSignInButtonVisibleWhenSignedOut is kept here because it deliberately
// terminates and re-launches the app with --uitesting-sign-out and cannot
// share state with other tests.

final class SettingsUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["--uitesting", "--uitesting-reset-settings"]
        app.launch()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    func testSignInButtonVisibleWhenSignedOut() throws {
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--uitesting-reset-settings", "--uitesting-sign-out"]
        app.launch()
        UITestHelpers.tapTab(named: "Settings", in: app)
        let signInPredicate = NSPredicate(
            format: "identifier == 'settings.signInButton' OR label == 'Sign in with Google'")
        let signInEl = app.descendants(matching: .any).matching(signInPredicate).firstMatch
        XCTAssertTrue(
            signInEl.waitForExistence(timeout: 5),
            "'Sign in with Google' button must be visible when the session is cleared via --uitesting-sign-out")
    }

    // MARK: - W2–W5 settings smoke coverage
    //
    // Each test below gets a fresh launch from setUp (--uitesting-reset-settings),
    // so selection changes made here are reset by the next test's launch.
    // Identifiers are matched by `descendants(matching: .any)` so the queries
    // work whether SwiftUI surfaces a row as a cell, button, pop-up or switch.

    /// First descendant (any type) carrying `identifier`, or a query matching none.
    private func element(identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Opens the Settings tab and filters the form via the settings search field.
    private func openSettingsFiltered(to query: String) {
        UITestHelpers.tapTab(named: "Settings", in: app)
        let searchField = app.textFields["settings.searchField"].firstMatch
        XCTAssertTrue(
            searchField.waitForExistence(timeout: 5),
            "settings.searchField must be present at the top of the Settings form")
        searchField.tap()
        searchField.typeText(query)
    }

    /// W4: the Focus Mode picker (Interface section) exists under search and
    /// changing its selection updates the picker's value/label. The default
    /// after --uitesting-reset-settings is "All", so "Calm" must differ.
    func testFocusModePickerExistsAndChangesSelection() {
        openSettingsFiltered(to: "Focus Mode")
        let form = app.collectionViews.firstMatch
        let picker = element(identifier: "settings.feedFocusModePicker")
        UITestHelpers.scrollUntilVisible(picker, in: form)
        XCTAssertTrue(
            picker.waitForExistence(timeout: 10),
            "settings.feedFocusModePicker must exist when filtering Settings by 'Focus Mode'")
        let beforeValue = picker.value as? String ?? ""
        let beforeLabel = picker.label

        picker.tap()
        // iOS pushes an option list; macOS presents a menu. Either way the
        // options are matched by their visible label.
        let calmOption = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Calm")).firstMatch
        XCTAssertTrue(
            calmOption.waitForExistence(timeout: 5),
            "'Calm' option must appear after tapping the Focus Mode picker")
        calmOption.tap()

        let pickerAfter = element(identifier: "settings.feedFocusModePicker")
        if !pickerAfter.waitForExistence(timeout: 5) {
            // Still on the pushed picker page (some iOS versions don't pop
            // back automatically) — go back to the form.
            let backButton = app.navigationBars.buttons.firstMatch
            if backButton.waitForExistence(timeout: 2) {
                backButton.tap()
            }
        }
        XCTAssertTrue(
            pickerAfter.waitForExistence(timeout: 5),
            "settings.feedFocusModePicker must be visible again after selecting 'Calm'")
        let afterValue = pickerAfter.value as? String ?? ""
        let afterLabel = pickerAfter.label
        XCTAssertTrue(
            beforeValue != afterValue || beforeLabel != afterLabel,
            "Focus Mode selection must change after choosing 'Calm' "
                + "(before value='\(beforeValue)' label='\(beforeLabel)', "
                + "after value='\(afterValue)' label='\(afterLabel)')")
    }

    /// W3: the watch-page action-order rows (Watch Page section) exist when
    /// filtering Settings by "Action Buttons Order". Row controls use the
    /// `settings.watchPageActionOrder.<action>.<suffix>` identifier format
    /// (raw values: like, dislike, share, save, queue, playlist, watchOnYouTube).
    func testWatchPageActionOrderRowsExist() {
        openSettingsFiltered(to: "Action Buttons Order")
        let form = app.collectionViews.firstMatch

        let likeVisibility = element(identifier: "settings.watchPageActionOrder.like.visibility")
        UITestHelpers.scrollUntilVisible(likeVisibility, in: form)
        XCTAssertTrue(
            likeVisibility.waitForExistence(timeout: 10),
            "settings.watchPageActionOrder.like.visibility must exist under 'Action Buttons Order' search")

        let shareMoveDown = element(identifier: "settings.watchPageActionOrder.share.moveDown")
        UITestHelpers.scrollUntilVisible(shareMoveDown, in: form)
        XCTAssertTrue(
            shareMoveDown.waitForExistence(timeout: 10),
            "settings.watchPageActionOrder.share.moveDown must exist under 'Action Buttons Order' search")

        let watchOnYouTubeVisibility = element(
            identifier: "settings.watchPageActionOrder.watchOnYouTube.visibility")
        UITestHelpers.scrollUntilVisible(watchOnYouTubeVisibility, in: form)
        XCTAssertTrue(
            watchOnYouTubeVisibility.waitForExistence(timeout: 10),
            "settings.watchPageActionOrder.watchOnYouTube.visibility must exist under 'Action Buttons Order' search")
    }

    #if os(iOS)
    /// W4: the alternate app-icon picker row exists (Interface section, iOS
    /// only). Builds without alternate icon sets keep it disabled, so only
    /// existence is asserted — never the enabled state.
    func testAlternateAppIconPickerRowExists() {
        openSettingsFiltered(to: "App Icon")
        let form = app.collectionViews.firstMatch
        let picker = element(identifier: "settings.appIconPicker")
        UITestHelpers.scrollUntilVisible(picker, in: form)
        XCTAssertTrue(
            picker.waitForExistence(timeout: 10),
            "settings.appIconPicker must exist when filtering Settings by 'App Icon' "
                + "(the row may be disabled in builds without alternate icon sets — "
                + "existence only, enabled state intentionally not asserted)")
    }
    #endif
}
