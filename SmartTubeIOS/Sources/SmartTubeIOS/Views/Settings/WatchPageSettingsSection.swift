import SmartTubeIOSCore
import SwiftUI

// MARK: - WatchPageSettingsSection

struct WatchPageSettingsSection: View {
    @Environment(SettingsStore.self) private var store
    let filter: SettingsSearchFilter
    let onReset: () -> Void

    private let section = SettingsFormSection.watchPage

    var body: some View {
        @Bindable var store = store
        Section {
            if filter.includes(section, row: "Show Action Buttons") {
                Toggle("Show Action Buttons", isOn: $store.settings.watchPageShowActions)
            }
            if store.settings.watchPageShowActions,
                filter.includes(section, row: "Action Buttons Order")
            {
                actionOrderRows
            }
            if filter.includes(section, row: "Show Chapters") {
                Toggle("Show Chapters", isOn: $store.settings.watchPageShowChapters)
            }
            if filter.includes(section, row: "Show Comments") {
                Toggle("Show Comments", isOn: $store.settings.watchPageShowComments)
            }
            if filter.includes(section, row: "Show Up Next") {
                Toggle("Show Up Next", isOn: $store.settings.watchPageShowRelated)
            }
            if filter.includes(section, row: "Show SponsorBlock Info") {
                Toggle("Show SponsorBlock Info", isOn: $store.settings.watchPageShowSponsorInfo)
            }
            if filter.includes(section, row: "Show Description") {
                Toggle("Show Description", isOn: $store.settings.watchPageShowDescription)
                    .accessibilityIdentifier(AccessibilityID.Settings.watchPageShowDescriptionToggle)
            }
            if filter.includes(section, row: "Haptics") {
                Toggle("Haptics", isOn: $store.settings.hapticsEnabled)
            }
            SettingsResetButton(section: .watchPage, action: onReset)
        } header: {
            Text(section.title)
        } footer: {
            Text("Controls what the YouTube-style video page shows below the player in portrait.")
        }
    }

    // MARK: - Action bar order + visibility (YT-04)
    //
    // Move up/down buttons instead of drag-to-reorder: this section lives in
    // the shared Settings form (no edit mode), and buttons work identically
    // on iOS, macOS and tvOS.

    private var actionOrderRows: some View {
        let actions = AppSettings.WatchPageAction.normalizedOrder(store.settings.watchPageActionOrder)
        return ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
            watchPageActionRow(action, index: index, count: actions.count)
        }
    }

    private func watchPageActionRow(
        _ action: AppSettings.WatchPageAction, index: Int, count: Int
    ) -> some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Text(action.title)
            Spacer(minLength: 0)
            Button {
                moveWatchPageAction(action, by: -1)
            } label: {
                Image(systemName: "chevron.up")
                    .frame(
                        minWidth: DesignTokens.Layout.minTapTarget,
                        minHeight: DesignTokens.Layout.minTapTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(index == 0)
            .accessibilityLabel("Move \(action.title) up")
            .accessibilityIdentifier(watchPageActionIdentifier(action, suffix: "moveUp"))
            Button {
                moveWatchPageAction(action, by: 1)
            } label: {
                Image(systemName: "chevron.down")
                    .frame(
                        minWidth: DesignTokens.Layout.minTapTarget,
                        minHeight: DesignTokens.Layout.minTapTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(index == count - 1)
            .accessibilityLabel("Move \(action.title) down")
            .accessibilityIdentifier(watchPageActionIdentifier(action, suffix: "moveDown"))
            Toggle(
                "Show \(action.title)",
                isOn: watchPageActionShownBinding(action)
            )
            .labelsHidden()
            .accessibilityLabel("Show \(action.title)")
            .accessibilityIdentifier(watchPageActionIdentifier(action, suffix: "visibility"))
        }
    }

    /// Accessibility identifier for one action-row control. Built centrally
    /// here because `AccessibilityID` has no per-action entries (and is owned
    /// outside this workstream); format: `settings.watchPageActionOrder.<action>.<suffix>`.
    private func watchPageActionIdentifier(
        _ action: AppSettings.WatchPageAction, suffix: String
    ) -> String {
        "settings.watchPageActionOrder.\(action.rawValue).\(suffix)"
    }

    private func moveWatchPageAction(_ action: AppSettings.WatchPageAction, by offset: Int) {
        var order = AppSettings.WatchPageAction.normalizedOrder(store.settings.watchPageActionOrder)
        guard let index = order.firstIndex(of: action),
            order.indices.contains(index + offset)
        else { return }
        order.swapAt(index, index + offset)
        store.settings.watchPageActionOrder = order
    }

    private func watchPageActionShownBinding(_ action: AppSettings.WatchPageAction) -> Binding<Bool> {
        Binding(
            get: { !store.settings.watchPageHiddenActions.contains(action) },
            set: { shown in
                if shown {
                    store.settings.watchPageHiddenActions.removeAll { $0 == action }
                } else if !store.settings.watchPageHiddenActions.contains(action) {
                    store.settings.watchPageHiddenActions.append(action)
                }
            }
        )
    }
}
