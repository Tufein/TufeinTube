import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - InterfaceClutterPolicyTests (VX-01/VX-03)

@Suite("InterfaceClutterPolicy")
struct InterfaceClutterPolicyTests {

    @Test("Home Shorts shelf is shown by default")
    func homeShortsShelfDefault() {
        #expect(InterfaceClutterPolicy.showsHomeShortsShelf(settings: AppSettings()))
    }

    @Test("hideShortsRow hides only the Home Shorts shelf")
    func hideShortsRow() {
        var settings = AppSettings()
        settings.hideShortsRow = true
        #expect(!InterfaceClutterPolicy.showsHomeShortsShelf(settings: settings))
        // hideShorts remains false so Shorts elsewhere are unaffected.
        #expect(!settings.hideShorts)
    }

    @Test("hideShorts hides the Home Shorts shelf too")
    func hideShorts() {
        var settings = AppSettings()
        settings.hideShorts = true
        #expect(!InterfaceClutterPolicy.showsHomeShortsShelf(settings: settings))
    }

    @Test("player top controls and SponsorBlock toasts follow their toggles")
    func playerClutterToggles() {
        var settings = AppSettings()
        #expect(InterfaceClutterPolicy.showsPlayerTopControls(settings: settings))
        #expect(InterfaceClutterPolicy.showsSponsorToasts(settings: settings))

        settings.hidePlayerTopControls = true
        settings.hideSponsorToasts = true
        #expect(!InterfaceClutterPolicy.showsPlayerTopControls(settings: settings))
        #expect(!InterfaceClutterPolicy.showsSponsorToasts(settings: settings))
    }

    @Test("incognito badge appears for global or per-video incognito")
    func incognitoBadge() {
        var settings = AppSettings()
        #expect(!InterfaceClutterPolicy.showsIncognitoBadge(settings: settings))
        #expect(InterfaceClutterPolicy.showsIncognitoBadge(settings: settings, perVideoIncognito: true))

        settings.incognitoModeEnabled = true
        #expect(InterfaceClutterPolicy.showsIncognitoBadge(settings: settings))
    }
}
