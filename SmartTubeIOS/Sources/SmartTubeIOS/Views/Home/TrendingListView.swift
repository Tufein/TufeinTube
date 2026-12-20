import SmartTubeIOSCore
import SwiftUI

// MARK: - Trending (V3)
//
// A "Trending" shelf on Home plus a full trending list page, driven by
// `InnerTubeAPI.fetchTrending` (see InnerTubeAPI+Browse.swift for the
// FEtrending browse request and its honest search fallback). The shelf
// and the list page share one `TrendingViewModel` held by HomeView, so
// opening the list never refetches what the shelf already loaded. When
// trending comes back empty (region/account dependent) the shelf simply
// does not render — HomeView only shows it for a non-empty video list.

// MARK: - TrendingViewModel

/// Loads and paginates the trending feed. The fetch is injected as a
/// closure (`InnerTubeAPI.fetchTrending` in the app, a stub in tests) so
/// the mapping/pagination logic stays testable without a network.
@MainActor
@Observable
public final class TrendingViewModel {
    public private(set) var videos: [Video] = []
    public private(set) var nextPageToken: String?
    public private(set) var isLoading = false
    public private(set) var isLoadingMore = false
    public var error: Error?

    private let fetch: @Sendable (String?) async throws -> VideoGroup
    private var loadMoreTask: Task<Void, Never>?

    public init(fetch: @escaping @Sendable (String?) async throws -> VideoGroup) {
        self.fetch = fetch
    }

    /// Loads the first page when nothing is shown yet (shelf appearance);
    /// a no-op while loading or once videos are present.
    public func loadIfNeeded() async {
        guard videos.isEmpty, !isLoading else { return }
        await loadFirstPage()
    }

    /// Reloads the first page, replacing the current videos on success.
    /// A failed refresh keeps the videos already on screen.
    public func refresh() async {
        await loadFirstPage()
    }

    /// Scroll trigger used by the list page: fires only from the last
    /// loaded video, only while a continuation token exists, and only
    /// once at a time (mirrors BrowseViewModel's loadMore guards).
    public func loadMoreIfNeeded(lastVideoID: String) {
        guard let token = nextPageToken, !token.isEmpty, !isLoading, !isLoadingMore,
            videos.last?.id == lastVideoID
        else { return }
        loadMoreTask = Task { await self.loadMore() }
    }

    /// Fetches the next page and appends it, dropping videos already shown.
    public func loadMore() async {
        guard let token = nextPageToken, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let group = try await fetch(token)
            guard !Task.isCancelled else { return }
            var seen = Set(videos.map(\.id))
            videos.append(contentsOf: group.videos.filter { seen.insert($0.id).inserted })
            nextPageToken = group.nextPageToken
        } catch let fetchError {
            if !Task.isCancelled { error = fetchError }
        }
    }

    private func loadFirstPage() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let group = try await fetch(nil)
            guard !Task.isCancelled else { return }
            videos = Self.deduplicated(group.videos)
            nextPageToken = group.nextPageToken
            error = nil
        } catch let fetchError {
            if !Task.isCancelled { error = fetchError }
        }
    }

    /// First-occurrence-order deduplication by video ID.
    static func deduplicated(_ videos: [Video]) -> [Video] {
        var seen = Set<String>()
        return videos.filter { seen.insert($0.id).inserted }
    }
}

// MARK: - TrendingDestination

/// Identifiable wrapper driving HomeView's `navigationDestination(item:)`
/// to the full trending list (same pattern as ChannelDestination).
struct TrendingDestination: Identifiable, Hashable {
    var id: String { "trending" }
}

// MARK: - TrendingShelfView

