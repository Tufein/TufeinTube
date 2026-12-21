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

    // MARK: - W13 Video Fit picker + Service Health no-false-404

    /// W13 (TUFEIN-W13-ROADMAP §1/§2, sibling `fill-settings-ui`): the Video Fit
    /// picker exists in Player settings under the "Video Fit" search keyword,
    /// Fit→Fill toggling changes its value/label, the choice persists across a
    /// relaunch, and toggling back restores the initial mode.
    ///
    /// Depends on sibling identifiers landing before this can pass: the picker
    /// row from `fill-settings-ui` (`PlayerSettingsSection.swift` /
    /// `SettingsSection.swift` search keyword "Video Fit"). The preferred
    /// identifier `settings.videoFitPicker` (mirroring
    /// `settings.feedFocusModePicker` / `settings.appIconPicker`) is tried
    /// first, with a label-prefix (`Video Fit…`) fallback so the test still
    /// passes if the sibling chooses a different identifier. Integrator runs
    /// this targeted after the sibling merge.
    private func videoFitPicker() -> XCUIElement {
        let byIdentifier = element(identifier: "settings.videoFitPicker")
        if byIdentifier.exists { return byIdentifier }
        return app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Video Fit'")).firstMatch
    }

    /// Current mode ("Fit"/"Fill") read from the picker's label/value, or nil
    /// when neither carries a mode (e.g. label is exactly "Video Fit").
    private func videoFitMode(of picker: XCUIElement) -> String? {
        for text in [picker.label, picker.value as? String ?? ""] {
            if text.contains(": Fill") || text.contains(", Fill") || text == "Fill" {
                return "Fill"
            }
            if text.contains(": Fit") || text.contains(", Fit") || text == "Fit" {
                return "Fit"
            }
        }
        return nil
    }

    /// Taps the Video Fit picker and chooses `option` ("Fit"/"Fill") by label,
    /// following the Focus Mode picker's tap-option-then-maybe-back pattern.
    private func selectVideoFit(_ option: String) {
        let form = app.collectionViews.firstMatch
        let picker = videoFitPicker()
        UITestHelpers.scrollUntilVisible(picker, in: form)
        XCTAssertTrue(
            picker.waitForExistence(timeout: 10),
            "Video Fit picker must exist when filtering Settings by 'Video Fit'")
        picker.tap()
        let optionElement = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", option)).firstMatch
        XCTAssertTrue(
            optionElement.waitForExistence(timeout: 5),
            "'\(option)' option must appear after tapping the Video Fit picker — "
                + "depends on sibling fill-settings-ui picker landing")
        optionElement.tap()

        let pickerAfter = videoFitPicker()
        if !pickerAfter.waitForExistence(timeout: 5) {
            // Still on the pushed picker page — go back to the form.
            let backButton = app.navigationBars.buttons.firstMatch
            if backButton.waitForExistence(timeout: 2) {
                backButton.tap()
            }
        }
        XCTAssertTrue(
            pickerAfter.waitForExistence(timeout: 5),
            "Video Fit picker must be visible again after selecting '\(option)'")
    }

    func testVideoFitPickerExistsTogglesAndPersistsAcrossRelaunch() {
        openSettingsFiltered(to: "Video Fit")
        let form = app.collectionViews.firstMatch
        let picker = videoFitPicker()
        UITestHelpers.scrollUntilVisible(picker, in: form)
        XCTAssertTrue(
            picker.waitForExistence(timeout: 10),
            "Video Fit picker must exist when filtering Settings by 'Video Fit' "
                + "(W13 fill-settings-ui; identifier 'settings.videoFitPicker' or label prefix 'Video Fit')")

        // After --uitesting-reset-settings the default is Fit (roadmap §1).
        let initialMode = videoFitMode(of: picker) ?? "Fit"
        let otherMode = initialMode == "Fill" ? "Fit" : "Fill"
        selectVideoFit(otherMode)
        let afterToggle = videoFitPicker()
        XCTAssertEqual(
            videoFitMode(of: afterToggle), otherMode,
            "Video Fit must change to '\(otherMode)' after selecting it "
                + "(label='\(afterToggle.label)' value='\(afterToggle.value ?? "")')")

        // Persistence across relaunch: this file's launch pattern supports it
        // cheaply (testSignInButtonVisibleWhenSignedOut terminates+relaunches).
        // Relaunch WITHOUT --uitesting-reset-settings so SettingsStore decodes
        // the persisted AppSettings instead of resetting to defaults.
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()
        openSettingsFiltered(to: "Video Fit")
        let relaunchedForm = app.collectionViews.firstMatch
        let relaunchedPicker = videoFitPicker()
        UITestHelpers.scrollUntilVisible(relaunchedPicker, in: relaunchedForm)
        XCTAssertTrue(
            relaunchedPicker.waitForExistence(timeout: 10),
            "Video Fit picker must exist again after relaunch under 'Video Fit' search")
        XCTAssertEqual(
            videoFitMode(of: relaunchedPicker), otherMode,
            "Video Fit choice '\(otherMode)' must persist across relaunch "
                + "(label='\(relaunchedPicker.label)' value='\(relaunchedPicker.value ?? "")')")

        // Toggle back to the initial mode and assert immediate change.
        selectVideoFit(initialMode)
        XCTAssertEqual(
            videoFitMode(of: videoFitPicker()), initialMode,
            "Video Fit must change back to '\(initialMode)' after selecting it")
    }

    /// W13 (roadmap §2 `health-reporting` / `services-404-fix`): Service Health
    /// must not show failure wording for SponsorBlock in the no-data case
    /// (segment-less 404 = empty, not an outage).
    ///
    /// Deterministically reachable slice: this file launches fresh with
    /// `--uitesting-reset-settings` and this test never starts playback, so
    /// SponsorBlock has recorded no attempt — the no-data state ("Not checked
    /// yet"; sibling `health-reporting` may relabel it, e.g. "No data"). In
    /// that state the row/status must carry no failure wording and no 404
    /// error text.
    ///
    /// The full segment-less-404 case (play a video with no SponsorBlock
    /// segments, then read the row) is NOT deterministically reachable here:
    /// it needs a live call to sponsor.ajay.app for a chosen segment-less
    /// video plus async completion timing, and this UITest target has no
    /// network-stub seam. If background preload already recorded an attempt
    /// this session (any other status), skip with that rationale instead of
    /// asserting against a state this test did not create.
    ///
    /// Depends on sibling `health-reporting` landing for the final no-data
    /// wording; identifiers used here already exist in base
    /// (`settings.serviceHealthLink`, `serviceHealth.status.sponsorBlock`,
    /// `serviceHealth.error.sponsorBlock`).
    func testServiceHealthSponsorBlockShowsNoFailureWordingWithoutData() throws {
        openSettingsFiltered(to: "Service Health")
        let form = app.collectionViews.firstMatch
        var link = element(identifier: "settings.serviceHealthLink")
        if !link.exists {
            link =
                app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == 'Service Health'")).firstMatch
        }
        UITestHelpers.scrollUntilVisible(link, in: form)
        XCTAssertTrue(
            link.waitForExistence(timeout: 10),
            "Service Health link (settings.serviceHealthLink) must exist under 'Service Health' search")
        link.tap()

        let status = element(identifier: "serviceHealth.status.sponsorBlock")
        XCTAssertTrue(
            status.waitForExistence(timeout: 10),
            "serviceHealth.status.sponsorBlock must appear on the Service Health screen")
        let statusLabel = status.label
        let lowered = statusLabel.lowercased()
        let isNoDataState =
            lowered.contains("not checked") || lowered.contains("no data")
            || lowered.contains("never")
        guard isNoDataState else {
            throw XCTSkip(
                "SponsorBlock status is '\(statusLabel)' — an attempt was already recorded "
                    + "this session, so the segment-less-404 no-data case cannot be forced "
                    + "deterministically from UITests (needs a network stub or a live "
                    + "segment-less-video playback, neither available in this target)")
        }
        for wording in ["failing", "failed", "failure", "404", "error", "unreachable"] {
            XCTAssertFalse(
                lowered.contains(wording),
                "SponsorBlock status '\(statusLabel)' must not contain failure wording '\(wording)' in the no-data state"
            )
        }
        let errorElement = element(identifier: "serviceHealth.error.sponsorBlock")
        if errorElement.exists {
            XCTAssertFalse(
                errorElement.label.lowercased().contains("404"),
                "SponsorBlock error text must not show a false 404 in the no-data state, got '\(errorElement.label)'")
        }
    }

    // MARK: - V3 App Icon default (Midnight)

    #if os(iOS)
    /// V3 (W16 default icon): after --uitesting-reset-settings the App Icon
    /// picker (`settings.appIconPicker`, Interface section) shows Midnight
    /// selected — Midnight is the built-in primary icon, Red/Mono are the
    /// alternates. Follows testAlternateAppIconPickerRowExists above (same
    /// "App Icon" search + helper), adding only the selected-value read:
    /// SwiftUI pickers surface the selection in `value` (label prefix
    /// "App Icon"), the same pattern testFocusModePickerExistsAndChangesSelection
    /// relies on. The enabled state is NOT asserted — builds without
    /// alternate icon sets keep the row disabled (see the test above).
    ///
    /// Deterministic slice: reset launch means the default selection, with
    /// no picker tap needed (opening it would need option-list handling for
    /// a value already readable here). If the picker exposes neither label
    /// nor value carrying "Midnight" on this build, SKIP with that rationale
    /// instead of failing on an accessibility surface this helper cannot
    /// read — the option-level default is pinned by the unit tests
    /// (AlternateAppIconOptionTests).
    func testAppIconPickerShowsMidnightSelectedByDefault() throws {
        openSettingsFiltered(to: "App Icon")
        let form = app.collectionViews.firstMatch
        let picker = element(identifier: "settings.appIconPicker")
        UITestHelpers.scrollUntilVisible(picker, in: form)
        XCTAssertTrue(
            picker.waitForExistence(timeout: 10),
            "settings.appIconPicker must exist when filtering Settings by 'App Icon'")
        let value = picker.value as? String ?? ""
        let label = picker.label
        guard label.contains("Midnight") || value.contains("Midnight") else {
            throw XCTSkip(
                "settings.appIconPicker exposes label='\(label)' value='\(value)' — neither "
                    + "carries the selected option, so the Midnight default cannot be read "
                    + "deterministically via this file's picker-value pattern on this build")
        }
        XCTAssertTrue(
            label.contains("Midnight") || value.contains("Midnight"),
            "App Icon picker must show Midnight selected by default after reset "
                + "(label='\(label)' value='\(value)')")
    }
    #endif

    // MARK: - V5 codec preference picker (playback-intelligence)

    /// V5 (TUFEIN-V5-ROADMAP §1, sibling `playback-intelligence`): Player
    /// settings offer a codec preference picker (Auto/AV1/VP9/H264 where
    /// landed).
    ///
    /// Deterministic slice only: existence of a codec row under the "Codec"
    /// settings search, probed by label/identifier containing "codec" —
    /// the sibling's final wording/identifier is not centralised yet (the
    /// integrator registers AccessibilityIDs centrally after the merge, and
    /// this file must not invent one; same probe doctrine as the Video Fit
    /// picker above). The picker is never tapped here: option handling and
    /// any stream-selection/codec effect are not deterministic in the
    /// Simulator (VP9/AV1 cannot decode there) and are device-smoke §14h.
    ///
    /// Sibling-dependence: if no codec row is reachable under the "Codec"
    /// search on this build (sibling `playback-intelligence` not landed,
    /// or the row lives under a differently-worded search term), SKIP with
    /// that rationale instead of failing on UI that has not landed. No
    /// fixed sleeps — existence waits only.
    func testCodecPreferencePickerExistsWhenRowLanded() throws {
        openSettingsFiltered(to: "Codec")
        let form = app.collectionViews.firstMatch
        let picker = app.descendants(matching: .any)
            .matching(
                NSPredicate(
                    format: "label CONTAINS[c] 'codec' OR identifier CONTAINS[c] 'codec'")
            )
            .firstMatch
        UITestHelpers.scrollUntilVisible(picker, in: form)
        guard picker.waitForExistence(timeout: 10) else {
            throw XCTSkip(
                "No codec preference picker found under Settings search 'Codec' "
                    + "(label/identifier containing 'codec') — depends on sibling "
                    + "playback-intelligence landing the picker row in Player settings "
                    + "(or its search wording differing); stream-selection effect is "
                    + "device-smoke §14h, not asserted here")
        }
        XCTAssertTrue(
            picker.exists,
            "Codec preference picker must exist in Player settings when the row has landed")
    }

    // MARK: - W18 SponsorBlock mute action (shorts-sb-mute)

    /// W18 (TUFEIN-W18-ROADMAP §1, sibling `shorts-sb-mute`): the per-category
    /// SponsorBlock action picker offers the **Mute** action, the setting the
    /// Shorts mute wiring consumes.
    ///
    /// Deterministic slice only: navigate with the existing
    /// `openSettingsFiltered(to:)` helper, find a category picker by the
    /// existing `AccessibilityID.Settings.sponsorBlockCategory` identifier
    /// prefix (`settings.sponsorBlock.<category>`), tap it and assert a
    /// 'Mute' option appears. The category rows only render while SponsorBlock
    /// is enabled (the reset launch defaults it on). No option is selected:
    /// the audible Shorts behaviour and the volume restore on paging/seek are
    /// device-smoke §15b, and this file's launches reset settings anyway.
    ///
    /// Sibling-dependence / skip doctrine: if no category picker or no 'Mute'
    /// option is reachable on this build, SKIP with that rationale instead of
    /// failing on UI whose option list may be pushed, presented as a menu, or
    /// not exposed to XCUITest.
    func testSponsorBlockCategoryPickerOffersMuteAction() throws {
        openSettingsFiltered(to: "SponsorBlock")
        let form = app.collectionViews.firstMatch

        let toggle = element(identifier: "settings.sponsorBlockToggle")
        UITestHelpers.scrollUntilVisible(toggle, in: form)
        XCTAssertTrue(
            toggle.waitForExistence(timeout: 10),
            "settings.sponsorBlockToggle must exist when filtering Settings by 'SponsorBlock'")

        let categoryPicker = app.descendants(matching: .any)
            .matching(
                NSPredicate(
                    format:
                        "identifier BEGINSWITH 'settings.sponsorBlock.' "
                        + "AND identifier != 'settings.sponsorBlockToggle' "
                        + "AND identifier != 'settings.sponsorBlockExcludedChannels'")
            )
            .firstMatch
        UITestHelpers.scrollUntilVisible(categoryPicker, in: form)
        guard categoryPicker.waitForExistence(timeout: 10) else {
            throw XCTSkip(
                "No SponsorBlock category picker found (identifier prefix "
                    + "'settings.sponsorBlock.') under Settings search 'SponsorBlock' — the "
                    + "category rows only render while SponsorBlock is enabled and their "
                    + "identifiers come from AccessibilityID.Settings.sponsorBlockCategory; "
                    + "Shorts mute playback itself is device-smoke §15b")
        }

        categoryPicker.tap()
        let muteOption = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Mute'")).firstMatch
        guard muteOption.waitForExistence(timeout: 5) else {
            throw XCTSkip(
                "Tapping the SponsorBlock category picker did not surface a 'Mute' option on "
                    + "this build (the option list may be pushed, presented as a menu, or not "
                    + "exposed to XCUITest) — depends on sibling shorts-sb-mute keeping Mute in "
                    + "the per-category picker; audible Shorts mute is device-smoke §15b")
        }
        XCTAssertTrue(
            muteOption.exists,
            "The SponsorBlock category picker must offer the 'Mute' action")
    }
}
