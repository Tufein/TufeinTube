import SmartTubeIOSCore
import SwiftUI

// MARK: - AppLockView

struct AppLockView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme

    let expectedHash: String
    let onUnlock: () -> Void

    @State private var errorMessage: String?
    @State private var isAuthenticating = false

    private var theme: AppTheme {
        AppTheme.resolve(themeName: store.settings.themeName, systemScheme: colorScheme)
    }

    var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: DesignTokens.Spacing.xl) {
                    PINKeypadView(
                        title: "App Locked",
                        subtitle: "Enter PIN to unlock",
                        errorMessage: errorMessage
                    ) { pin in
                        if SettingsPINHasher.hash(pin) == expectedHash {
                            errorMessage = nil
                            onUnlock()
                        } else {
                            errorMessage = "Incorrect PIN"
                        }
                    }
                    if store.settings.useBiometricsForAppLock, BiometricAuthService.shared.isAvailable {
                        Button {
                            Task { await unlockWithBiometrics() }
                        } label: {
                            Label(
                                "Unlock with \(BiometricAuthService.shared.displayName)",
                                systemImage: BiometricAuthService.shared.symbolName
                            )
                            .font(DesignTokens.Typography.buttonLabel)
                            .frame(minHeight: DesignTokens.Layout.minTapTarget)
                            .contentShape(Rectangle())
                        }
                        .disabled(isAuthenticating)
                        .accessibilityIdentifier(AccessibilityID.AppLock.biometricButton)
                    }
                }
                .padding(.vertical, DesignTokens.Spacing.xl)
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityIdentifier(AccessibilityID.AppLock.view)
        .task {
            await attemptAutomaticBiometricUnlock()
        }
    }

    @MainActor
    private func attemptAutomaticBiometricUnlock() async {
        guard store.settings.useBiometricsForAppLock, BiometricAuthService.shared.isAvailable else { return }
        await unlockWithBiometrics()
    }

    @MainActor
    private func unlockWithBiometrics() async {
        isAuthenticating = true
        defer { isAuthenticating = false }
        let authenticated = await BiometricAuthService.shared.authenticate(reason: "Unlock TufeinTube")
        if authenticated {
            errorMessage = nil
            onUnlock()
        }
    }
}