/// Horizontal "Trending" shelf shown above the Home video grid. Rendered
/// only with a non-empty video list — an empty/failed trending fetch
/// hides the shelf entirely rather than showing a placeholder row.
struct TrendingShelfView: View {
    let videos: [Video]
    let onSelect: (Video) -> Void
    let onSeeAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                // Header tap opens the full list, like "See all".
                Text("Trending")
                    .font(DesignTokens.Typography.headline)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onSeeAll)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(Text("Trending"))
                Spacer()
                Button("See all", action: onSeeAll)
                    .font(DesignTokens.Typography.captionSemibold)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: DesignTokens.Layout.minTapTarget)
                    .contentShape(Rectangle())
                    // NEW-ID (literal, flagged for AccessibilityID registration):
                    // home.trendingSeeAllButton
                    .accessibilityIdentifier(AccessibilityID.Trending.seeAllButton)
            }
            .padding(.horizontal)
            .padding(.top, 12)

            VideoRowSection(videos: videos, onSelect: onSelect)
        }
        // NEW-ID (literal, flagged for AccessibilityID registration):
        // home.trendingShelf
        .accessibilityIdentifier(AccessibilityID.Trending.shelf)
    }
}

// MARK: - TrendingListView

/// Full trending list page, pushed from the Home shelf's "See all" /
/// header tap. Reuses the section-feed patterns: progress while the
/// first page loads, an explicit error/empty state with Retry, pull-to-
/// refresh, and scroll pagination while a continuation token lasts.
public struct TrendingListView: View {
    let viewModel: TrendingViewModel
    let onSelect: (Video) -> Void

    @ScaledMetric(relativeTo: .largeTitle) private var emptyStateIconSize: CGFloat = 54

    public init(viewModel: TrendingViewModel, onSelect: @escaping (Video) -> Void) {
        self.viewModel = viewModel
        self.onSelect = onSelect
    }

    public var body: some View {
        Group {
            if viewModel.isLoading && viewModel.videos.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.videos.isEmpty {
                statusState
            } else {
                listContent
            }
        }
        .navigationTitle("Trending")
        .task { await viewModel.loadIfNeeded() }
        // NEW-ID (literal, flagged for AccessibilityID registration):
        // trending.list
        .accessibilityIdentifier(AccessibilityID.Trending.list)
    }

    private var listContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if viewModel.error != nil {
                    errorBanner
                }
                VideoGridSection(
                    videos: viewModel.videos,
                    onSelect: onSelect,
                    loadMore: {
                        viewModel.loadMoreIfNeeded(lastVideoID: viewModel.videos.last?.id ?? "")
                    }
                )
                if viewModel.isLoadingMore {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
        }
        .refreshable { await viewModel.refresh() }
    }

    /// Non-blocking banner when a refresh/pagination failed but content
    /// is already on screen (mirrors HomeView's refresh error banner).
    private var errorBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: AppSymbol.warning)
                .accessibilityHidden(true)
            Text("Couldn't refresh trending videos.")
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button("Retry") {
                Task { await viewModel.refresh() }
            }
            .font(DesignTokens.Typography.captionSemibold)
            // NEW-ID (literal, flagged for AccessibilityID registration):
            // trending.refreshRetryButton
            .accessibilityIdentifier(AccessibilityID.Trending.refreshRetryButton)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    /// Explicit empty/error state with Retry instead of a blank page.
    private var statusState: some View {
        let hasError = viewModel.error != nil
        return VStack(spacing: 14) {
            Image(systemName: hasError ? AppSymbol.warning : AppSymbol.tvPlay)
                .font(.system(size: emptyStateIconSize))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(hasError ? "Couldn't load trending videos" : "Nothing trending right now")
                .font(DesignTokens.Typography.title)
                .multilineTextAlignment(.center)
            Text(
                hasError
                    ? "Check your connection and try again."
                    : "Pull to refresh or tap below to try again."
            )
            .font(DesignTokens.Typography.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            Button(hasError ? "Retry" : "Refresh") {
                Task { await viewModel.refresh() }
            }
            .buttonStyle(.borderedProminent)
            // NEW-ID (literal, flagged for AccessibilityID registration):
            // trending.retryButton
            .accessibilityIdentifier(AccessibilityID.Trending.retryButton)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        // NEW-ID (literal, flagged for AccessibilityID registration):
        // trending.errorState, trending.emptyState
        .accessibilityIdentifier(hasError ? "trending.errorState" : "trending.emptyState")
    }
}
