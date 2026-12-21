import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - SettingsTransferCodecTests (UX-04)

@Suite("Settings export/import codec (UX-04)")
struct SettingsTransferCodecTests {

    @Test("Export round-trips settings and omits PIN hash")
    func exportRoundTrip() throws {
        var original = AppSettings()
        original.themeName = .oled
        original.density = .compact
        original.incognitoModeEnabled = true
        original.blockedKeywords = ["spoiler", "clickbait"]
        original.rydRatioStyle = .pill
        original.customPlaybackSpeeds = [1.15, 2.25]
        original.captionStyle = .init(size: .large, backgroundOpacity: 0.5, highContrast: true)
        original.queueRepeatMode = .all
        original.gestureEdgeZoneFraction = 0.25
        original.appLockEnabled = true
        original.settingsPINHash = SettingsPINHasher.hash("1234")

        let pinHash = SettingsPINHasher.hash("1234")
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let data = try SettingsTransferCodec.encodeExport(settings: original, date: date)
        guard let json = String(data: data, encoding: .utf8) else {
            Issue.record("Export data was not valid UTF-8")
            return
        }
        #expect(!json.contains("settingsPINHash"))
        #expect(!json.contains(pinHash))

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let envelope = try decoder.decode(SettingsExportEnvelope.self, from: data)
        #expect(envelope.formatVersion == SettingsExportEnvelope.currentFormatVersion)
        #expect(envelope.settings.settingsPINHash == nil)
        #expect(abs(envelope.exportedAt.timeIntervalSince(date)) < 1)

        let imported = try SettingsTransferCodec.decodeImport(data, preservingPINHash: "local-hash")
        #expect(imported.settingsPINHash == "local-hash")
        #expect(imported.themeName == .oled)
        #expect(imported.density == .compact)
        #expect(imported.incognitoModeEnabled)
        #expect(imported.blockedKeywords == ["spoiler", "clickbait"])
        #expect(imported.rydRatioStyle == .pill)
        #expect(imported.customPlaybackSpeeds == [1.15, 2.25])
        #expect(
            imported.captionStyle
                == AppSettings.CaptionStylePreference(size: .large, backgroundOpacity: 0.5, highContrast: true)
        )
        #expect(imported.queueRepeatMode == .all)
        #expect(abs(imported.gestureEdgeZoneFraction - 0.25) < 0.0001)
        #expect(imported.appLockEnabled)
    }

    @Test("Import ignores a PIN hash embedded in a tampered file")
    func importIgnoresEmbeddedPinHash() throws {
        var tampered = AppSettings()
        tampered.settingsPINHash = "attacker-controlled-hash"
        let envelope = SettingsExportEnvelope(exportedAt: Date(), settings: tampered)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(envelope)

        let importedWithoutLocal = try SettingsTransferCodec.decodeImport(data, preservingPINHash: nil)
        #expect(importedWithoutLocal.settingsPINHash == nil)

        let importedWithLocal = try SettingsTransferCodec.decodeImport(data, preservingPINHash: "local")
        #expect(importedWithLocal.settingsPINHash == "local")
    }

    @Test("Transcript language round-trips through export/import")
    func transcriptLanguageExportRoundTrip() throws {
        var original = AppSettings()
        original.transcriptLanguageCode = "pt-BR"

        let data = try SettingsTransferCodec.encodeExport(settings: original, date: Date())
        let imported = try SettingsTransferCodec.decodeImport(data, preservingPINHash: nil)

        #expect(imported.transcriptLanguageCode == "pt-BR")
    }

    @Test("Invalid JSON throws invalidFormat")
    func invalidFormat() {
        #expect(throws: SettingsTransferError.invalidFormat) {
            _ = try SettingsTransferCodec.decodeImport(Data("not json".utf8), preservingPINHash: nil)
        }
    }

    @Test("Unsupported format version is rejected")
    func unsupportedVersion() throws {
        let json = """
            {"formatVersion": 99, "exportedAt": "2026-01-01T00:00:00Z", "settings": {}}
            """
        #expect(throws: SettingsTransferError.unsupportedVersion(99)) {
            _ = try SettingsTransferCodec.decodeImport(Data(json.utf8), preservingPINHash: nil)
        }
    }
}

// MARK: - SettingsSectionResetTests (UX-04)

@Suite("Per-section settings reset (UX-04)")
struct SettingsSectionResetTests {

    @Test("Reset interface leaves player and gestures untouched")
    func resetInterfaceIsScoped() {
        var settings = AppSettings()
        settings.themeName = .oled
        settings.density = .compact
        settings.showContinueWatchingShelf = false
        settings.hideShortsRow = true
        settings.playbackSpeed = 1.75
        settings.hidePlayerTopControls = true
        settings.gestureSensitivity = .loose
        settings.safeModeEnabled = true

        settings.reset(.interface)

        let defaults = AppSettings()
        #expect(settings.themeName == defaults.themeName)
        #expect(settings.density == defaults.density)
        #expect(settings.showContinueWatchingShelf == defaults.showContinueWatchingShelf)
        #expect(settings.hideShortsRow == defaults.hideShortsRow)
        #expect(settings.playbackSpeed == 1.75)
        #expect(settings.hidePlayerTopControls)
        #expect(settings.gestureSensitivity == .loose)
        #expect(settings.safeModeEnabled)
    }

