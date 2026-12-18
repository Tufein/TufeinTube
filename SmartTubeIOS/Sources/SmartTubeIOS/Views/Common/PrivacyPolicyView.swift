import SmartTubeIOSCore
import SwiftUI

// MARK: - PrivacyPolicyView

struct PrivacyPolicyView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(SettingsStore.self) private var store

    private var theme: AppTheme {
        AppTheme.resolve(themeName: store.settings.themeName, systemScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
                Text("Privacy Policy")
                    .font(.largeTitle.bold())
                    .foregroundStyle(theme.primaryText)
                    .accessibilityAddTraits(.isHeader)

                policySection(
                    title: "No Affiliation",
                    body:
                        "TufeinTube is an independent client. It is not affiliated with, endorsed by, or sponsored by YouTube or Google."
                )
                policySection(
                    title: "Your Data Stays on Your Device",
                    body:
                        "Settings, watch history, search history and saved positions are stored locally on this device. If you enable iCloud sync, that data is synced through your private iCloud account."
                )
                policySection(
                    title: "External Services",
                    body:
                        "When enabled, TufeinTube sends the current video ID to external community services: SponsorBlock (sponsor.ajay.app), Return YouTube Dislike (returnyoutubedislikeapi.com) and DeArrow (sponsor.ajay.app). These requests do not include your Google account credentials. You can disable each feature in Settings."
                )
                policySection(
                    title: "Analytics & Crash Reporting",
                    body:
                        "Analytics and crash reporting are off by default. If you explicitly opt in, Firebase Crashlytics may collect anonymous crash diagnostics and breadcrumbs to help fix problems. You can turn this off again in Settings."
                )
                policySection(
                    title: "Google Sign-In",
                    body:
                        "Signing in uses Google's TV device-code flow to authorize access to your YouTube subscriptions and playlists. TufeinTube never receives your Google password."
                )

                if let url = AppLinks.privacyPolicyURL {
                    Link(destination: url) {
                        Label("Read the full online privacy policy", systemImage: "safari")
                    }
                    .accessibilityIdentifier(AccessibilityID.PrivacyPolicy.onlineLink)
                }
            }
            .padding(DesignTokens.Spacing.lg)
            .frame(maxWidth: 640, alignment: .leading)
        }
        .background(theme.background.ignoresSafeArea())
        .navigationTitle("Privacy Policy")
        #if os(iOS)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .accessibilityIdentifier(AccessibilityID.PrivacyPolicy.view)
    }

    private func policySection(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            Text(title)
                .font(DesignTokens.Typography.headline)
                .foregroundStyle(theme.primaryText)
            Text(body)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
