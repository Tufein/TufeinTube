import Foundation
import SwiftUI
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Settings / onboarding surface compatibility (UX-01, UX-06)
//
// Pins the accessibility identifiers and settings-search row strings used by
// the Settings, onboarding, sign-in and privacy surfaces so the design-token
// migration cannot silently rename a control or break settings search.

@Suite("Settings surfaces identifier compatibility")
struct SettingsSurfacesCompatibilityTests {

    @Test("Settings form and search identifiers are byte-identical")
    func settingsFormIdentifiers() {
        #expect(AccessibilityID.Settings.form == "settings.form")
        #expect(AccessibilityID.Settings.searchField == "settings.searchField")
        #expect(AccessibilityID.Settings.searchClearButton == "settings.searchClearButton")
        #expect(AccessibilityID.Settings.resetSectionButton("player") == "settings.resetSection.player")
        #expect(AccessibilityID.Settings.resetAllButton == "settings.resetAllButton")
        #expect(AccessibilityID.Settings.exportSettingsButton == "settings.exportSettingsButton")
        #expect(AccessibilityID.Settings.importSettingsButton == "settings.importSettingsButton")
        #expect(AccessibilityID.Settings.signInButton == "settings.signInButton")
        #expect(AccessibilityID.Settings.channelLink == "settings.channelLink")
        #expect(AccessibilityID.Settings.accountRow("abc") == "settings.account.row.abc")
        #expect(AccessibilityID.Settings.accountRemoveButton("abc") == "settings.account.remove.abc")
        #expect(AccessibilityID.Settings.channelMuteToggle("chan") == "settings.channelNotifications.mute.chan")
    }

    @Test("PIN, app-lock and parental-control identifiers are byte-identical")
    func pinIdentifiers() {
        #expect(AccessibilityID.PINKeypad.dots == "pinKeypad.dots")
        #expect(AccessibilityID.PINKeypad.delete == "pinKeypad.delete")
        #expect(AccessibilityID.PINKeypad.errorMessage == "pinKeypad.errorMessage")
        #expect(AccessibilityID.PINKeypad.settingsLockView == "settingsPINLock")
        #expect(AccessibilityID.PINKeypad.digit(7) == "pinKeypad.digit7")
        #expect(AccessibilityID.AppLock.view == "appLock.view")
        #expect(AccessibilityID.AppLock.biometricButton == "appLock.biometricButton")
        #expect(AccessibilityID.ParentalControls.verifyCurrent == "parentalControls.verifyCurrent")
        #expect(AccessibilityID.ParentalControls.enterNew == "parentalControls.enterNew")
        #expect(AccessibilityID.ParentalControls.confirmNew == "parentalControls.confirmNew")
        #expect(AccessibilityID.ParentalControls.biometricButton == "parentalControls.biometricButton")
        #expect(AccessibilityID.Settings.setPINButton == "settings.setPINButton")
    }

