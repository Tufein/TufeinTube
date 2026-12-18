import SmartTubeIOSCore
import SwiftUI

// MARK: - OnboardingView

public struct OnboardingView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var pageIndex = 0
    @State private var showPrivacyPolicy = false
    @ScaledMetric(relativeTo: .largeTitle) private var pageIconSize: CGFloat = 56

    private let onFinish: () -> Void

    private struct Page: Identifiable {
        let id: Int
        let symbol: String
        let title: String
        let message: String
    }

    private let pages: [Page] = [
        Page(
            id: 0,
            symbol: "play.rectangle.fill",
            title: "Welcome to TufeinTube",
            message:
                "A native, privacy-friendly YouTube client for iPhone, iPad and Apple TV. TufeinTube is an independent project and is not affiliated with, endorsed by, or sponsored by YouTube or Google."
        ),
        Page(
            id: 1,
            symbol: "tv.and.mediabox",
            title: "Sign In with Google TV",
            message:
                "Sign in with a Google TV device code to sync your subscriptions, playlists and recommendations. You can also skip sign-in and use the app as a guest."
        ),
        Page(
            id: 2,
            symbol: "shield.lefthalf.filled",
            title: "Community-Powered Features",
            message:
                "SponsorBlock skips sponsor segments, Return YouTube Dislike shows community dislike estimates, and DeArrow replaces clickbait titles and thumbnails. These optional services receive the current video ID and can be disabled in Settings."
        ),
        Page(
            id: 3,
            symbol: "hand.raised.fill",
            title: "Your Privacy",
            message:
                "Watch history, search history and settings stay on this device unless you enable iCloud sync. Analytics and crash reporting are off by default — you can opt in below or later in Settings."
        ),
    ]

    public init(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
    }

    private var theme: AppTheme {
        AppTheme.resolve(themeName: store.settings.themeName, systemScheme: colorScheme)
    }

    private var isLastPage: Bool {
        pageIndex == pages.count - 1
    }

    private var analyticsBinding: Binding<Bool> {
        Binding(
            get: { !store.settings.disableAnalytics },
            set: { enabled in store.settings.disableAnalytics = !enabled }
        )
    }

    public var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()
            VStack(spacing: DesignTokens.Spacing.lg) {
                topBar
                ScrollView {
                    pageContent
                }
                bottomBar
            }
            .padding(DesignTokens.Spacing.lg)
        }
        .accessibilityIdentifier(AccessibilityID.Onboarding.view)
        .sheet(isPresented: $showPrivacyPolicy) {
            NavigationStack {
                PrivacyPolicyView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { showPrivacyPolicy = false }
                        }
                    }
            }
        }
    }

    private var topBar: some View {
        HStack {
            Spacer()
            Button("Skip") { finish() }
                .font(DesignTokens.Typography.buttonLabel)
                .foregroundStyle(theme.secondaryText)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .contentShape(Rectangle())
                .accessibilityIdentifier(AccessibilityID.Onboarding.skipButton)
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        let page = pages[pageIndex]
        VStack(spacing: DesignTokens.Spacing.xl) {
            Image(systemName: page.symbol)
                .font(.system(size: pageIconSize, weight: .semibold))
                .foregroundStyle(theme.primaryText)
                .accessibilityHidden(true)
            Text(page.title)
                .font(.largeTitle.bold())
                .foregroundStyle(theme.primaryText)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(page.message)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if isLastPage {
                analyticsOptIn
            }
        }
        .padding(.vertical, DesignTokens.Spacing.xl)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .id(page.id)
    }

    private var analyticsOptIn: some View {
        VStack(spacing: DesignTokens.Spacing.sm) {
            Toggle("Share anonymous crash reports", isOn: analyticsBinding)
                .foregroundStyle(theme.primaryText)
                .accessibilityIdentifier(AccessibilityID.Onboarding.analyticsToggle)
            Text("Off by default. Requires an app restart to take effect.")
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(theme.secondaryText)
            Button("Privacy Policy") { showPrivacyPolicy = true }
                .font(DesignTokens.Typography.buttonLabel)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .contentShape(Rectangle())
                .accessibilityIdentifier(AccessibilityID.Onboarding.privacyPolicyButton)
        }
        .padding(DesignTokens.Spacing.md)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.large))
    }

    private var bottomBar: some View {
        HStack(spacing: DesignTokens.Spacing.md) {
            if pageIndex > 0 {
                Button("Back") { move(to: pageIndex - 1) }
                    .font(DesignTokens.Typography.buttonLabel)
                    .frame(minHeight: DesignTokens.Layout.minTapTarget)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier(AccessibilityID.Onboarding.backButton)
            }
            Spacer()
            pageIndicator
            Spacer()
            Button {
                if isLastPage {
                    finish()
                } else {
                    move(to: pageIndex + 1)
                }
            } label: {
                Text(isLastPage ? "Get Started" : "Continue")
                    .font(DesignTokens.Typography.buttonLabel)
                    .frame(minHeight: DesignTokens.Layout.minTapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier(AccessibilityID.Onboarding.continueButton)
        }
    }

    private var pageIndicator: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            ForEach(pages.indices, id: \.self) { index in
                Circle()
                    .fill(index == pageIndex ? theme.primaryText : theme.separator)
                    .frame(width: 8, height: 8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(pageIndex + 1) of \(pages.count)")
        .accessibilityIdentifier(AccessibilityID.Onboarding.pageIndicator)
    }

    private func move(to index: Int) {
        DesignTokens.Motion.perform(reduceMotion: reduceMotion, animation: .easeInOut(duration: 0.2)) {
            pageIndex = index
        }
    }

    private func finish() {
        store.settings.hasCompletedOnboarding = true
        onFinish()
    }
}
