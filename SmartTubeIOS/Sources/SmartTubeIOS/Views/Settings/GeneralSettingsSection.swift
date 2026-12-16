import SmartTubeIOSCore
import SwiftUI

// MARK: - GeneralSettingsSection

struct GeneralSettingsSection: View {
    @Environment(SettingsStore.self) private var store
    let filter: SettingsSearchFilter
    let onReset: () -> Void

    var body: some View {
        @Bindable var store = store
        let section = SettingsFormSection.general
        Section {
            if filter.includes(section, row: "Watch History") {
                Picker("Watch History", selection: $store.settings.historyState) {
                    Text("Enabled").tag(AppSettings.HistoryState.enabled)
                    Text("Disabled").tag(AppSettings.HistoryState.disabled)
                }
            }
            if !LocalWatchHistoryStore.shared.entries.isEmpty,
                filter.includes(section, row: "Clear Watch History on This Device")
            {
                Button("Clear Watch History on This Device", role: .destructive) {
                    LocalWatchHistoryStore.shared.clear()
                }
                .accessibilityIdentifier(AccessibilityID.Settings.clearLocalHistoryButton)
            }
            if filter.includes(section, row: "Clear Search History") {
                Button("Clear Search History", role: .destructive) {
                    Task { await SearchHistoryStore.shared.clear() }
                }
                .accessibilityIdentifier(AccessibilityID.Settings.clearSearchHistoryButton)
            }
            if filter.includes(section, row: "Sync to iCloud") {
                Toggle("Sync to iCloud", isOn: $store.settings.iCloudSyncEnabled)
                    .accessibilityIdentifier(AccessibilityID.Settings.iCloudSyncToggle)
            }
            if filter.includes(section, row: "Notify About New Uploads") {
                Toggle("Notify About New Uploads", isOn: $store.settings.channelNotificationsEnabled)
                    .accessibilityIdentifier(AccessibilityID.Settings.channelNotificationsToggle)
                    .onChange(of: store.settings.channelNotificationsEnabled) { _, enabled in
                        if enabled {
                            Task { await ChannelNotificationService.requestAuthorizationIfNeeded() }
                        }
                    }
            }
            SettingsResetButton(section: .general, action: onReset)
        } header: {
            Text(section.title)
        } footer: {
            Text(
                "Watch history is saved on this device. SmartTube also tries to report watches to your YouTube account, but YouTube may not always record them."
            )
        }
    }
}
