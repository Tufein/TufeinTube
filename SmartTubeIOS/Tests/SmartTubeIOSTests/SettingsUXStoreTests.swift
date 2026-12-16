import Foundation
import SwiftUI
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - SettingsStore UX tests (UX-04)

@Suite("SettingsStore UX-04")
@MainActor
struct SettingsStoreUXTests {

    private func makeDefaults() -> (UserDefaults, String)? {
        let suite = "test-settings-ux-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return nil }
        return (defaults, suite)
    }

    @Test("resetSection only resets the requested section and keeps PIN hash")
    func resetSectionScoped() {
        guard let (defaults, suite) = makeDefaults() else {
            Issue.record("Unable to create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        let pinHash = SettingsPINHasher.hash("1234")
        store.settings.settingsPINHash = pinHash
        store.settings.themeName = .oled
        store.settings.density = .compact
        store.settings.playbackSpeed = 1.5
        store.settings.holdForSpeedRate = 3.0

        store.resetSection(.interface)

        let defaultsSettings = AppSettings()
        #expect(store.settings.themeName == defaultsSettings.themeName)
        #expect(store.settings.density == defaultsSettings.density)
        #expect(store.settings.playbackSpeed == 1.5)
        #expect(store.settings.holdForSpeedRate == 3.0)
        #expect(store.settings.settingsPINHash == pinHash)
    }

    @Test("export/import restores settings while preserving the local PIN hash")
    func exportImportPreservesLocalPIN() throws {
        guard let (defaults, suite) = makeDefaults() else {
            Issue.record("Unable to create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        store.settings.themeName = .oled
        store.settings.playbackSpeed = 1.75
        store.settings.blockedKeywords = ["spoilers"]
        store.settings.settingsPINHash = SettingsPINHasher.hash("1111")

        let exported = try store.exportSettingsData()
        store.settings.themeName = .light
        store.settings.playbackSpeed = 1.0
        store.settings.blockedKeywords = []
        let localHash = SettingsPINHasher.hash("2222")
        store.settings.settingsPINHash = localHash

        try store.importSettingsData(exported)

        #expect(store.settings.themeName == .oled)
        #expect(store.settings.playbackSpeed == 1.75)
        #expect(store.settings.blockedKeywords == ["spoilers"])
        #expect(store.settings.settingsPINHash == localHash)
    }

    @Test("importing invalid data throws and leaves settings unchanged")
    func importInvalidDataDoesNotMutate() {
        guard let (defaults, suite) = makeDefaults() else {
            Issue.record("Unable to create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        store.settings.themeName = .oled
        store.settings.playbackSpeed = 1.25

        #expect(throws: SettingsTransferError.invalidFormat) {
            try store.importSettingsData(Data("garbage".utf8))
        }
        #expect(store.settings.themeName == .oled)
        #expect(store.settings.playbackSpeed == 1.25)
    }
}

// MARK: - Design tokens and theme mapping (VX-07 / UX-01)

@Suite("Theme mapping and design tokens (VX-07 / UX-01)")
struct DesignTokensUXTests {

    @Test("ThemeName.colorScheme maps system/dark/light/OLED correctly")
    func themeNameColorSchemeMapping() {
        #expect(AppSettings.ThemeName.system.colorScheme == nil)
        #expect(AppSettings.ThemeName.dark.colorScheme == .dark)
        #expect(AppSettings.ThemeName.light.colorScheme == .light)
        #expect(AppSettings.ThemeName.oled.colorScheme == .dark)
        #expect(AppSettings.ThemeName.oled.isOLED)
        #expect(!AppSettings.ThemeName.dark.isOLED)
    }

    @Test("Theme picker cases include OLED")
    func themeNameIncludesOLED() {
        #expect(AppSettings.ThemeName.allCases.contains(.oled))
    }

    @Test("OLED palette uses pure black while dark/light do not")
    func oledPaletteIsPureBlack() {
        #expect(AppTheme.oled.backgroundHex == 0x000000)
        #expect(AppTheme.oled.isOLED)
        #expect(AppTheme.dark.backgroundHex != 0x000000)
        #expect(AppTheme.light.backgroundHex != 0x000000)
        #expect(AppTheme.dark.backgroundHex != AppTheme.light.backgroundHex)
        #expect(AppTheme.resolve(themeName: .oled, systemScheme: .light) == .oled)
        #expect(AppTheme.resolve(themeName: .dark, systemScheme: .light) == .dark)
        #expect(AppTheme.resolve(themeName: .light, systemScheme: .dark) == .light)
        #expect(AppTheme.resolve(themeName: .system, systemScheme: .dark) == .dark)
        #expect(AppTheme.resolve(themeName: .system, systemScheme: .light) == .light)
    }

    @Test("Reduce Motion disables motion helpers")
    func reduceMotionDisablesMotion() {
        #expect(!DesignTokens.Motion.shouldAnimate(reduceMotion: true))
        #expect(DesignTokens.Motion.shouldAnimate(reduceMotion: false))
        #expect(DesignTokens.Motion.animation(reduceMotion: true) == nil)
        #expect(DesignTokens.Motion.animation(reduceMotion: false) != nil)
    }
}

// MARK: - App lock policy (VX-08)

@Suite("App lock policy (VX-08)")
struct AppLockPolicyTests {

    @Test("Lock requires both enabled flag and a non-empty PIN hash")
    func lockRequiresEnabledAndHash() {
        #expect(!AppLockPolicy.requiresLock(appLockEnabled: false, pinHash: "abc"))
        #expect(!AppLockPolicy.requiresLock(appLockEnabled: true, pinHash: nil))
        #expect(!AppLockPolicy.requiresLock(appLockEnabled: true, pinHash: ""))
        #expect(AppLockPolicy.requiresLock(appLockEnabled: true, pinHash: "abc"))
    }

    @Test("Cold start locks whenever configured")
    func coldStartLock() {
        #expect(AppLockPolicy.shouldLockOnColdStart(appLockEnabled: true, pinHash: "abc"))
        #expect(!AppLockPolicy.shouldLockOnColdStart(appLockEnabled: false, pinHash: "abc"))
        #expect(!AppLockPolicy.shouldLockOnColdStart(appLockEnabled: true, pinHash: nil))
    }

    @Test("Background transition only locks when app was actually backgrounded")
    func activationLock() {
        #expect(
            AppLockPolicy.shouldLockOnActivation(
                appLockEnabled: true, pinHash: "abc", wasBackgrounded: true))
        #expect(
            !AppLockPolicy.shouldLockOnActivation(
                appLockEnabled: true, pinHash: "abc", wasBackgrounded: false))
        #expect(
            !AppLockPolicy.shouldLockOnActivation(
                appLockEnabled: false, pinHash: "abc", wasBackgrounded: true))
        #expect(
            !AppLockPolicy.shouldLockOnActivation(
                appLockEnabled: true, pinHash: nil, wasBackgrounded: true))
    }
}

// MARK: - Diagnostics redaction (UX-04)

@Suite("Diagnostics redaction (UX-04)")
struct DiagnosticsRedactorUXTests {

