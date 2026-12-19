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
                                CommentRowView(comment: comment)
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
