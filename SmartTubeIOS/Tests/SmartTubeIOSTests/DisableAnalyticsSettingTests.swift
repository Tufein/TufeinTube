import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - DisableAnalyticsSettingTests (#92)

@Suite("AppSettings.disableAnalytics (#92)")
struct DisableAnalyticsSettingTests {

    @Test("defaults to true in TufeinTube (analytics opt-in, off by default)")
    func defaultsToTrue() {
        #expect(AppSettings().disableAnalytics == true)
    }

    @Test("encode/decode round-trip preserves the value")
    func roundTripPreservesValue() throws {
        var original = AppSettings()
        original.disableAnalytics = false

        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: encoded)

        #expect(decoded.disableAnalytics == false)
    }

    @Test("old JSON missing this field decodes to the default instead of failing")
    func missingFieldDecodesToDefault() throws {
        // Mirrors AppSettingsMigrationTests' pattern: a field added after some users
        // already had settings stored must not cause the whole decode to fail.
        let json = "{}".data(using: .utf8)!
        let settings = try JSONDecoder().decode(AppSettings.self, from: json)

        #expect(settings.disableAnalytics == true)
    }
}
