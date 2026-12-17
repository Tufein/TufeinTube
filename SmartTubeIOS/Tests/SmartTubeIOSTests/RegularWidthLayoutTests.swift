import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - UX-07 regular-width two-column grids (Search + Library)
//
// `VideoGridSection` derives its column count from the `isLandscapeLayout`
// flag (window wider than tall) and the user's portrait/landscape column
// settings. `RegularWidthLayout` decides the flag fed to the grid:
// regular container width (iPad portrait, wide split/Stage Manager slice)
// always selects the landscape columns — two by default — while compact
// width passes the ambient flag through, leaving iPhone layout unchanged.

@Suite("Regular-width layout decision")
struct RegularWidthLayoutTests {

    @Test("Regular width in a portrait window uses the landscape grid (iPad portrait → two columns)")
    func regularWidthPortraitWindow() {
        #expect(
            RegularWidthLayout.usesLandscapeVideoGrid(
                isRegularWidth: true, isLandscapeLayout: false) == true)
    }

    @Test("Regular width in a landscape window uses the landscape grid")
    func regularWidthLandscapeWindow() {
        #expect(
            RegularWidthLayout.usesLandscapeVideoGrid(
                isRegularWidth: true, isLandscapeLayout: true) == true)
    }

    @Test("Compact width in a portrait window keeps the portrait grid (iPhone portrait unchanged)")
    func compactWidthPortraitWindow() {
        #expect(
            RegularWidthLayout.usesLandscapeVideoGrid(
                isRegularWidth: false, isLandscapeLayout: false) == false)
    }

    @Test("Compact width in a landscape window keeps the ambient landscape grid (iPhone landscape unchanged)")
    func compactWidthLandscapeWindow() {
        #expect(
            RegularWidthLayout.usesLandscapeVideoGrid(
                isRegularWidth: false, isLandscapeLayout: true) == true)
    }

    @Test("With default column settings, regular width resolves to two grid columns in any window aspect")
    func defaultSettingsResolveToTwoColumnsInRegularWidth() {
        let settings = AppSettings()
        // Documented defaults: portrait 1, landscape 2.
        #expect(settings.gridColumnsPortrait == 1)
        #expect(settings.gridColumnsLandscape == 2)

        let portraitWindow = videoGridColumns(
            settings,
            landscape: RegularWidthLayout.usesLandscapeVideoGrid(
                isRegularWidth: true, isLandscapeLayout: false))
        #expect(portraitWindow.count == 2)

        let landscapeWindow = videoGridColumns(
            settings,
            landscape: RegularWidthLayout.usesLandscapeVideoGrid(
                isRegularWidth: true, isLandscapeLayout: true))
        #expect(landscapeWindow.count == 2)
    }

    @Test("With default column settings, compact portrait resolves to the single portrait column")
    func defaultSettingsCompactPortraitStaySingleColumn() {
        let settings = AppSettings()
        let columns = videoGridColumns(
            settings,
            landscape: RegularWidthLayout.usesLandscapeVideoGrid(
                isRegularWidth: false, isLandscapeLayout: false))
        #expect(columns.count == 1)
    }

    @Test("User column settings are respected: regular width follows the landscape count, not a forced two")
    func userLandscapeColumnSettingIsRespected() {
        var settings = AppSettings()
        settings.gridColumnsLandscape = 3
        let threeColumns = videoGridColumns(
            settings,
            landscape: RegularWidthLayout.usesLandscapeVideoGrid(
                isRegularWidth: true, isLandscapeLayout: false))
        #expect(threeColumns.count == 3)

        settings.gridColumnsLandscape = 1
        let oneColumn = videoGridColumns(
            settings,
            landscape: RegularWidthLayout.usesLandscapeVideoGrid(
                isRegularWidth: true, isLandscapeLayout: false))
        #expect(oneColumn.count == 1)
    }

    @Test("Compact width still follows the window aspect for user column settings")
    func compactWidthFollowsUserSettings() {
        var settings = AppSettings()
        settings.gridColumnsPortrait = 2
        settings.gridColumnsLandscape = 3

        let portraitWindow = videoGridColumns(
            settings,
            landscape: RegularWidthLayout.usesLandscapeVideoGrid(
                isRegularWidth: false, isLandscapeLayout: false))
        #expect(portraitWindow.count == 2)

        let landscapeWindow = videoGridColumns(
            settings,
            landscape: RegularWidthLayout.usesLandscapeVideoGrid(
                isRegularWidth: false, isLandscapeLayout: true))
        #expect(landscapeWindow.count == 3)
    }
}
