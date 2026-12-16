import SmartTubeIOSCore
import SwiftUI

// MARK: - ReturnYouTubeDislikeSettingsSection

struct ReturnYouTubeDislikeSettingsSection: View {
    @Environment(SettingsStore.self) private var store
    let filter: SettingsSearchFilter
    let onReset: () -> Void

    private let section = SettingsFormSection.returnYouTubeDislike

    var body: some View {
        @Bindable var store = store
        Section {
            if filter.includes(section, row: "Return YouTube Dislike") {
                Toggle("Return YouTube Dislike", isOn: $store.settings.returnYouTubeDislikeEnabled)
                    .accessibilityIdentifier(AccessibilityID.Settings.returnYouTubeDislikeToggle)
            }
            if filter.includes(section, row: "Show Exact Dislike Counts") {
                Toggle("Show Exact Dislike Counts", isOn: $store.settings.rydShowExactCounts)
                    .accessibilityIdentifier(AccessibilityID.Settings.rydShowExactCountsToggle)
            }
            if filter.includes(section, row: "Show Dislike Percentage") {
                Toggle("Show Dislike Percentage", isOn: $store.settings.rydShowPercentage)
                    .accessibilityIdentifier(AccessibilityID.Settings.rydShowPercentageToggle)
            }
            if filter.includes(section, row: "Ratio Style") {
                Picker("Ratio Style", selection: $store.settings.rydRatioStyle) {
                    Text("Bar").tag(AppSettings.RYDRatioStyle.bar)
                    Text("Pill").tag(AppSettings.RYDRatioStyle.pill)
                    Text("Hidden").tag(AppSettings.RYDRatioStyle.hidden)
                }
                .accessibilityIdentifier(AccessibilityID.Settings.rydRatioStylePicker)
            }
            if filter.includes(section, row: "Service Health") {
                NavigationLink {
                    ServiceHealthView()
                } label: {
                    Label("Service Health", systemImage: "heart.text.square")
                }
                .accessibilityIdentifier("settings.serviceHealthLink")
            }
            SettingsResetButton(section: .returnYouTubeDislike, action: onReset)
        } header: {
            Text(section.title)
        } footer: {
            Text(
                "Shows community-estimated dislike counts and a like/dislike ratio bar on the watch page. Data by returnyoutubedislikeapi.com."
            )
        }
    }
}
