import SmartTubeIOSCore
import SwiftUI

// MARK: - PlayerButtonsSettingsSection (W12)
//
// Customizes the AVPlayer control-bar buttons (SmartTube-style
// customizable buttons): per-button visibility toggles and move up/down
// reordering within each control row, persisted locally by
// `PlayerButtonLayoutStore` (own UserDefaults key, independent of
// AppSettings). Move up/down buttons instead of drag-to-reorder: this
// section lives in the shared Settings form (no edit mode), and buttons
// work identically on iOS, macOS and tvOS — same approach as
// `WatchPageSettingsSection`'s action-order rows.
//
// Registration note (integrator): this section is currently mounted from
// `SettingsView` under the existing `.player` section's visibility gate,
// because `SettingsSection.swift` (`SettingsFormSection`) is outside this
// workstream's file ownership. To give it a dedicated searchable section,
// add a `.playerButtons` case there (title "Player Buttons", resetSection
// nil — reset is store-local below — search keywords/rows for the button
// titles) and gate this section on it in `SettingsView`. Row-level search
// filtering is intentionally not done here until then: every toggle row
// passed to `filter.includes(.player, row:)` would need a matching entry
// in that section's `rows` index (see SettingsSearchCoverageTests).

struct PlayerButtonsSettingsSection: View {
    @State private var layoutStore = PlayerButtonLayoutStore.shared
    let filter: SettingsSearchFilter

    var body: some View {
        Section {
            buttonGroup(title: "Top Bar", area: .topBar)
            buttonGroup(title: "Bottom Bar", area: .bottomBar)
            resetRow
        } header: {
            Text("Player Buttons")
        } footer: {
            Text(
                "Choose which AVPlayer control-bar buttons are shown, and order them within the top and bottom bars. "
                    + "Back, the title, play/pause and the seek buttons always stay. Applies to the AVPlayer controls; "
                    + "the embedded YouTube player's controls cannot be changed.")
        }
    }

    // MARK: - Per-area rows

    private func buttonGroup(title: String, area: PlayerControlButtonArea) -> some View {
        let buttons = layoutStore.layout.orderedButtons(in: area)
        return Group {
            Text(title)
                .font(DesignTokens.Typography.subheadline.weight(.semibold))
            ForEach(Array(buttons.enumerated()), id: \.offset) { index, button in
                buttonRow(button, index: index, count: buttons.count)
            }
        }
    }

    private func buttonRow(
        _ button: PlayerControlButton, index: Int, count: Int
    ) -> some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Text(button.title)
            Spacer(minLength: 0)
            Button {
                layoutStore.move(button, by: -1)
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
            .accessibilityLabel("Move \(button.title) up")
            .accessibilityIdentifier(playerButtonIdentifier(button, suffix: "moveUp"))
            Button {
                layoutStore.move(button, by: 1)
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
            .accessibilityLabel("Move \(button.title) down")
            .accessibilityIdentifier(playerButtonIdentifier(button, suffix: "moveDown"))
            Toggle(
                "Show \(button.title)",
                isOn: visibilityBinding(button)
            )
            .labelsHidden()
            .accessibilityLabel("Show \(button.title)")
            .accessibilityIdentifier(playerButtonIdentifier(button, suffix: "visibility"))
        }
    }

    /// Accessibility identifier for one button-row control. Built centrally
    /// here because `AccessibilityID` has no per-button entries (and is
    /// owned outside this workstream); format:
    /// `settings.playerButtons.<button>.<suffix>`.
    private func playerButtonIdentifier(
        _ button: PlayerControlButton, suffix: String
    ) -> String {
        settingsIdentifier("\(button.rawValue).\(suffix)")
    }

    private func settingsIdentifier(_ path: String) -> String {
        "settings.playerButtons.\(path)"
    }

    private func visibilityBinding(_ button: PlayerControlButton) -> Binding<Bool> {
        Binding(
            get: { layoutStore.isVisible(button) },
            set: { shown in layoutStore.setVisible(button, shown) }
        )
    }

    // MARK: - Reset

    private var resetRow: some View {
        Button(role: .destructive) {
            layoutStore.reset()
        } label: {
            Label("Reset Player Buttons", systemImage: "arrow.counterclockwise")
        }
        .accessibilityIdentifier(settingsIdentifier("reset"))
        .accessibilityHint("Restores the default button order with every button visible.")
    }
}
