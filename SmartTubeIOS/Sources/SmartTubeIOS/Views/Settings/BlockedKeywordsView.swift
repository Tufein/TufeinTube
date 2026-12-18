import SmartTubeIOSCore
import SwiftUI

// MARK: - BlockedKeywordsView

struct BlockedKeywordsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.appTheme) private var theme
    @State private var newKeyword = ""
    @State private var errorMessage: String?

    private var keywords: [String] {
        store.settings.blockedKeywords
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: DesignTokens.Spacing.sm) {
                    TextField("Add keyword", text: $newKeyword)
                        .accessibilityLabel("New blocked keyword")
                        .accessibilityIdentifier(AccessibilityID.BlockedKeywords.addField)
                        #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                        #endif
                        .onSubmit(addKeyword)
                    Button("Add", action: addKeyword)
                        .disabled(newKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier(AccessibilityID.BlockedKeywords.addButton)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(DesignTokens.Typography.footnote)
                        .foregroundStyle(theme.error)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(AccessibilityID.BlockedKeywords.errorMessage)
                }
            } footer: {
                Text("Matching is case-insensitive and checks video titles, channel titles and descriptions.")
            }

            Section {
                if keywords.isEmpty {
                    ContentUnavailableView(
                        "No Blocked Keywords",
                        systemImage: "hand.raised",
                        description: Text("Add a keyword above to hide matching videos.")
                    )
                    .accessibilityIdentifier(AccessibilityID.BlockedKeywords.emptyState)
                } else {
                    ForEach(keywords, id: \.self) { keyword in
                        Text(keyword)
                            .accessibilityLabel("Blocked keyword \(keyword)")
                    }
                    .onDelete { offsets in
                        store.settings.blockedKeywords.remove(atOffsets: offsets)
                    }
                }
            } header: {
                Text("Blocked Keywords (\(keywords.count))")
            }
        }
        .navigationTitle("Blocked Keywords")
        #if os(iOS)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        #endif
    }

    private func addKeyword() {
        let trimmed = newKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let alreadyExists = store.settings.blockedKeywords.contains {
            $0.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
        }
        guard !alreadyExists else {
            errorMessage = "That keyword is already blocked."
            return
        }
        store.settings.blockedKeywords.append(trimmed)
        newKeyword = ""
        errorMessage = nil
    }
}
