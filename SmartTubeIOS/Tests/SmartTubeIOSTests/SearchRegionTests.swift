import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - SearchRegionTests (W12)
//
// Covers the persisted `searchRegion` setting: decode defaults/migration,
// hl/gl resolution (incl. malformed fallback), web/TV context building,
// per-request provider consultation on `InnerTubeAPI`, and section reset.

@Suite("W12 search region & language")
struct SearchRegionTests {

    @Test("Default searchRegion is en-US (preserves pre-W12 hardcoded hl=en/gl=US)")
    func defaultIsEnUS() {
        #expect(AppSettings().searchRegion == "en-US")
        #expect(AppSettings.defaultSearchRegion == "en-US")
        #expect(
            InnerTubeClients.searchLocale(forSearchRegion: AppSettings().searchRegion)
                == InnerTubeLocale.fallback)
    }

    @Test("Old JSON without searchRegion decodes to default and preserves stored values")
    func oldJSONWithoutSearchRegionDecodesToDefault() throws {
        let json = """
            {
                "preferredQuality": "1080p",
                "hideShorts": true
            }
            """
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.searchRegion == "en-US")
        #expect(settings.preferredQuality == .q1080)
        #expect(settings.hideShorts == true)
    }

    @Test("Type-mismatched searchRegion falls back to default, other fields preserved")
    func typeMismatchedSearchRegionFallsBack() throws {
        let json = """
            {
                "searchRegion": 42,
                "preferredQuality": "720p"
            }
            """
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.searchRegion == "en-US")
        #expect(settings.preferredQuality == .q720)
    }

    @Test("searchRegion round-trips through encode/decode")
    func roundTripPreservesSearchRegion() throws {
        var original = AppSettings()
        original.searchRegion = "nl-NL"
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(original))
        #expect(decoded.searchRegion == "nl-NL")
    }

    @Test("Resetting General restores the default searchRegion; other sections leave it alone")
    func resetGeneralRestoresDefault() {
        var settings = AppSettings()
        settings.searchRegion = "de-DE"
        settings.reset(.interface)
        #expect(settings.searchRegion == "de-DE")
        settings.reset(.general)
        #expect(settings.searchRegion == AppSettings.defaultSearchRegion)
    }

    @Test("Presets are capped at 12, unique, and start with system + default")
    func presetsAreCurated() {
        #expect(AppSettings.searchRegionPresets.count <= 12)
        #expect(Set(AppSettings.searchRegionPresets).count == AppSettings.searchRegionPresets.count)
        #expect(AppSettings.searchRegionPresets.first == AppSettings.systemSearchRegion)
        #expect(AppSettings.searchRegionPresets.contains(AppSettings.defaultSearchRegion))
    }

    // MARK: - Resolver

    @Test("Resolver splits preset into hl/gl")
    func resolverSplitsHLGL() {
        #expect(InnerTubeClients.searchLocale(forSearchRegion: "en-US") == InnerTubeLocale(hl: "en", gl: "US"))
        #expect(InnerTubeClients.searchLocale(forSearchRegion: "nl-NL") == InnerTubeLocale(hl: "nl", gl: "NL"))
        #expect(InnerTubeClients.searchLocale(forSearchRegion: "pt-BR") == InnerTubeLocale(hl: "pt", gl: "BR"))
        #expect(InnerTubeClients.searchLocale(forSearchRegion: "ja-JP") == InnerTubeLocale(hl: "ja", gl: "JP"))
    }

    @Test("Resolver normalizes case and underscore separators")
    func resolverNormalizes() {
        #expect(InnerTubeClients.searchLocale(forSearchRegion: "NL-nl") == InnerTubeLocale(hl: "nl", gl: "NL"))
        #expect(InnerTubeClients.searchLocale(forSearchRegion: "de_DE") == InnerTubeLocale(hl: "de", gl: "DE"))
    }

    @Test("Resolver handles script subtags: zh-Hans has no region, zh-Hans-CN does")
    func resolverHandlesScriptSubtag() {
        #expect(InnerTubeClients.searchLocale(forSearchRegion: "zh-Hans") == InnerTubeLocale(hl: "zh", gl: "US"))
        #expect(InnerTubeClients.searchLocale(forSearchRegion: "zh-Hans-CN") == InnerTubeLocale(hl: "zh", gl: "CN"))
    }

    @Test("Resolver defaults gl to US when no region subtag is present")
    func resolverDefaultsGL() {
        #expect(InnerTubeClients.searchLocale(forSearchRegion: "en") == InnerTubeLocale(hl: "en", gl: "US"))
        #expect(InnerTubeClients.searchLocale(forSearchRegion: "fr") == InnerTubeLocale(hl: "fr", gl: "US"))
    }

    @Test("Resolver resolves system against the supplied system identifier")
    func resolverResolvesSystem() {
        #expect(
            InnerTubeClients.searchLocale(forSearchRegion: "system", systemIdentifier: "nl_NL")
                == InnerTubeLocale(hl: "nl", gl: "NL"))
        #expect(
            InnerTubeClients.searchLocale(forSearchRegion: "SYSTEM", systemIdentifier: "de-DE")
                == InnerTubeLocale(hl: "de", gl: "DE"))
        #expect(
            InnerTubeClients.searchLocale(forSearchRegion: "system", systemIdentifier: "en_US")
                == InnerTubeLocale.fallback)
    }

    @Test("Resolver falls back to en/US for malformed values")
    func resolverFallsBackForMalformed() {
        for malformed in ["", "   ", "123", "e-US", "!!!", "system"] {
            let systemIdentifier = malformed == "system" ? "" : "en_US"
            #expect(
                InnerTubeClients.searchLocale(
                    forSearchRegion: malformed, systemIdentifier: systemIdentifier)
                    == InnerTubeLocale.fallback,
                "expected fallback for \(malformed.debugDescription)")
        }
    }

    @Test("Every curated preset resolves to a well-formed locale")
    func presetsResolve() {
        for preset in AppSettings.searchRegionPresets {
            let locale = InnerTubeClients.searchLocale(
                forSearchRegion: preset, systemIdentifier: "en_US")
            #expect((2...3).contains(locale.hl.count), "preset \(preset)")
            #expect(locale.gl.count == 2, "preset \(preset)")
        }
    }

    // MARK: - Context builders

    @Test("Web/TV contexts for the default locale match the pre-W12 hardcoded contexts")
    func contextsMatchPreW12Hardcoded() {
        let web = InnerTubeClients.webClientContext(locale: .fallback)["client"] as? [String: Any]
        #expect(web?["hl"] as? String == "en")
        #expect(web?["gl"] as? String == "US")
        #expect(web?["clientName"] as? String == InnerTubeClients.Web.name)
        #expect(web?["clientVersion"] as? String == InnerTubeClients.Web.version)
        #expect(web?.count == 4)

        let tv = InnerTubeClients.tvClientContext(locale: .fallback)["client"] as? [String: Any]
        #expect(tv?["hl"] as? String == "en")
        #expect(tv?["gl"] as? String == "US")
        #expect(tv?["clientName"] as? String == InnerTubeClients.TV.name)
        #expect(tv?["clientVersion"] as? String == InnerTubeClients.TV.version)
        #expect(tv?.count == 4)
    }

    @Test("Web/TV contexts carry the resolved hl/gl for a non-default region")
    func contextsCarryResolvedLocale() {
        let locale = InnerTubeClients.searchLocale(forSearchRegion: "nl-NL")
        let web = InnerTubeClients.webClientContext(locale: locale)["client"] as? [String: Any]
        #expect(web?["hl"] as? String == "nl")
        #expect(web?["gl"] as? String == "NL")
        let tv = InnerTubeClients.tvClientContext(locale: locale)["client"] as? [String: Any]
        #expect(tv?["hl"] as? String == "nl")
        #expect(tv?["gl"] as? String == "NL")
    }

    // MARK: - InnerTubeAPI integration

    /// Reference box so a test can change the provider value between
    /// context reads, proving the provider is consulted per request.
    private final class RegionBox: @unchecked Sendable {
        var value: String
        init(_ value: String) { self.value = value }
    }

    private func makeAPI(provider: @escaping @Sendable () -> String) -> InnerTubeAPI {
        InnerTubeAPI(
            authToken: nil,
            session: URLSession(configuration: .default),
            searchRegionProvider: provider)
    }

    @Test("InnerTubeAPI resolved locale follows the injected searchRegion provider per read")
    func apiLocaleFollowsProvider() async {
        let box = RegionBox("en-US")
        let api = makeAPI(provider: { box.value })

        #expect(await api.currentSearchLocale() == InnerTubeLocale.fallback)

        // No client recreation: the next request-time read picks up the new value.
        box.value = "nl-NL"
        #expect(await api.currentSearchLocale() == InnerTubeLocale(hl: "nl", gl: "NL"))
    }

    @Test("InnerTubeAPI test-init default provider yields the en/US locale")
    func apiDefaultLocaleIsEnUS() async {
        let api = InnerTubeAPI(authToken: nil, session: URLSession(configuration: .default))
        #expect(await api.currentSearchLocale() == InnerTubeLocale.fallback)
    }
}