    @Test("Reset captions clears the transcript language and leaves other sections untouched")
    func resetCaptionsClearsTranscriptLanguage() {
        var settings = AppSettings()
        settings.transcriptLanguageCode = "es"
        settings.preferredCaptionLanguage = "fr"
        settings.captionStyle = .init(size: .large, backgroundOpacity: 1.0, highContrast: true)
        settings.playbackSpeed = 1.75

        settings.reset(.captions)

        let defaults = AppSettings()
        #expect(settings.transcriptLanguageCode == defaults.transcriptLanguageCode)
        #expect(settings.preferredCaptionLanguage == defaults.preferredCaptionLanguage)
        #expect(settings.captionStyle == defaults.captionStyle)
        #expect(settings.playbackSpeed == 1.75, "Other sections are untouched")
    }

    @Test("Transcript language normalizes whitespace and maps blanks to nil")
    func transcriptLanguageNormalization() {
        var settings = AppSettings()
        settings.transcriptLanguageCode = "  es-MX  "
        #expect(settings.transcriptLanguageCode == "es-MX", "Stored codes are trimmed on assignment")

        settings.transcriptLanguageCode = "   "
        #expect(settings.transcriptLanguageCode == nil, "Whitespace-only codes mean unset")

        #expect(AppSettings.normalizedTranscriptLanguageCode(" en ") == "en")
        #expect(AppSettings.normalizedTranscriptLanguageCode("") == nil)
        #expect(AppSettings.normalizedTranscriptLanguageCode(nil) == nil)
    }

    @Test("Reset parental controls keeps the PIN hash and scoped toggles")
    func resetParentalControlsKeepsPIN() {
        var settings = AppSettings()
        let pinHash = SettingsPINHasher.hash("4321")
        settings.settingsPINHash = pinHash
        settings.appLockEnabled = true
        settings.useBiometricsForAppLock = false
        settings.useBiometricsForSettingsLock = false
        settings.safeModeEnabled = true
        settings.themeName = .oled

        settings.reset(.parentalControls)

        let defaults = AppSettings()
        #expect(settings.settingsPINHash == pinHash)
        #expect(settings.appLockEnabled == defaults.appLockEnabled)
        #expect(settings.useBiometricsForAppLock == defaults.useBiometricsForAppLock)
        #expect(settings.useBiometricsForSettingsLock == defaults.useBiometricsForSettingsLock)
        #expect(settings.safeModeEnabled == defaults.safeModeEnabled)
        #expect(settings.themeName == .oled)
    }

    @Test("Resetting every section restores defaults except onboarding and PIN hash")
    func allSectionsReset() throws {
        var settings = AppSettings()
        let pinHash = SettingsPINHasher.hash("2468")
        settings.settingsPINHash = pinHash
        settings.hasCompletedOnboarding = true
        settings.themeName = .oled
        settings.playbackSpeed = 2.0
        settings.rydShowExactCounts = true
        settings.rydShowPercentage = false
        settings.rydRatioStyle = .hidden
        settings.sponsorBlockEnabled = false
        settings.hideSponsorToasts = true
        settings.deArrowEnabled = true
        settings.appLockEnabled = true
        settings.useBiometricsForAppLock = false
        settings.useBiometricsForSettingsLock = false
        settings.safeModeEnabled = true
        settings.incognitoModeEnabled = true
        settings.contentFiltersEnabled = true
        settings.blockedKeywords = ["x"]
        settings.captionStyle = .init(size: .large, backgroundOpacity: 1.0, highContrast: true)
        settings.transcriptLanguageCode = "es"
        settings.holdForSpeedRate = 3.0
        settings.gestureHUDStyle = .off
        settings.hapticsStrength = .heavy
        settings.queueRepeatMode = .all
        settings.sleepTimerFadeOutEnabled = false
        settings.historyState = .disabled
        settings.watchPageShowComments = false
        settings.disableAnalytics = false

        for section in SettingsSection.allCases {
            settings.reset(section)
        }

        var expected = AppSettings()
        expected.settingsPINHash = pinHash
        expected.hasCompletedOnboarding = true
        // Dictionaries with non-String keys encode as alternating arrays whose
        // element order is unspecified; compare that dictionary directly.
        #expect(settings.sponsorBlockActions == expected.sponsorBlockActions)
        var normalizedSettings = settings
        var normalizedExpected = expected
        normalizedSettings.sponsorBlockActions = [:]
        normalizedExpected.sponsorBlockActions = [:]
        #expect(try canonicalJSON(normalizedSettings) == canonicalJSON(normalizedExpected))
        #expect(settings.settingsPINHash == pinHash)
    }

    private func canonicalJSON(_ settings: AppSettings) throws -> String {
        let data = try JSONEncoder().encode(settings)
        let object = try JSONSerialization.jsonObject(with: data)
        let sorted = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        guard let string = String(data: sorted, encoding: .utf8) else {
            throw SettingsTransferError.invalidFormat
        }
        return string
    }
}
