// Liked-videos section for LibraryView, extracted to a separate file
// (W18 mechanical split).
import SmartTubeIOSCore
import SwiftUI

// MARK: - LikedVideosContent
//
// Dedicated read-only "Liked videos" section backed by the system LL playlist.
// Reorder/delete are not exposed (PlaylistViewModel.canReorder is false for LL).

struct LikedVideosContent: View {
    let api: InnerTubeAPI
    let onSelect: (Video) -> Void

    @Environment(SettingsStore.self) private var store
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.isLandscapeLayout) private var isLandscapeLayout
    @State private var vm: PlaylistViewModel

    init(api: InnerTubeAPI, onSelect: @escaping (Video) -> Void) {
        self.api = api
        self.onSelect = onSelect
        _vm = State(initialValue: PlaylistViewModel(api: api))
    }

    private var displayVideos: [Video] {
        vm.videos.filter { !store.settings.hideShorts || !$0.isShort }
    }

    /// UX-07: same regular-width two-column grid decision as the main
    /// Library content (see `LibraryView.usesLandscapeVideoGrid`).
    private var usesLandscapeVideoGrid: Bool {
        RegularWidthLayout.usesLandscapeVideoGrid(
            isRegularWidth: horizontalSizeClass == .regular,
            isLandscapeLayout: isLandscapeLayout
        )
    }

    var body: some View {
        Group {
            if vm.isLoading && vm.videos.isEmpty {
                LoadingStateView(accessibilityID: AccessibilityID.Library.likedLoadingIndicator)
            } else if let error = vm.error, vm.videos.isEmpty {
                LoadStateView(
                    title: "Could Not Load Liked Videos",
                    systemImage: AppSymbol.warning,
                    message: error.localizedDescription,
                    onRetry: {
                        vm.error = nil
                        vm.load(playlistId: "LL", refresh: true)
                    },
                    accessibilityID: AccessibilityID.Library.likedErrorState
                )
            } else if displayVideos.isEmpty {
                LoadStateView(
                    title: "No liked videos yet",
                    systemImage: AppSymbol.thumbsUp,
                    tone: .neutral,
                    accessibilityID: AccessibilityID.Library.likedEmptyState
                )
            } else {
                ScrollView {
                    VideoGridSection(
                        videos: displayVideos,
                        onSelect: onSelect,
                        loadMore: {
                            if let last = displayVideos.last {
                                vm.loadMoreIfNeeded(lastVideo: last)
                            }
                        }
                    )
                    .environment(\.isLandscapeLayout, usesLandscapeVideoGrid)
                    if vm.isLoading {
                        ProgressView {
                            Text("Loading…", bundle: .module)
                                .font(DesignTokens.Typography.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(DesignTokens.Spacing.lg)
                        .accessibilityIdentifier(AccessibilityID.Library.likedLoadingIndicator)
                    }
                }
                .refreshable { vm.load(playlistId: "LL", refresh: true) }
            }
        }
        .task { vm.load(playlistId: "LL") }
    }
}
