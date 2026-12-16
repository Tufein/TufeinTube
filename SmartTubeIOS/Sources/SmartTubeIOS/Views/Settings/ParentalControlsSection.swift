import SmartTubeIOSCore
import SwiftUI

// MARK: - ParentalControlsSection

struct ParentalControlsSection: View {
    @Environment(SettingsStore.self) private var store
    let filter: SettingsSearchFilter
    let onReset: () -> Void
    @Binding var sheetMode: ParentalControlsMode?
    @Binding var pendingEnableAppLock: Bool

    private let section = SettingsFormSection.parentalControls

    private var appLockBinding: Binding<Bool> {
        Binding(
            get: { store.settings.appLockEnabled },
            set: { newValue in
                if newValue {
                    if store.settings.settingsPINHash == nil {
                        pendingEnableAppLock = true
                        sheetMode = .set
                    } else {
                        store.settings.appLockEnabled = true
                    }
                } else {
                    store.settings.appLockEnabled = false
                }
            }
        )
    }

    var body: some View {
        @Bindable var store = store
        let biometricName = BiometricAuthService.shared.displayName
        let biometricAvailable = BiometricAuthService.shared.isAvailable
        Section {
            pinRows
            if filter.includes(section, row: "App Lock") {
                Toggle("App Lock", isOn: appLockBinding)
                    .accessibilityIdentifier(AccessibilityID.Settings.appLockToggle)
            }
            if store.settings.appLockEnabled && filter.includes(section, row: "Biometrics for App Lock") {
                Toggle("Use \(biometricName) for App Lock", isOn: $store.settings.useBiometricsForAppLock)
                    .disabled(!biometricAvailable)
                    .accessibilityIdentifier(AccessibilityID.Settings.biometricsAppLockToggle)
            }
            if store.settings.settingsPINHash != nil,
                filter.includes(section, row: "Biometrics for Settings Lock")
            {
                Toggle(
                    "Use \(biometricName) to Change or Remove PIN", isOn: $store.settings.useBiometricsForSettingsLock
                )
                .disabled(!biometricAvailable)
                .accessibilityIdentifier(AccessibilityID.Settings.biometricsSettingsLockToggle)
            }
            if filter.includes(section, row: "Safe Mode") {
                Toggle("Safe Mode", isOn: $store.settings.safeModeEnabled)
                    .accessibilityIdentifier(AccessibilityID.Settings.safeModeToggle)
            }
            SettingsResetButton(section: .parentalControls, action: onReset)
        } header: {
            Text(section.title)
        } footer: {
            Text(
                "A PIN protects this Settings screen. App Lock asks for the PIN (or \(biometricName) when enabled) on every cold start and whenever the app returns from the background. The PIN is never cleared by a section reset."
            )
        }
    }

    @ViewBuilder
    private var pinRows: some View {
        if store.settings.settingsPINHash == nil {
            if filter.includes(section, row: "Set PIN") {
                Button("Set PIN") { sheetMode = .set }
                    .accessibilityIdentifier(AccessibilityID.Settings.setPINButton)
            }
        } else {
            if filter.includes(section, row: "Change PIN") {
                Button("Change PIN") { sheetMode = .change }
                    .accessibilityIdentifier(AccessibilityID.Settings.changePINButton)
            }
            if filter.includes(section, row: "Remove PIN") {
                Button("Remove PIN", role: .destructive) { sheetMode = .remove }
                    .accessibilityIdentifier(AccessibilityID.Settings.removePINButton)
            }
        }
    }
}
