import SmartTubeIOSCore
import SwiftUI

// MARK: - ChannelNotificationsView
//
// Per-channel notification/mute overview. Lists subscribed + locally followed
// channels and toggles ChannelNotificationSeenStore's per-channel mute list.

struct ChannelNotificationsView: View {
    @Environment(BrowseViewModel.self) private var browseVM
    @Environment(SettingsStore.self) private var store
    @State private var channels: [ChannelNotificationChannel] = []
    @State private var mutedIDs: Set<String> = []
    @State private var isLoading = true

    var body: some View {
        List {
            if !store.settings.channelNotificationsEnabled {
                Section {
                    Text(
                        "Notifications for new uploads are turned off. Enable \"Notify About New Uploads\" in General settings to receive alerts."
                    )
                    .font(DesignTokens.Typography.footnote)
                    .foregroundStyle(.secondary)
                }
            }
            if isLoading {
                Section {
                    ProgressView()
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            } else if channels.isEmpty {
                Section {
                    ContentUnavailableView(
                        "No Channels",
                        systemImage: AppSymbol.channel,
                        description: Text("Subscribe to or follow channels to manage their notifications.")
                    )
                }
            } else {
                Section {
                    ForEach(channels) { channel in
                        Toggle(
                            isOn: Binding(
                                get: { !mutedIDs.contains(channel.id) },
                                set: { enabled in
                                    if enabled {
                                        mutedIDs.remove(channel.id)
                                    } else {
                                        mutedIDs.insert(channel.id)
                                    }
                                    ChannelNotificationSeenStore.setMuted(
                                        !enabled, channelId: channel.id)
                                }
                            )
                        ) {
                            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                                Text(channel.title)
                                    .fixedSize(horizontal: false, vertical: true)
                                if mutedIDs.contains(channel.id) {
                                    Text("Muted")
                                        .font(DesignTokens.Typography.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .accessibilityIdentifier(
                            AccessibilityID.Settings.channelMuteToggle(channel.id))
                    }
                } header: {
                    Text("Channels")
                } footer: {
                    Text("Turn off a channel to skip it when checking for new uploads.")
                }
            }
        }
        .navigationTitle("Channel Notifications")
        #if os(iOS)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await loadChannels() }
    }

    @MainActor
    private func loadChannels() async {
        mutedIDs = ChannelNotificationSeenStore.mutedChannelIDs()
        var combined: [ChannelNotificationChannel] = []
        var seen = Set<String>()
        func append(id: String, title: String) {
            let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedID.isEmpty, seen.insert(trimmedID).inserted else { return }
            let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            combined.append(
                ChannelNotificationChannel(
                    id: trimmedID, title: trimmedTitle.isEmpty ? trimmedID : trimmedTitle))
        }
        for channel in browseVM.subscribedChannels {
            append(id: channel.id, title: channel.title)
        }
        for channel in ChannelNotificationSubscriptionStore.load() {
            append(id: channel.id, title: channel.title)
        }
        let local = await LocalSubscriptionStore.shared.allChannels()
        for channel in local {
            append(id: channel.id, title: channel.title)
        }
        channels = combined.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
        isLoading = false
    }
}
