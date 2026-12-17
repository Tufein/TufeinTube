import SmartTubeIOSCore
import SwiftUI

// MARK: - LoadStateView
//
// Shared full-area state view for loading, empty, and error states. Uses
// ContentUnavailableView so VoiceOver and Dynamic Type get platform-native
// behavior, with module-localized titles/actions and token-based styling.

struct LoadStateView: View {
    enum Tone: Equatable {
        case neutral
        case error
    }

    @Environment(\.appTheme) private var theme

    let title: LocalizedStringKey
    let systemImage: String
    let message: String?
    let tone: Tone
    let onRetry: (() -> Void)?
    let onDismiss: (() -> Void)?
    let accessibilityID: String

    init(
        title: LocalizedStringKey,
        systemImage: String = AppSymbol.warning,
        message: String? = nil,
        tone: Tone = .error,
        onRetry: (() -> Void)? = nil,
        onDismiss: (() -> Void)? = nil,
        accessibilityID: String
    ) {
        self.title = title
        self.systemImage = systemImage
        self.message = message
        self.tone = tone
        self.onRetry = onRetry
        self.onDismiss = onDismiss
        self.accessibilityID = accessibilityID
    }

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title, bundle: .module)
            } icon: {
                Image(systemName: systemImage)
                    .foregroundStyle(tone == .error ? theme.error : Color.secondary)
            }
        } description: {
            if let message, !message.isEmpty {
                Text(message)
                    .font(DesignTokens.Typography.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
            actionsView
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(accessibilityID)
    }

    @ViewBuilder
    private var actionsView: some View {
        if onRetry != nil || onDismiss != nil {
            VStack(spacing: DesignTokens.Spacing.sm) {
                if let onRetry {
                    Button(action: onRetry) {
                        Label {
                            Text("Retry", bundle: .module)
                        } icon: {
                            Image(systemName: AppSymbol.arrowClockwise)
                        }
                        .font(DesignTokens.Typography.buttonLabel)
                        .frame(
                            minWidth: DesignTokens.Layout.minTapTarget,
                            minHeight: DesignTokens.Layout.minTapTarget
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier(AccessibilityID.LoadState.retryButton)
                }
                if let onDismiss {
                    Button(action: onDismiss) {
                        Text("Dismiss", bundle: .module)
                            .font(DesignTokens.Typography.buttonLabel)
                            .frame(
                                minWidth: DesignTokens.Layout.minTapTarget,
                                minHeight: DesignTokens.Layout.minTapTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier(AccessibilityID.LoadState.dismissButton)
                }
            }
        }
    }
}

// MARK: - InlineErrorView
//
// Compact, non-blocking error banner for feed/search/library surfaces that
// already show content (e.g. pagination failures). Never blocks interaction.

struct InlineErrorView: View {
    @Environment(\.appTheme) private var theme

    let title: LocalizedStringKey
    let message: String?
    let onRetry: (() -> Void)?
    let onDismiss: (() -> Void)?
    let accessibilityID: String

    init(
        title: LocalizedStringKey,
        message: String? = nil,
        onRetry: (() -> Void)? = nil,
        onDismiss: (() -> Void)? = nil,
        accessibilityID: String
    ) {
        self.title = title
        self.message = message
        self.onRetry = onRetry
        self.onDismiss = onDismiss
        self.accessibilityID = accessibilityID
    }

    var body: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.md) {
            Image(systemName: AppSymbol.warning)
                .font(DesignTokens.Typography.subheadlineSemibold)
                .foregroundStyle(theme.error)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                Text(title, bundle: .module)
                    .font(DesignTokens.Typography.subheadlineSemibold)
                    .foregroundStyle(theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)

                if let message, !message.isEmpty {
                    Text(message)
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if onRetry != nil || onDismiss != nil {
                    HStack(spacing: DesignTokens.Spacing.sm) {
                        if let onRetry {
                            Button(action: onRetry) {
                                Text("Retry", bundle: .module)
                                    .font(DesignTokens.Typography.buttonLabel)
                                    .padding(.horizontal, DesignTokens.Spacing.md)
                                    .frame(minHeight: DesignTokens.Layout.minTapTarget)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier(AccessibilityID.LoadState.retryButton)
                        }
                        if let onDismiss {
                            Button(action: onDismiss) {
                                Text("Dismiss", bundle: .module)
                                    .font(DesignTokens.Typography.buttonLabel)
                                    .padding(.horizontal, DesignTokens.Spacing.md)
                                    .frame(minHeight: DesignTokens.Layout.minTapTarget)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier(AccessibilityID.LoadState.dismissButton)
                        }
                    }
                    .padding(.top, DesignTokens.Spacing.xs)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(DesignTokens.Spacing.md)
        .background(
            theme.error.opacity(0.12),
            in: RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                .strokeBorder(theme.error.opacity(0.35), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(accessibilityID)
    }
}

// MARK: - LoadingStateView
//
// Shared labelled loading state so primary screens never show a bare spinner.

struct LoadingStateView: View {
    let title: LocalizedStringKey
    let accessibilityID: String

    init(title: LocalizedStringKey = "Loading…", accessibilityID: String) {
        self.title = title
        self.accessibilityID = accessibilityID
    }

    var body: some View {
        ProgressView {
            Text(title, bundle: .module)
                .font(DesignTokens.Typography.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(accessibilityID)
    }
}