    @Test("Tokens, passwords and PINs are redacted")
    func redactsTokensAndPINs() {
        let input = "Authorization: Bearer abc.def.ghi access_token=secret123 pin=4829 user=ok"
        let output = DiagnosticsRedactor.redact(input)
        #expect(!output.contains("abc.def.ghi"))
        #expect(!output.contains("secret123"))
        #expect(!output.contains("4829"))
        #expect(output.contains("[REDACTED]"))
        #expect(output.contains("user=ok"))
    }

    @Test("Normal log lines are left untouched")
    func leavesNormalTextAlone() {
        let input = "Playback started videoId=dQw4w9WgXcQ"
        #expect(DiagnosticsRedactor.redact(input) == input)
    }
}

// MARK: - AccessibilityID registry (UX-06)

@Suite("Accessibility ID registry (UX-06)")
struct AccessibilityIDUXTests {

    @Test("Existing settings identifiers are preserved byte-for-byte")
    func existingSettingsIDsPreserved() {
        #expect(AccessibilityID.Settings.hideShortsToggle == "settings.hideShortsToggle")
        #expect(AccessibilityID.Settings.sponsorBlockToggle == "settings.sponsorBlockToggle")
        #expect(AccessibilityID.Settings.resetAllButton == "settings.resetAllButton")
        #expect(AccessibilityID.Settings.signInButton == "settings.signInButton")
        #expect(AccessibilityID.Settings.preferredQualityPicker == "settings.preferredQualityPicker")
        #expect(AccessibilityID.Settings.preferredAudioLanguageRow == "settings.preferredAudioLanguageRow")
        #expect(AccessibilityID.Settings.seekBackRow == "settings.seekBackRow")
        #expect(AccessibilityID.Settings.disableAnalyticsToggle == "settings.disableAnalyticsToggle")
        #expect(AccessibilityID.PINKeypad.digit(7) == "pinKeypad.digit7")
        #expect(AccessibilityID.PINKeypad.delete == "pinKeypad.delete")
    }

    @Test("New audio-only toggle deliberately avoids the legacy forbidden ID")
    func audioOnlyIDIsDistinct() {
        #expect(AccessibilityID.Settings.audioOnlyModeToggle == "settings.audioOnlyModeToggle")
        #expect(AccessibilityID.Settings.audioOnlyModeToggle != "settings.audioOnlyToggle")
        #expect(AccessibilityID.Settings.resetSectionButton("player") == "settings.resetSection.player")
        #expect(AccessibilityID.Settings.sponsorBlockCategory("sponsor") == "settings.sponsorBlock.sponsor")
    }
}
