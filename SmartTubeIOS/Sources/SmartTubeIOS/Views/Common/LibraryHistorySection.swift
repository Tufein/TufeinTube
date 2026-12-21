// Watch-history search/filter UI and helpers for LibraryView, extracted
// to a separate file (W18 mechanical split).
import SmartTubeIOSCore
import SwiftUI

extension LibraryView {
    // MARK: - History search/filter (W15)

    /// Whether the History list is currently narrowed by the search query
    /// and/or the date bucket.
    var isHistoryFilterActive: Bool {
        historyDateBucket != .all || !ContentFilterPolicy.normalize(historySearchQuery).isEmpty
    }

    /// Applies the history search query (normalized with the same
    /// case/diacritic folding the store query uses) and date bucket to the
    /// displayed History list. Buckets match on the local entry's
    /// `watchedAt`; videos with no local entry (account-only rows appended
    /// by `BrowseViewModel`) carry no timestamp and only match `.all`.
    func historyVideos(from videos: [Video]) -> [Video] {
        guard isHistoryFilterActive else { return videos }
        let normalizedQuery = ContentFilterPolicy.normalize(historySearchQuery)
        let watchedAtByID = Dictionary(
            LocalWatchHistoryStore.shared.entries.map { ($0.video.id, $0.watchedAt) },
            uniquingKeysWith: { first, _ in first })
        let referenceDate = Date()
        let calendar = Calendar.current
        return videos.filter { video in
            if !normalizedQuery.isEmpty {
                let matchesTitle = ContentFilterPolicy.normalize(video.title).contains(normalizedQuery)
                let matchesChannel =
                    ContentFilterPolicy.normalize(video.channelTitle).contains(normalizedQuery)
                guard matchesTitle || matchesChannel else { return false }
            }
            if historyDateBucket != .all {
                guard let watchedAt = watchedAtByID[video.id],
                    historyDateBucket.contains(
                        watchedAt, referenceDate: referenceDate, calendar: calendar)
                else { return false }
            }
            return true
        }
    }

    /// The History list as displayed before search/bucket filtering,
    /// recomputed for the bulk-delete confirmation scope.
    private var displayedHistoryVideos: [Video] {
        ContentFilterPolicy(settings: store.settings).filter(browseVM.flattenedVideos)
    }

    var filteredHistoryCount: Int {
        historyVideos(from: displayedHistoryVideos).count
    }

    func resetHistoryFilter() {
        historySearchQuery = ""
        historyDateBucket = .all
    }

    /// Filtered-to-empty state, distinct from no history at all (the latter
    /// renders `emptyLibraryView`). The identifier is a W15 literal —
    /// integrator: centralize it in `AccessibilityID.Library`.
    var historyNoMatchesState: some View {
        LoadStateView(
            title: "No History Matches",
            systemImage: AppSymbol.search,
            message: "Try a different search or date range.",
            tone: .neutral,
            accessibilityID: AccessibilityID.Library.historyNoMatchesState
        )
        .padding(.top, DesignTokens.Spacing.lg)
    }

    /// Deletes exactly the videos currently shown under the active filter,
    /// through the existing per-item history delete path (local entry +
    /// open-list drop + resume-position cleanup), then resets the filter
    /// so the remaining unfiltered list is what the user sees next.
    /// Account-only rows have no local entry to delete and only leave this
    /// list until the next account refresh.
    func deleteFilteredHistory() {
        for video in historyVideos(from: displayedHistoryVideos) {
            browseVM.removeHistoryItem(videoId: video.id)
        }
        resetHistoryFilter()
    }

    @ViewBuilder private func historyBucketTitle(_ bucket: LocalWatchHistoryDateBucket) -> some View {
        switch bucket {
        case .all:
            Text("All Dates", bundle: .module)
        case .today:
            Text("Today", bundle: .module)
        case .thisWeek:
            Text("This Week", bundle: .module)
        case .thisMonth:
            Text("This Month", bundle: .module)
        }
    }

    /// Search field + date-bucket picker + bulk-delete/clear actions for
    /// the History section. Accessibility identifiers below are W15
    /// literals — integrator: centralize them in `AccessibilityID.Library`
    /// (this change must not edit `AccessibilityID.swift`).
    @ViewBuilder var historySearchControls: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                Image(systemName: AppSymbol.search)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Search history", text: $historySearchQuery)
                    #if !os(tvOS)
                .textFieldStyle(.roundedBorder)
                    #endif
                    #if os(iOS)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                #endif
                .accessibilityLabel(Text("Search history", bundle: .module))
                .accessibilityIdentifier(AccessibilityID.Library.historySearchField)
                if !historySearchQuery.isEmpty {
                    Button {
                        historySearchQuery = ""
                    } label: {
                        Image(systemName: AppSymbol.xmarkCircle)
                            .frame(
                                width: DesignTokens.Layout.minTapTarget,
                                height: DesignTokens.Layout.minTapTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Clear Search", bundle: .module))
                    .accessibilityIdentifier(AccessibilityID.Library.historyClearSearchButton)
                }
            }
            Picker("Date range", selection: $historyDateBucket) {
                ForEach(LocalWatchHistoryDateBucket.allCases, id: \.self) { bucket in
                    historyBucketTitle(bucket)
                        .tag(bucket)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel(Text("Date range", bundle: .module))
            .accessibilityIdentifier(AccessibilityID.Library.historyDateFilter)
            HStack {
                if isHistoryFilterActive {
                    Button(role: .destructive) {
                        showDeleteFilteredHistoryConfirm = true
                    } label: {
                        Label {
                            Text("Delete Matching", bundle: .module)
                        } icon: {
                            Image(systemName: "trash")
                        }
                        .font(DesignTokens.Typography.captionSemibold)
                        .frame(minHeight: DesignTokens.Layout.minTapTarget)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier(AccessibilityID.Library.historyDeleteMatchingButton)
                }
                Spacer()
                Button(role: .destructive) {
                    showClearHistoryConfirm = true
                } label: {
                    Label {
                        Text("Clear History", bundle: .module)
                    } icon: {
                        Image(systemName: "trash")
                    }
                    .font(DesignTokens.Typography.captionSemibold)
                    .frame(minHeight: DesignTokens.Layout.minTapTarget)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier(AccessibilityID.Library.clearHistoryButton)
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }
}
