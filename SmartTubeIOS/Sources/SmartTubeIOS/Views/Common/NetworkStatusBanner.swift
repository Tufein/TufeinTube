import SwiftUI

// MARK: - NetworkStatusBannerCopy
//
// Calm, static copy for the offline/online banner (UX-03). Kept as constants
// so unit tests can pin the wording without rendering SwiftUI. SF Symbol names
// are literals here because `AppSymbol` is owned outside this workstream;
// `wifi.slash` / `wifi` are the platform offline/online glyphs.

enum NetworkStatusBannerCopy {
    static let offlineTitle = "You're offline"
    static let offlineMessage = "Showing what you've already loaded. Fresh content will appear when you reconnect."
    static let offlineAccessibilityLabel = "You're offline. Showing loaded content."
    static let onlineTitle = "Back online…"
    static let onlineMessage = "Refreshing…"
    static let onlineAccessibilityLabel = "Back online. Refreshing."
    static let offlineSymbol = "wifi.slash"
    static let onlineSymbol = "wifi"

    /// Byte-compatible with the `AccessibilityID` naming scheme. The canonical
    /// definition lives in `AccessibilityID.swift` (owned by another
    /// workstream); do not rename without updating UI tests.
    static let accessibilityID = "networkStatus.banner"
}

// MARK: - NetworkStatusBanner
//
// Non-blocking offline/online banner for feed surfaces. Shows a calm persistent
// banner while offline (already-loaded content stays visible underneath), then
// a brief "Back online…" confirmation that dismisses itself — it never covers
// content permanently and never presents a modal. Renders nothing while online
// with no recent reconnect.

struct NetworkStatusBanner: View {
    @Environment(\.appTheme) private var theme

    let monitor: NetworkStatusMonitor

    /// Whether the transient post-reconnect confirmation is on screen.
    @State private var showsBackOnline = false

    /// How long the "Back online…" confirmation stays before fading out.
    private static let backOnlineDisplaySeconds: Double = 2.5

    var body: some View {
        Group {
            if !monitor.isOnline {
                banner(
                    symbol: NetworkStatusBannerCopy.offlineSymbol,
                    title: LocalizedStringKey(NetworkStatusBannerCopy.offlineTitle),
                    message: LocalizedStringKey(NetworkStatusBannerCopy.offlineMessage),
                    tint: theme.warning,
                    accessibilityLabel: LocalizedStringKey(NetworkStatusBannerCopy.offlineAccessibilityLabel)
                )
            } else if showsBackOnline {
                banner(
                    symbol: NetworkStatusBannerCopy.onlineSymbol,
                    title: LocalizedStringKey(NetworkStatusBannerCopy.onlineTitle),
                    message: LocalizedStringKey(NetworkStatusBannerCopy.onlineMessage),
                    tint: theme.success,
                    accessibilityLabel: LocalizedStringKey(NetworkStatusBannerCopy.onlineAccessibilityLabel)
                )
            }
        }
        .onChange(of: monitor.isOnline) { wasOnline, isOnline in
            if !wasOnline, isOnline {
                showsBackOnline = true
            }
        }
        .task(id: backOnlineTaskID) {
            guard showsBackOnline else { return }
            try? await Task.sleep(for: .seconds(Self.backOnlineDisplaySeconds))
            guard !Task.isCancelled else { return }
            showsBackOnline = false
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(NetworkStatusBannerCopy.accessibilityID)
    }

    /// Identity for the auto-dismiss task: a fresh reconnect (new transition
    /// count) restarts the display window; going offline cancels dismissal.
    private var backOnlineTaskID: Int {
        showsBackOnline ? monitor.onlineTransitionCount : 0
    }

    private func banner(
        symbol: String,
        title: LocalizedStringKey,
        message: LocalizedStringKey,
        tint: Color,
        accessibilityLabel: LocalizedStringKey
    ) -> some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.md) {
            Image(systemName: symbol)
                .font(DesignTokens.Typography.subheadlineSemibold)
                .foregroundStyle(tint)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                Text(title, bundle: .module)
                    .font(DesignTokens.Typography.subheadlineSemibold)
                    .foregroundStyle(theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Text(message, bundle: .module)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(DesignTokens.Spacing.md)
        .background(
            tint.opacity(0.12),
            in: RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                .strokeBorder(tint.opacity(0.35), lineWidth: 1)
        )
        .padding(.horizontal, DesignTokens.Spacing.lg)
        .padding(.vertical, DesignTokens.Spacing.sm)
        .accessibilityLabel(Text(accessibilityLabel, bundle: .module))
    }
}
