import SmartTubeIOSCore
import SwiftUI

// MARK: - CommentEditSheet (W11)
//
// Edit composer for an own comment, presented from `CommentRowView`'s action
// menu (watch page and comments overlay). Saving replays the server-captured
// edit token through `CommentsController.editComment` (W10 write shapes);
// the caller supplies that call as `onSave`, which returns nil on success or
// a user-facing error message on failure. On failure the sheet stays open
// (draft preserved) and the error is shown with the shared alert pattern;
// on success the sheet dismisses and the row shows the updated text from
// controller state.

struct CommentEditSheet: View {
    let comment: Comment
    /// Saves the edited text; returns nil on success, an error message otherwise.
    let onSave: (String) async -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var draft: String
    @State private var isSaving = false
    @State private var errorItem: DownloadAlertItem?
    @FocusState private var isFieldFocused: Bool

    init(comment: Comment, onSave: @escaping (String) async -> String?) {
        self.comment = comment
        self.onSave = onSave
        _draft = State(initialValue: comment.text)
    }

    /// Save is available only for non-empty text while no save is in flight.
    static func saveEnabled(draft: String, isSaving: Bool) -> Bool {
        !isSaving && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var saveDisabled: Bool {
        !Self.saveEnabled(draft: draft, isSaving: isSaving)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                #if os(tvOS)
                // TextEditor is unavailable on tvOS; vertical TextField is native there.
                TextField("Comment text", text: $draft, axis: .vertical)
                    .font(DesignTokens.Typography.body)
                    .frame(minHeight: 120)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                DesignTokens.Surface.border(opacity: 0.12), lineWidth: 0.8)
                    )
                    .focused($isFieldFocused)
                    .accessibilityLabel(Text("Comment text"))
                    .accessibilityIdentifier(AccessibilityID.Comments.editSheetField)
                #else
                TextEditor(text: $draft)
                    .font(DesignTokens.Typography.body)
                    .frame(minHeight: 120)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                DesignTokens.Surface.border(opacity: 0.12), lineWidth: 0.8)
                    )
                    .focused($isFieldFocused)
                    .accessibilityLabel(Text("Comment text"))
                    .accessibilityIdentifier(AccessibilityID.Comments.editSheetField)
                #endif
                Spacer()
            }
            .padding()
            .navigationTitle("Edit comment")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .frame(minHeight: DesignTokens.Layout.minTapTarget)
                        .accessibilityIdentifier(AccessibilityID.Comments.editSheetCancelButton)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .frame(minHeight: DesignTokens.Layout.minTapTarget)
                        .disabled(saveDisabled)
                        .accessibilityIdentifier(AccessibilityID.Comments.editSheetSaveButton)
                }
            }
        }
        .accessibilityIdentifier(AccessibilityID.Comments.editSheet)
        .onAppear { isFieldFocused = true }
        .alert(item: $errorItem) { item in
            Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("OK")))
        }
    }

    private func save() {
        guard Self.saveEnabled(draft: draft, isSaving: isSaving) else { return }
        isSaving = true
        Task {
            let errorMessage = await onSave(draft)
            isSaving = false
            if let errorMessage {
                errorItem = DownloadAlertItem(
                    title: "Couldn't save changes", message: errorMessage)
            } else {
                dismiss()
            }
        }
    }
}