    @Test("Onboarding, privacy, blocked-keyword and channel-switcher identifiers are stable")
    func onboardingAndPrivacyIdentifiers() {
        #expect(AccessibilityID.Onboarding.view == "onboarding.view")
        #expect(AccessibilityID.Onboarding.skipButton == "onboarding.skipButton")
        #expect(AccessibilityID.Onboarding.backButton == "onboarding.backButton")
        #expect(AccessibilityID.Onboarding.continueButton == "onboarding.continueButton")
        #expect(AccessibilityID.Onboarding.analyticsToggle == "onboarding.analyticsToggle")
        #expect(AccessibilityID.Onboarding.privacyPolicyButton == "onboarding.privacyPolicyButton")
        #expect(AccessibilityID.Onboarding.pageIndicator == "onboarding.pageIndicator")
        #expect(AccessibilityID.PrivacyPolicy.view == "privacyPolicy.view")
        #expect(AccessibilityID.PrivacyPolicy.onlineLink == "privacyPolicy.onlineLink")
        #expect(AccessibilityID.BlockedKeywords.addField == "settings.blockedKeywords.addField")
        #expect(AccessibilityID.BlockedKeywords.addButton == "settings.blockedKeywords.addButton")
        #expect(AccessibilityID.BlockedKeywords.errorMessage == "settings.blockedKeywords.error")
        #expect(AccessibilityID.BlockedKeywords.emptyState == "settings.blockedKeywords.emptyState")
        #expect(AccessibilityID.ChannelSwitcher.list == "channelSwitcher.list")
        #expect(AccessibilityID.ChannelSwitcher.signInButton == "channelSwitcher.signInButton")
        #expect(AccessibilityID.ChannelSwitcher.retryButton == "channelSwitcher.retryButton")
        #expect(AccessibilityID.ChannelSwitcher.row("page1") == "channelSwitcher.row.page1")
        #expect(AccessibilityID.ChannelSwitcher.row(nil) == "channelSwitcher.row.primary")
        #expect(AccessibilityID.Diagnostics.view == "settings.diagnostics.view")
        #expect(AccessibilityID.Diagnostics.logsText == "settings.diagnostics.logsText")
        #expect(AccessibilityID.Diagnostics.refreshButton == "settings.diagnostics.refreshButton")
        #expect(AccessibilityID.Diagnostics.shareButton == "settings.diagnostics.shareButton")
        #expect(AccessibilityID.Diagnostics.clearCachesButton == "settings.diagnostics.clearCachesButton")
    }

    @Test("Scoped identifiers are unique across the settings surfaces")
    func scopedIdentifiersUnique() {
        let identifiers = [
            AccessibilityID.Settings.form,
            AccessibilityID.Settings.searchField,
            AccessibilityID.Settings.searchClearButton,
            AccessibilityID.PINKeypad.dots,
            AccessibilityID.PINKeypad.delete,
            AccessibilityID.AppLock.view,
            AccessibilityID.Onboarding.view,
            AccessibilityID.PrivacyPolicy.view,
            AccessibilityID.BlockedKeywords.addField,
            AccessibilityID.ChannelSwitcher.list,
            AccessibilityID.Diagnostics.view,
        ]
        #expect(Set(identifiers).count == identifiers.count)
    }

    @Test("Settings search still matches its row strings and keywords")
    func settingsSearchRowsPreserved() {
        let exportFilter = SettingsSearchFilter(query: "export")
        #expect(exportFilter.isSectionVisible(.about))
        #expect(exportFilter.includes(.about, row: "Export Settings"))
        #expect(exportFilter.includes(.about, row: "Import Settings"))
        #expect(exportFilter.includes(.about, row: "Reset All Settings"))

        let pinFilter = SettingsSearchFilter(query: "pin")
        #expect(pinFilter.isSectionVisible(.parentalControls))
        #expect(pinFilter.includes(.parentalControls, row: "Set PIN"))

        #expect(SettingsFormSection.about.rows.contains("Version"))
        #expect(SettingsFormSection.about.rows.contains("Privacy Policy"))
        #expect(SettingsFormSection.about.rows.contains("Replay Onboarding"))
        #expect(SettingsFormSection.player.rows.contains("Playback Speed"))
        #expect(SettingsFormSection.privacy.rows.contains("Blocked Keywords"))
        #expect(SettingsFormSection.interface.rows.contains("Theme"))
    }

    @Test("Design-token tap target and Dynamic Type scaling invariants hold")
    func tokenInvariants() {
        #expect(DesignTokens.Layout.minTapTarget == 44)

        let categories: [ContentSizeCategory] = [
            .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge,
            .extraExtraExtraLarge, .accessibilityMedium, .accessibilityLarge,
            .accessibilityExtraLarge, .accessibilityExtraExtraLarge,
            .accessibilityExtraExtraExtraLarge,
        ]
        let factors = categories.map { DesignTokens.Typography.scaleFactor(for: $0) }
        for (previous, next) in zip(factors, factors.dropFirst()) {
            #expect(next >= previous)
        }
        #expect(
            DesignTokens.Typography.scaledPointSize(56, for: .accessibilityExtraExtraExtraLarge)
                > DesignTokens.Typography.scaledPointSize(56, for: .large))
    }
}
