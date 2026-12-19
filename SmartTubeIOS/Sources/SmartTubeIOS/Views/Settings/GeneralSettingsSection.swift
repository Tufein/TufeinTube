import SmartTubeIOSCore
import SwiftUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - GeneralSettingsSection

struct GeneralSettingsSection: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.appTheme) private var theme
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var permissionStatus: ChannelNotificationPermissionStatus = .notDetermined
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
                        handleNotificationsToggle(enabled)
                    }
            }
            if filter.includes(section, row: "Notification Permission") {
                LabeledContent("Notification Permission") {
                    Text(permissionStatusText)
                        .foregroundStyle(
                            permissionStatus == .denied ? AnyShapeStyle(theme.error) : AnyShapeStyle(.secondary))
                }
                .accessibilityIdentifier(AccessibilityID.Settings.notificationPermissionStatus)
            }
            if permissionStatus == .denied,
                filter.includes(section, row: "Notification Permission")
            {
                VStack(alignment: .leading, spacing: 6) {
                    Text(
                        "Notifications are turned off for TufeinTube in System Settings. Enable them there to receive new-upload alerts."
                    )
                    .font(DesignTokens.Typography.footnote)
                    .foregroundStyle(.secondary)
                    #if os(iOS)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    }
                    .accessibilityIdentifier(AccessibilityID.Settings.openNotificationSettingsButton)
                    #elseif os(macOS)
                    Button("Open Settings") {
                        if let url = URL(
                            string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
                        {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .accessibilityIdentifier(AccessibilityID.Settings.openNotificationSettingsButton)
                    #endif
                }
            }
            if filter.includes(section, row: "Channel Notifications") {
                NavigationLink {
                    ChannelNotificationsView()
                } label: {
                    Label("Channel Notifications", systemImage: AppSymbol.notifications)
                }
                .accessibilityIdentifier(AccessibilityID.Settings.channelNotificationsLink)
            }
            if filter.includes(section, row: "Notification History") {
                NavigationLink {
                    NotificationHistoryView()
                } label: {
                    Label("Notification History", systemImage: AppSymbol.notifications)
                }
                // Literal ID — integrator: move to AccessibilityID.Settings.
                .accessibilityIdentifier("settings.notificationHistoryLink")
            }
            SettingsResetButton(section: .general, action: onReset)
        } header: {
            Text(section.title)
        } footer: {
            Text(
                "Watch history is saved on this device. SmartTube also tries to report watches to your YouTube account, but YouTube may not always record them."
            )
        }
        .task { await refreshPermissionStatus() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { @MainActor in await refreshPermissionStatus() }
            }
        }
    }

    private var permissionStatusText: String {
        switch permissionStatus {
        case .authorized: return "Authorized"
        case .denied: return "Denied"
        case .notDetermined: return "Not Determined"
        case .provisional: return "Provisional"
        case .ephemeral: return "Ephemeral"
        case .unknown: return "Unknown"
        }
    }

    @MainActor
    private func refreshPermissionStatus() async {
        permissionStatus = await ChannelNotificationService.authorizationStatus()
    }

    private func handleNotificationsToggle(_ enabled: Bool) {
        guard enabled else {
            Task { @MainActor in await refreshPermissionStatus() }
            return
        }
        Task { @MainActor in
            await ChannelNotificationService.requestAuthorizationIfNeeded()
            let status = await ChannelNotificationService.authorizationStatus()
            permissionStatus = status
            if status == .denied {
                // Permission is denied system-wide: requestAuthorization cannot prompt
                // again, so revert the toggle and show the explanation/Open Settings row.
                store.settings.channelNotificationsEnabled = false
            }
        }
    }
}
