import SmartTubeIOSCore
import SwiftUI

// MARK: - NotificationHistoryView
//
// In-app history of recent upload notifications recorded by
// ChannelNotificationService. Tapping a row reuses the service's tap path
// (`.tufeinOpenVideoFromNotification`) so AppEntry opens the video exactly as
// it does for a system notification tap.
// Integrator: the literal accessibility identifiers below need
// AccessibilityID.Settings entries (this wave must not edit that file).

struct NotificationHistoryView: View {
    @State private var entries: [ChannelNotificationHistoryEntry] = []
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        _entries = State(initialValue: ChannelNotificationHistoryStore.entries(defaults: defaults))
    }

    var body: some View {
        Group {
            if entries.isEmpty {
                LoadStateView(
                    title: "No Notification History",
                    systemImage: AppSymbol.notifications,
                    message: "Upload notifications you receive will appear here.",
                    tone: .neutral,
                    accessibilityID: AccessibilityID.NotificationHistory.emptyState
                )
            } else {
                List {
                    Section {
                        ForEach(entries) { entry in
                            Button {
                                open(entry)
                            } label: {
                                row(entry)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier(AccessibilityID.NotificationHistory.row(entry.videoId))
                            .contextMenu {
                                Button("Remove from History", role: .destructive) {
                                    remove(entry)
                                }
                            }
                        }
                        .onDelete { offsets in
                            delete(at: offsets)
                        }
                    } footer: {
                        Text("Tap a notification to open its video.")
                    }
                }
            }
        }
        .navigationTitle("Notification History")
        #if os(iOS)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if !entries.isEmpty {
                ToolbarItem(placement: .automatic) {
                    Button("Clear All", role: .destructive) {
                        clearAll()
                    }
                    .accessibilityIdentifier(AccessibilityID.NotificationHistory.clearAllButton)
                }
            }
        }
        .task { reload() }
    }

    // MARK: - Row

    private func row(_ entry: ChannelNotificationHistoryEntry) -> some View {
        let displayTitle = entry.title.isEmpty ? entry.videoId : entry.title
        let relative = relativeDate(entry.date)
        return HStack(alignment: .top, spacing: DesignTokens.Spacing.sm) {
            if !entry.isRead {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 8, height: 8)
                    .padding(.top, 6)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                Text(displayTitle)
                    .font(DesignTokens.Typography.subheadline.weight(entry.isRead ? .regular : .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Text(entry.channelTitle)
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                    Text(relative)
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: DesignTokens.Layout.minTapTarget, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(displayTitle), \(entry.channelTitle), \(relative)")
    }

    private func relativeDate(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        formatter.locale = .autoupdatingCurrent
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    // MARK: - Actions

    private func open(_ entry: ChannelNotificationHistoryEntry) {
        ChannelNotificationHistoryStore.markRead(videoId: entry.videoId, defaults: defaults)
        reload()
        // Same construction + posting the service's tap handler uses.
        guard
            let tap = ChannelNotificationTap(
                userInfo: ["videoId": entry.videoId, "channelId": entry.channelId])
        else { return }
        ChannelNotificationService.postOpenVideoNotification(for: tap)
    }

    private func remove(_ entry: ChannelNotificationHistoryEntry) {
        ChannelNotificationHistoryStore.remove(videoId: entry.videoId, defaults: defaults)
        reload()
    }

    private func delete(at offsets: IndexSet) {
        for offset in offsets {
            ChannelNotificationHistoryStore.remove(videoId: entries[offset].videoId, defaults: defaults)
        }
        reload()
    }

    private func clearAll() {
        ChannelNotificationHistoryStore.clear(defaults: defaults)
        reload()
    }

    private func reload() {
        entries = ChannelNotificationHistoryStore.entries(defaults: defaults)
    }
}
