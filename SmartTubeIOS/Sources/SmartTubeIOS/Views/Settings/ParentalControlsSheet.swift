import SmartTubeIOSCore
import SwiftUI

// MARK: - ParentalControlsSheet (#126)
//
// Handles all three PIN-management flows from SettingsView's "Parental Controls"
// section: setting a PIN for the first time, changing it, and removing it. Change and
// remove both require the *current* PIN (or biometrics when enabled) first — otherwise
// anyone with the app open could clear the lock without knowing the PIN.

enum ParentalControlsMode: Identifiable, Hashable {
    case set
    case change
    case remove

    var id: Self { self }
}

struct ParentalControlsSheet: View {
    let mode: ParentalControlsMode
    @Environment(SettingsStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private enum Step {
        case verifyCurrent
        case enterNew
        case confirmNew(firstPIN: String)
    }

    @State private var step: Step
    @State private var errorMessage: String?
    @State private var isAuthenticating = false

    init(mode: ParentalControlsMode) {
        self.mode = mode
        _step = State(initialValue: mode == .set ? .enterNew : .verifyCurrent)
    }

    var body: some View {
        NavigationStack {
            content
                .padding(DesignTokens.Spacing.lg)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .verifyCurrent:
            VStack(spacing: DesignTokens.Spacing.xl) {
                PINKeypadView(
                    title: "Enter Current PIN",
                    errorMessage: errorMessage
                ) { pin in
                    guard SettingsPINHasher.hash(pin) == store.settings.settingsPINHash else {
                        errorMessage = "Incorrect PIN"
                        return
                    }
                    errorMessage = nil
                    handleVerified()
                }
                .accessibilityIdentifier(AccessibilityID.ParentalControls.verifyCurrent)
                biometricUnlockButton
            }
        case .enterNew:
            PINKeypadView(
                title: "Enter New PIN",
                errorMessage: errorMessage
            ) { pin in
                errorMessage = nil
                step = .confirmNew(firstPIN: pin)
            }
            .accessibilityIdentifier(AccessibilityID.ParentalControls.enterNew)

        case .confirmNew(let firstPIN):
            PINKeypadView(
                title: "Confirm New PIN",
                errorMessage: errorMessage
            ) { pin in
                guard pin == firstPIN else {
                    errorMessage = "PINs didn't match. Try again."
                    step = .enterNew
                    return
                }
                store.settings.settingsPINHash = SettingsPINHasher.hash(pin)
                dismiss()
            }
            .accessibilityIdentifier(AccessibilityID.ParentalControls.confirmNew)
        }
    }

    @ViewBuilder
    private var biometricUnlockButton: some View {
        if store.settings.useBiometricsForSettingsLock, BiometricAuthService.shared.isAvailable {
            Button {
                Task { await authenticateWithBiometrics() }
            } label: {
                Label(
                    "Use \(BiometricAuthService.shared.displayName)",
                    systemImage: BiometricAuthService.shared.symbolName
                )
                .font(DesignTokens.Typography.buttonLabel)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .contentShape(Rectangle())
            }
            .disabled(isAuthenticating)
            .accessibilityIdentifier(AccessibilityID.ParentalControls.biometricButton)
        }
    }

    @MainActor
    private func authenticateWithBiometrics() async {
        isAuthenticating = true
        defer { isAuthenticating = false }
        let authenticated = await BiometricAuthService.shared.authenticate(
            reason: "Verify your identity to change parental controls"
        )
        if authenticated {
            errorMessage = nil
            handleVerified()
        }
    }

    @MainActor
    private func handleVerified() {
        switch mode {
        case .change:
            step = .enterNew
        case .remove:
            store.settings.settingsPINHash = nil
            store.settings.appLockEnabled = false
            dismiss()
        case .set:
            break  // unreachable — .set starts at .enterNew
        }
    }
}
