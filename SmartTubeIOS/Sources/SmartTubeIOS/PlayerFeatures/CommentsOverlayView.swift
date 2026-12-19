import SmartTubeIOSCore
import SwiftUI

// MARK: - Comments overlay
//
// Shared between PlayerView (standard player, including tvOS) and
// TOSPlayerView — both rendered an identical dim-backdrop bottom sheet
// listing `CommentRowView`s. tvOS-only focus handling stays behind
// `#if os(tvOS)` since PlayerView renders this on tvOS too.

/// Dim-backdrop bottom sheet listing video comments, or a loading/empty state.
struct CommentsOverlayView: View {
    /// Spoken label for the icon-only close button (UX-06).
    static let closeAccessibilityLabel = "Close comments"
    /// Spoken label for the loading spinner shown while the first page loads.
    static let loadingAccessibilityLabel = "Loading comments"

    let comments: [Comment]
    let isLoading: Bool
    let onDismiss: () -> Void
    #if os(tvOS)
    var focusNamespace: Namespace.ID
    #endif
    var accessibilityId: String?
    var loadFailed: Bool = false
    var onRetry: (() -> Void)?
    /// W11: when a call site passes its comments controller + video id, row
    /// Edit/Delete actions are wired (edit sheet / optimistic delete through
    /// `CommentsController`, W10 write shapes). Without them rows keep their
    /// read-only rendering and the action menu items stay disabled.
    var commentsController: CommentsController?
    var videoId: String?

    @State private var editingComment: Comment?
    @State private var commentWriteAlert: DownloadAlertItem?

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                // Decorative scrim: tap-to-dismiss stays available to touch
                // users, but VoiceOver users dismiss via the labeled close
                // button, so the backdrop exposes no accessibility element.
                .accessibilityHidden(true)
                .onTapGesture { onDismiss() }

            VStack(spacing: 0) {
                HStack {
                    Button {
                        onDismiss()
                    } label: {
                        Image(systemName: AppSymbol.xmark)
                            .font(.system(size: 16, weight: .semibold))
                            .accessibilityHidden(true)
                            .frame(
                                width: DesignTokens.Layout.minTapTarget,
                                height: DesignTokens.Layout.minTapTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(Self.closeAccessibilityLabel))
                    Spacer()
                    Text("Comments")
                        .fontWeight(.semibold)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Color.clear.frame(width: 44, height: 44)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 4)
                Divider()
                if isLoading {
                    ProgressView()
                        .accessibilityLabel(Text(Self.loadingAccessibilityLabel))
                        .padding(40)
                } else if comments.isEmpty {
                    VStack(spacing: 10) {
                        Text(loadFailed ? "Couldn't load comments." : "No comments available.")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        if loadFailed, let onRetry {
                            Button("Retry") { onRetry() }
                                .buttonStyle(.bordered)
                                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                                .contentShape(Rectangle())
                                .accessibilityIdentifier(AccessibilityID.Comments.overlayRetryButton)
                        }
                    }
                    .padding(40)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(comments) { comment in
                                CommentRowView(
                                    comment: comment,
                                    onEditComment: commentsController != nil && comment.canEdit
                                        ? { editingComment = comment } : nil,
                                    onDeleteComment: commentsController != nil && comment.canDelete
                                        ? { deleteComment(comment) } : nil
                                )
                            }
                        }
                        .padding()
                    }
                    .frame(maxHeight: 400)
                }
            }
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            #if os(tvOS)
            .focusScope(focusNamespace)
            .onExitCommand { onDismiss() }
            #endif
            .padding(.horizontal, 8)
            .safeAreaPadding(.horizontal)
            .padding(.bottom, 8)
        }
        .ignoresSafeArea()
        .accessibilityIdentifier(accessibilityId)
        .sheet(item: $editingComment) { comment in
            if let commentsController, let videoId {
                CommentEditSheet(comment: comment) { text in
                    await saveCommentEdit(comment, text: text, controller: commentsController, videoId: videoId)
                }
            }
        }
        .alert(item: $commentWriteAlert) { item in
            Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("OK")))
        }
    }

    /// W11: saves a row-menu edit through the controller's W10 write path.
    /// Returns nil on success (the row re-renders from controller state) or
    /// the failure message the edit sheet surfaces in its alert.
    private func saveCommentEdit(
        _ comment: Comment, text: String, controller: CommentsController, videoId: String
    ) async -> String? {
        if await controller.editComment(for: comment, videoId: videoId, newText: text) {
            return nil
        }
        return controller.writeErrorMessage ?? "Couldn't save changes. Try again."
    }

    /// W11: deletes via the controller's optimistic delete; on failure the
    /// controller has already rolled the row back, so just surface the error.
    private func deleteComment(_ comment: Comment) {
        guard let commentsController, let videoId else { return }
        Task {
            if await commentsController.deleteComment(for: comment, videoId: videoId) == false {
                commentWriteAlert = DownloadAlertItem(
                    title: "Couldn't delete comment",
                    message: commentsController.writeErrorMessage ?? "Try again.")
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func accessibilityIdentifier(_ id: String?) -> some View {
        if let id {
            self.accessibilityIdentifier(id)
        } else {
            self
        }
    }
}
