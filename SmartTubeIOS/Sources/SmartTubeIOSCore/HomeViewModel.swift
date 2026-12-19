import Foundation
import Observation
import os

private let homeLog = ViewModelLogger(category: "Home")

// MARK: - HomeFeedError

/// User-facing feed load failure surfaced when the home/subscriptions fetch
/// fails and no previous content can be preserved.
public enum HomeFeedError: LocalizedError, Sendable, Equatable {
    case unavailable

    public var errorDescription: String? {
        "Couldn't load your feed. Check your connection and try again."
    }
}

private struct HomeFetchOutcome: Sendable {
    let videos: [Video]
    let token: String?
    let failed: Bool
}

private struct HomeSectionOutcome: Sendable {
    let sectionId: String
    let fetch: HomeFetchOutcome
}

private struct HomeLoadSnapshot {
    let hadContent: Bool
    let loadedAt: Date?
    let sectionVideos: [String: [Video]]
    let sectionTokens: [String: String?]
}

/// The `AppSettings` fields that affect the cached home display lists.
/// Compared on every `updateHomeDisplaySettings` call so an unchanged
/// snapshot never rebuilds the cached lists.
private struct HomeDisplaySettingsFingerprint: Equatable {
    let hideShorts: Bool
    let hideShortsRow: Bool
    let hideMostRelevantSection: Bool
    let contentFiltersEnabled: Bool
    let blockedKeywords: [String]
    let blockedChannels: [String: String]
    let safeModeEnabled: Bool

    init(_ settings: AppSettings) {
        hideShorts = settings.hideShorts
        hideShortsRow = settings.hideShortsRow
        hideMostRelevantSection = settings.hideMostRelevantSection
        contentFiltersEnabled = settings.contentFiltersEnabled
        blockedKeywords = settings.blockedKeywords
        blockedChannels = settings.blockedChannels
        safeModeEnabled = settings.safeModeEnabled
    }
}

// MARK: - HomeViewModel
//
// Fetches Subscriptions and Recommended shelves in parallel
// to populate the Home tab's multi-section feed.

@MainActor
@Observable
public final class HomeViewModel {

    // MARK: - Section state

    public struct SectionState: Identifiable {
        public let section: BrowseSection
        public var videos: [Video] = []
        public var isLoading: Bool = true
        public var isLoadingMore: Bool = false
        public var hasFailed: Bool = false
        public var nextPageToken: String? = nil
        public var id: String { section.id }
    }

    // MARK: - State

    public private(set) var sections: [SectionState]
    /// Shorts fetched explicitly via FEshorts (TV home feed never includes them).
    public private(set) var shortsVideos: [Video] = []
    /// Continuation token from the last FEshorts fetch; used by loadMoreShortsIfNeeded.
    private var shortsNextPageToken: String? = nil
    private var isLoadingMoreShorts: Bool = false
    /// Background cascade started after `load()` finishes; keeps paging Shorts
    /// content toward `preloadMoreShorts`'s threshold. Cancelled on the next `load()`.
    private var shortsPreloadTask: Task<Void, Never>? = nil
    public private(set) var isRefreshing: Bool = false
    /// Non-nil when the latest home/subscriptions fetch failed. Existing content
    /// is preserved on refresh failure when available; the view shows a banner
    /// with Retry or a full error state when the feed is empty.
    public private(set) var error: Error?
    /// Timestamp of the last successful load. Used for staleness checks.
    public private(set) var loadedAt: Date? = nil
    /// Frozen snapshot of the interleaved home feed. Updated once both sections
    /// finish loading (avoiding mid-load rearrangement). Appended to during
    /// pagination without ever reordering existing items.
    public private(set) var mergedVideos: [Video] = []

    // MARK: - Shelf definitions (in display order)

    public static let shelfSections: [BrowseSection] = [
        BrowseSection(id: BrowseSection.SectionType.home.rawValue, title: "Recommended", type: .home),
        BrowseSection(
            id: BrowseSection.SectionType.subscriptions.rawValue, title: "Subscriptions", type: .subscriptions),
    ]

    /// Number of recommended videos inserted between each subscription video
    /// in the interleaved home feed.
    private static let interleaveRatio = 4

    /// `true` while either the recommended or subscriptions section is still on
    /// its initial load (no videos yet).  Used by the view to show a spinner.
    public var isLoadingAny: Bool {
        sections.contains { $0.isLoading }
    }

    /// Rebuilds `mergedVideos` from both sections' current video lists.
    /// Called once after a full load completes so mid-load arrivals never
    /// rearrange already-rendered cards.  Not called during pagination —
    /// `loadMore` appends to `mergedVideos` directly to keep positions stable.
    private func rebuildMergedVideos() {
        let recState = sections.first { $0.section.type == .home }
        let subState = sections.first { $0.section.type == .subscriptions }
        let recs = feedFiltered(recState?.videos ?? [])
        let subs = feedFiltered(subState?.videos ?? [])

        guard !subs.isEmpty else {
            var seen = Set<String>()
            let deduped = recs.filter { seen.insert($0.id).inserted }
            if deduped.count != recs.count {
                homeLog.notice(
                    "rebuildMergedVideos: recs-only dedup removed \(recs.count - deduped.count) duplicate(s) (raw=\(recs.count))"
                )
            }
            mergedVideos = deduped
            rebuildHomeDisplayLists()
            return
        }
        guard !recs.isEmpty else {
            var seen = Set<String>()
            let deduped = subs.filter { seen.insert($0.id).inserted }
            if deduped.count != subs.count {
                homeLog.notice(
                    "rebuildMergedVideos: subs-only dedup removed \(subs.count - deduped.count) duplicate(s) (raw=\(subs.count))"
                )
            }
            mergedVideos = deduped
            rebuildHomeDisplayLists()
            return
        }

        let recIds = Set(recs.map(\.id))
        let uniqueSubs = subs.filter { !recIds.contains($0.id) }

        var result: [Video] = []
        result.reserveCapacity(recs.count + uniqueSubs.count)

        var subIndex = 0
        for (i, rec) in recs.enumerated() {
            result.append(rec)
            let slot = i + 1
            if slot % Self.interleaveRatio == 0, subIndex < uniqueSubs.count {
                result.append(uniqueSubs[subIndex])
                subIndex += 1
            }
        }
        if subIndex < uniqueSubs.count {
            result.append(contentsOf: uniqueSubs[subIndex...])
        }
        // Final safety-net dedup: prevents any remaining duplicate IDs from
        // reaching ForEach, which would cause SwiftUI to render blank cells.
        var seen = Set<String>()
        let deduped = result.filter { seen.insert($0.id).inserted }
        if deduped.count != result.count {
            homeLog.notice(
                "rebuildMergedVideos: final dedup removed \(result.count - deduped.count) duplicate(s) (subs+recs raw=\(result.count))"
            )
        }
        mergedVideos = deduped
        rebuildHomeDisplayLists()
    }

    /// Non-Short videos from the interleaved home feed.
    /// Used by `homeShelves` to populate the main grid (Shorts are shown separately).
    /// Cached: rebuilt by `rebuildHomeDisplayLists()` on every source change
    /// (`mergedVideos` / `shortsVideos` / subscriptions section) instead of
    /// re-filtering on every view read.
    public private(set) var homeRegularVideos: [Video] = []

    /// Short videos for the dedicated Shorts row.
    /// Sources (in priority order, deduplicated by video ID):
    ///  1. `shortsVideos` — from the FEshorts browse (when the API works)
    ///  2. Subscriptions section shorts — pulled directly from the full subs list so
    ///     they are not lost to the home/subs interleave ratio in `mergedVideos`
    ///  3. `mergedVideos` shorts — catches any shorts from the home-rec feed
    ///
    /// Cached like `homeRegularVideos` (the concatenation + dedup used to run
    /// on every `homeShelves` body evaluation).
    public private(set) var homeShortsVideos: [Video] = []

    /// `homeRegularVideos` with the Home view's display filters applied
    /// (`hideMostRelevantSection` + `ContentFilterPolicy`). This is exactly
    /// the list `homeShelves` used to derive per body evaluation; caching it
    /// here keeps the view read-only. The raw partition above is preserved
    /// so toggling a filter back off restores videos without a reload.
    public private(set) var homeDisplayRegularVideos: [Video] = []

    /// `homeShortsVideos` gated by `InterfaceClutterPolicy` and filtered by
    /// `ContentFilterPolicy` — the exact derivation `homeShelves` used per
    /// body evaluation before the display lists moved into the view model.
    public private(set) var homeDisplayShortsVideos: [Video] = []

    /// Bumped on every display-list rebuild; plain reads never bump it.
    /// Tests use it to prove caching (no recompute on read, recompute on
    /// source/settings change).
    @ObservationIgnored var homeDisplayGeneration: Int = 0

    private func effectiveHomeDisplaySettings() -> AppSettings {
        homeDisplaySettingsOverride ?? focusSettingsProvider()
    }

    /// Pushes the view layer's current settings for display filtering.
    /// Rebuilds the cached display lists only when a display-relevant field
    /// actually changed.
    public func updateHomeDisplaySettings(_ settings: AppSettings) {
        homeDisplaySettingsOverride = settings
        guard HomeDisplaySettingsFingerprint(settings) != lastHomeDisplaySettingsFingerprint else { return }
        rebuildHomeDisplayLists()
    }

    /// Rebuilds the cached regular/Shorts partitions and their display
    /// variants from the current sources and effective display settings.
    /// Called on every source/settings/hidden change, never on view reads.
    private func rebuildHomeDisplayLists() {
        homeRegularVideos = mergedVideos.filter { !$0.isShort }
        let subsShorts = sections.first { $0.section.type == .subscriptions }?.videos.filter { $0.isShort } ?? []
        var seen = Set<String>()
        homeShortsVideos = (shortsVideos + subsShorts + mergedVideos.filter { $0.isShort })
            .filter { seen.insert($0.id).inserted }

        let settings = effectiveHomeDisplaySettings()
        lastHomeDisplaySettingsFingerprint = HomeDisplaySettingsFingerprint(settings)
        let filterPolicy = ContentFilterPolicy(settings: settings)
        homeDisplayRegularVideos = filterPolicy.filter(
            homeRegularVideos.filter { !settings.hideMostRelevantSection || !$0.isMostRelevant })
        homeDisplayShortsVideos =
            InterfaceClutterPolicy.showsHomeShortsShelf(settings: settings)
            ? filterPolicy.filter(homeShortsVideos) : []
        homeDisplayGeneration += 1
    }

    // MARK: - Dependencies

    private let api: any InnerTubeAPIProtocol
    private let hiddenVideoStore: HiddenVideoStore
    private let notificationCenter: NotificationCenter
    /// Supplies the persisted settings snapshot consulted for feed focus
    /// filtering (`feedFocusMode` + `hideWatchedThreshold`). The default
    /// reads the persisted `AppSettings` store, so a mode changed in
    /// Settings (and persisted synchronously by `SettingsStore`) is picked
    /// up on the next load/pagination; `.feedFocusModeDidChange` triggers
    /// an immediate reload. Tests inject a fixed/adjustable snapshot.
    private let focusSettingsProvider: @MainActor () -> AppSettings

    /// The feed focus mode currently applied to this feed.
    public var feedFocusMode: AppSettings.FeedFocusMode {
        focusSettingsProvider().feedFocusMode
    }

    /// Settings snapshot pushed by the view layer (`SettingsStore`) for
    /// display filtering. `nil` falls back to `focusSettingsProvider()`, so
    /// injected providers (tests) keep working when no view pushed yet.
    private var homeDisplaySettingsOverride: AppSettings?
    private var lastHomeDisplaySettingsFingerprint: HomeDisplaySettingsFingerprint?

    /// Applies hidden-video filtering and then feed focus filtering.
    /// Both are pure order-preserving filters; applying focus alongside
    /// (never instead of) the hidden store keeps "Not interested" hides
    /// and blocked channels working under every mode. Pagination tokens
    /// live outside `videos` on each section, so filtering here can never
    /// drop a continuation token.
    private func feedFiltered(_ videos: [Video]) -> [Video] {
        let settings = focusSettingsProvider()
        return settings.feedFocusMode.filter(
            hiddenVideoStore.filter(videos),
            watchedThreshold: settings.hideWatchedThreshold)
    }
    private var loadTask: Task<Void, Never>?
    private var hideObserverTasks: [Task<Void, Never>] = []
    /// Tracks whether a non-nil auth token has been set. Used to distinguish a
    /// sign-in event (nil → non-nil) from a token refresh (non-nil → new non-nil)
    /// so that token refreshes during video playback do not trigger a feed reload.
    private var hasAuthToken: Bool = false

    public init(
        api: any InnerTubeAPIProtocol = InnerTubeAPI(),
        hiddenVideoStore: HiddenVideoStore = .shared,
        notificationCenter: NotificationCenter = .default,
        focusSettingsProvider: @escaping @MainActor () -> AppSettings = { AppSettings.load() }
    ) {
        self.api = api
        self.hiddenVideoStore = hiddenVideoStore
        self.notificationCenter = notificationCenter
        self.focusSettingsProvider = focusSettingsProvider
        self.sections = Self.shelfSections.map { SectionState(section: $0) }
        rebuildHomeDisplayLists()
        observeFeedHideNotifications()
    }

    // MARK: - Feed hide handling

    private func observeFeedHideNotifications() {
        let center = notificationCenter
        hideObserverTasks.append(
            Task { [weak self] in
                for await videoId in center.sendableNotifications(
                    named: .hideVideoFromFeed,
                    payload: { $0.userInfo?["videoId"] as? String }
                ) {
                    guard let self, let videoId else { continue }
                    self.removeVideo(id: videoId)
                }
            })
        hideObserverTasks.append(
            Task { [weak self] in
                for await channelId in center.sendableNotifications(
                    named: .hideChannelFromFeed,
                    payload: { $0.userInfo?["channelId"] as? String }
                ) {
                    guard let self, let channelId else { continue }
                    self.removeChannel(id: channelId)
                }
            })
        hideObserverTasks.append(
            Task { [weak self] in
                for await _ in center.notificationSignals(named: .activeChannelDidChange) {
                    guard let self, self.hasAuthToken else { continue }
                    self.load()
                }
            })
        hideObserverTasks.append(
            Task { [weak self] in
                for await _ in center.notifications(named: .feedFocusModeDidChange) {
                    guard let self else { continue }
                    homeLog.notice("feedFocusModeDidChange — reloading Home feed")
                    self.load()
                }
            })
    }

    public func removeVideo(id: String) {
        for i in sections.indices {
            sections[i].videos.removeAll { $0.id == id }
        }
        mergedVideos.removeAll { $0.id == id }
        shortsVideos.removeAll { $0.id == id }
        rebuildHomeDisplayLists()
    }

    public func removeChannel(id: String) {
        for i in sections.indices {
            sections[i].videos.removeAll { $0.channelId == id }
        }
        mergedVideos.removeAll { $0.channelId == id }
        shortsVideos.removeAll { $0.channelId == id }
        rebuildHomeDisplayLists()
    }

    /// Cancels all in-flight and background work (the main load task, the
    /// Shorts preload loop, and the feed-hide notification observers). Callers
    /// that create short-lived `HomeViewModel` instances — e.g. tests — should
    /// call this when done to avoid orphaned tasks bleeding state into later use.
    public func cancel() {
        loadTask?.cancel()
        shortsPreloadTask?.cancel()
        hideObserverTasks.forEach { $0.cancel() }
    }

    // MARK: - Public API

    public func load() {
        loadTask?.cancel()
        shortsPreloadTask?.cancel()
        error = nil
        isRefreshing = true

        let snapshot = HomeLoadSnapshot(
            hadContent: !mergedVideos.isEmpty || sections.contains { !$0.videos.isEmpty } || !shortsVideos.isEmpty,
            loadedAt: loadedAt,
            sectionVideos: Dictionary(uniqueKeysWithValues: sections.map { ($0.id, $0.videos) }),
            sectionTokens: Dictionary(uniqueKeysWithValues: sections.map { ($0.id, $0.nextPageToken) })
        )
        if !snapshot.hadContent {
            loadedAt = nil
            shortsVideos = []
            shortsNextPageToken = nil
            mergedVideos = []
        }
        for i in sections.indices {
            sections[i].isLoading = true
            sections[i].isLoadingMore = false
            sections[i].hasFailed = false
            if !snapshot.hadContent {
                sections[i].videos = []
                sections[i].nextPageToken = nil
            }
        }
        rebuildHomeDisplayLists()
        let api = self.api
        loadTask = Task { [self] in
            await performLoad(snapshot: snapshot, api: api)
        }
    }

    private func performLoad(snapshot: HomeLoadSnapshot, api: any InnerTubeAPIProtocol) async {
        // Fetch shorts in parallel with the home/subs feed; the TV home feed
        // (FEwhat_to_watch) never includes a Shorts shelf.
        async let fetchedShortsResult = HomeViewModel.fetchShortsVideos(api: api)
        var anyFeedFailure = false
        await withTaskGroup(of: HomeSectionOutcome.self) { group in
            for state in sections {
                let sectionId = state.id
                let type = state.section.type
                group.addTask {
                    HomeSectionOutcome(
                        sectionId: sectionId,
                        fetch: await HomeViewModel.fetchVideos(type: type, api: api)
                    )
                }
            }
            for await outcome in group {
                guard !Task.isCancelled else { break }
                applySectionOutcome(outcome, snapshot: snapshot, anyFeedFailure: &anyFeedFailure)
            }
        }
        guard !Task.isCancelled else { return }
        // Both sections are now loaded. Rebuild the full interleaved list once,
        // replacing the partial first-arrived list.
        rebuildMergedVideos()
        let shorts = await fetchedShortsResult
        guard !Task.isCancelled else { return }
        if shorts.failed {
            if !snapshot.hadContent {
                shortsVideos = []
                shortsNextPageToken = nil
            }
        } else {
            shortsVideos = feedFiltered(shorts.videos)
            // Modes that hide Shorts must not keep paging a shelf that can
            // never appear; dropping the token stops Shorts pagination.
            shortsNextPageToken = feedFocusMode.hidesShorts ? nil : shorts.token
        }
        rebuildHomeDisplayLists()
        error = anyFeedFailure ? HomeFeedError.unavailable : nil
        // Fill the initial threshold (6 iOS / 8 tvOS) quickly. Further pages are
        // loaded lazily as the user scrolls to the last card. Shorts-hiding
        // focus modes skip this entirely — every fetched Short would be
        // filtered straight back out.
        if !feedFocusMode.hidesShorts {
            await loadMoreShortsIfNeeded()
        }
        guard !Task.isCancelled else { return }
        isRefreshing = false
        loadedAt = anyFeedFailure ? (snapshot.hadContent ? snapshot.loadedAt : nil) : Date()
        let merged = self.mergedVideos
        let mergedShorts = merged.filter { $0.isShort }.count
        homeLog.notice(
            "load complete: merged=\(merged.count) regular=\(merged.count - mergedShorts) mergedShorts=\(mergedShorts) shortsSection=\(shortsVideos.count) failed=\(anyFeedFailure)"
        )
        // Keep paging Shorts content in the background toward preloadMoreShorts's
        // higher threshold, without delaying the load completion above.
        if !feedFocusMode.hidesShorts {
            shortsPreloadTask = Task { @MainActor [weak self] in
                await self?.preloadMoreShorts()
            }
        }
    }

    private func applySectionOutcome(
        _ outcome: HomeSectionOutcome,
        snapshot: HomeLoadSnapshot,
        anyFeedFailure: inout Bool
    ) {
        if outcome.fetch.failed { anyFeedFailure = true }
        guard let idx = sections.firstIndex(where: { $0.id == outcome.sectionId }) else { return }
        if outcome.fetch.failed {
            if snapshot.hadContent {
                // Preserve the last successful shelf while surfacing a refresh error.
                sections[idx].videos = feedFiltered(snapshot.sectionVideos[outcome.sectionId] ?? [])
                sections[idx].nextPageToken = snapshot.sectionTokens[outcome.sectionId] ?? nil
                sections[idx].hasFailed = sections[idx].videos.isEmpty
            } else {
                sections[idx].videos = []
                sections[idx].nextPageToken = nil
                sections[idx].hasFailed = true
            }
        } else {
            let visible = feedFiltered(outcome.fetch.videos)
            sections[idx].videos = visible
            sections[idx].nextPageToken = outcome.fetch.token
            sections[idx].hasFailed = visible.isEmpty
            // Show the first-arrived section immediately as a flat list so the user
            // sees content right away; do not interleave until both sections finish.
            if mergedVideos.isEmpty, !visible.isEmpty {
                mergedVideos = visible
            }
        }
        rebuildHomeDisplayLists()
        sections[idx].isLoading = false
    }

    public func updateAuthToken(_ token: String?) async {
        let wasAuthenticated = hasAuthToken
        hasAuthToken = token != nil
        await api.setAuthToken(token)
        if token != nil && !wasAuthenticated {
            // Only reload on sign-in (nil → token). Token refreshes that happen
            // during video playback keep the same sign-in state and must not
            // wipe and reload the home feed.
            load()
        }
    }

    /// Refreshes both shelves if the last successful load was more than
    /// `threshold` seconds ago (default 15 min). No-op while loading.
    public func refreshIfStale(threshold: TimeInterval = 15 * 60) {
        guard !isRefreshing else { return }
        let age = loadedAt.map { Date().timeIntervalSince($0) } ?? .infinity
        guard age > threshold else { return }
        let ageDesc = age.isFinite ? "\(Int(age))s" : "never loaded"
        homeLog.notice("refreshIfStale: age=\(ageDesc) — reloading shelves")
        load()
    }

    // MARK: - Pagination

    public func loadMore(sectionId: String) {
        guard let idx = sections.firstIndex(where: { $0.id == sectionId }),
            let token = sections[idx].nextPageToken,
            !sections[idx].isLoadingMore,
            !sections[idx].isLoading
        else { return }
        sections[idx].isLoadingMore = true
        let type = sections[idx].section.type
        let hiddenStore = hiddenVideoStore
        // Snapshot focus settings before the Task so pagination filters with
        // the mode that was current when the page was requested.
        let focusSettings = focusSettingsProvider()
        Task {
            let (newVideos, nextToken) = await HomeViewModel.fetchMoreVideos(type: type, token: token, api: api)
            if let idx = sections.firstIndex(where: { $0.id == sectionId }) {
                // Use a growing set so IDs that appear multiple times within
                // newVideos itself (same page returning the same video twice)
                // are also caught — not just duplicates against existing videos.
                var seenIds = Set(sections[idx].videos.map(\.id))
                let focusFiltered = focusSettings.feedFocusMode.filter(
                    hiddenStore.filter(newVideos),
                    watchedThreshold: focusSettings.hideWatchedThreshold)
                let deduplicated = focusFiltered.filter { seenIds.insert($0.id).inserted }
                sections[idx].videos.append(contentsOf: deduplicated)
                // NOTE: Do NOT sort after appending. The YouTube subscription feed API
                // returns pages in reverse-chronological order — page N+1 videos are
                // always older than page N. Sorting the entire array after each append
                // reorders existing items in SwiftUI's ForEach / mergedVideos interleave,
                // which breaks the LazyVGrid scroll position (content shifts under the
                // user's offset, making previously-seen cards reappear and the list
                // appear to jump back).
                //
                // Stable-append to mergedVideos: only add videos not already present,
                // preserving all existing card positions.
                let existingMergedIds = Set(mergedVideos.map(\.id))
                let newForMerged = deduplicated.filter { !existingMergedIds.contains($0.id) }
                mergedVideos.append(contentsOf: newForMerged)
                sections[idx].nextPageToken = nextToken
                sections[idx].isLoadingMore = false
                rebuildHomeDisplayLists()
            }
        }
    }

    /// Called by the merged home feed when the user scrolls near the bottom.
    /// Pages both the recommended and subscriptions sections simultaneously so
    /// the interleaved list keeps growing evenly.
    public func loadMoreMerged() {
        for state in sections where state.section.type == .home || state.section.type == .subscriptions {
            loadMore(sectionId: state.id)
        }
    }

    /// Called by the view when the user scrolls to the last card in the Shorts row.
    /// Loads the next page unconditionally — no minimum-count threshold — so the row
    /// grows on demand as the user scrolls past the already-loaded cards.
    public func loadNextShortsPage() {
        let subsToken = sections.first { $0.section.type == .subscriptions }?.nextPageToken
        homeLog.notice(
            "loadNextShortsPage: called — count=\(shortsVideos.count) isLoading=\(isLoadingMoreShorts) searchToken=\(shortsNextPageToken != nil) subsToken=\(subsToken != nil)"
        )
        guard !isLoadingMoreShorts, shortsNextPageToken != nil || subsToken != nil else {
            homeLog.notice("loadNextShortsPage: skipped — no tokens available")
            return
        }
        Task { @MainActor [weak self] in
            await self?.fetchAndAppendNextShortsPage()
        }
    }

    private func fetchAndAppendNextShortsPage() async {
        let subsToken = sections.first { $0.section.type == .subscriptions }?.nextPageToken
        guard !isLoadingMoreShorts, shortsNextPageToken != nil || subsToken != nil else { return }
        isLoadingMoreShorts = true
        defer { isLoadingMoreShorts = false }
        _ = await fetchOneShortsPage()
    }

    /// Fetches one increment of Shorts content: a FEshorts search-continuation page
    /// if available, falling back to one subscriptions-continuation page if the
    /// search page is exhausted or returned nothing new. Search results land in
    /// `shortsVideos`; subs results land in `sections[subscriptions].videos` — both
    /// are surfaced together via `homeShortsVideos`.
    /// Returns `true` if any new videos were appended.
    private func fetchOneShortsPage() async -> Bool {
        // Shorts-hiding focus modes never page Shorts content in.
        guard !feedFocusMode.hidesShorts else { return false }
        // Phase 1: one search page (srch: token from fetchShorts).
        if let token = shortsNextPageToken {
            homeLog.notice("fetchOneShortsPage search: fetching token=\(String(token.prefix(16)))\u{2026}")
            do {
                let more = try await api.fetchShortsMore(continuationToken: token)
                let existingIDs = Set(shortsVideos.map(\.id))
                let newVideos = feedFiltered(more.videos.filter { !existingIDs.contains($0.id) })
                shortsVideos.append(contentsOf: newVideos)
                shortsNextPageToken = more.nextPageToken
                homeLog.notice(
                    "fetchOneShortsPage search: added \(newVideos.count) total=\(shortsVideos.count) hasMore=\(more.nextPageToken != nil)"
                )
                rebuildHomeDisplayLists()
                if !newVideos.isEmpty {
                    return true
                }
                // Search page returned 0 new Shorts — fall through to Phase 2
            } catch {
                homeLog.error("fetchOneShortsPage search: failed: \(error.localizedDescription)")
                shortsNextPageToken = nil
            }
        }
        // Phase 2: one subs page when search is exhausted or returned nothing new.
        if let idx = sections.firstIndex(where: { $0.section.type == .subscriptions }),
            let token = sections[idx].nextPageToken
        {
            homeLog.notice("fetchOneShortsPage subs: fetching token=\(String(token.prefix(16)))\u{2026}")
            let more = await Self.fetchMoreVideos(type: .subscriptions, token: token, api: api)
            let existingIDs = Set(sections[idx].videos.map(\.id))
            let newVideos = feedFiltered(more.0.filter { !existingIDs.contains($0.id) })
            sections[idx].videos.append(contentsOf: newVideos)
            sections[idx].nextPageToken = more.1
            let newShorts = newVideos.filter { $0.isShort }.count
            homeLog.notice(
                "fetchOneShortsPage subs: added \(newVideos.count) (\(newShorts) shorts) hasMore=\(more.1 != nil)")
            rebuildHomeDisplayLists()
            return !newVideos.isEmpty
        }
        return false
    }

    /// Auto-loads an additional page of FEshorts if the current count falls below
    /// the threshold needed to fill 2 horizontal screens.
    /// iOS: ~3 cards/screen → threshold = 6; tvOS: ~4 cards/screen → threshold = 8.
    func loadMoreShortsIfNeeded() async {
        #if os(tvOS)
        let threshold = 8
        #else
        let threshold = 6
        #endif
        guard !isLoadingMoreShorts else {
            homeLog.notice("loadMoreShortsIfNeeded: skipped — already loading")
            return
        }
        guard shortsVideos.count < threshold, shortsNextPageToken != nil else {
            // If search token is exhausted but subs has a continuation, Phase 2 of
            // fetchOneShortsPage will cover it. Nothing to do here.
            homeLog.notice(
                "loadMoreShortsIfNeeded: skipped count=\(shortsVideos.count) hasToken=\(shortsNextPageToken != nil) loading=\(isLoadingMoreShorts)"
            )
            return
        }
        isLoadingMoreShorts = true
        defer { isLoadingMoreShorts = false }
        var loopIteration = 0
        // Loop until we have at least `threshold` items or pages run out.
        while shortsVideos.count < threshold, shortsNextPageToken != nil {
            loopIteration += 1
            homeLog.notice(
                "loadMoreShortsIfNeeded: loop=\(loopIteration) count=\(shortsVideos.count) threshold=\(threshold)")
            guard await fetchOneShortsPage() else { break }
        }
    }

    /// Continues fetching Shorts pages in the background (search continuation, then
    /// subscriptions continuation) until `homeShortsVideos.count` reaches
    /// `preloadHighThreshold` or both sources are exhausted. Started as a
    /// fire-and-forget task after `load()` finishes its fast initial fill
    /// (`loadMoreShortsIfNeeded`), so the Shorts row keeps growing for an
    /// endless-scroll experience without delaying `isRefreshing = false`.
    private func preloadMoreShorts() async {
        #if os(tvOS)
        let preloadHighThreshold = 50
        #else
        let preloadHighThreshold = 40
        #endif
        guard !isLoadingMoreShorts else { return }
        isLoadingMoreShorts = true
        defer { isLoadingMoreShorts = false }
        var loopIteration = 0
        while !Task.isCancelled, homeShortsVideos.count < preloadHighThreshold {
            let subsToken = sections.first { $0.section.type == .subscriptions }?.nextPageToken
            guard shortsNextPageToken != nil || subsToken != nil else {
                homeLog.notice(
                    "preloadMoreShorts: stopping — no continuation tokens left, count=\(homeShortsVideos.count)")
                break
            }
            loopIteration += 1
            homeLog.notice(
                "preloadMoreShorts: iteration=\(loopIteration) count=\(homeShortsVideos.count)/\(preloadHighThreshold)")
            guard await fetchOneShortsPage() else {
                homeLog.notice("preloadMoreShorts: stopping — page returned no new videos")
                break
            }
        }
    }

    // MARK: - Private fetch helpers

    /// Fetches the FEshorts feed. Non-isolated so it runs concurrently with
    /// the home/subs task group.
    private static func fetchShortsVideos(
        api: any InnerTubeAPIProtocol
    ) async -> HomeFetchOutcome {
        do {
            let group = try await api.fetchShorts()
            let hasToken = group.nextPageToken != nil
            homeLog.notice("fetchShortsVideos → \(group.videos.count) shorts hasToken=\(hasToken)")
            return HomeFetchOutcome(videos: group.videos, token: group.nextPageToken, failed: false)
        } catch {
            homeLog.error("fetchShortsVideos failed: \(error.localizedDescription)")
            return HomeFetchOutcome(videos: [], token: nil, failed: true)
        }
    }

    /// Non-isolated so child tasks run on the global executor and network
    /// calls can overlap.
    private static func fetchVideos(
        type: BrowseSection.SectionType, api: any InnerTubeAPIProtocol
    ) async -> HomeFetchOutcome {
        do {
            switch type {
            case .subscriptions:
                let group = try await api.fetchSubscriptions()
                let shortsCount = group.videos.filter { $0.isShort }.count
                homeLog.notice(
                    "fetchVideos subs: total=\(group.videos.count) shorts=\(shortsCount) regular=\(group.videos.count - shortsCount)"
                )
                return HomeFetchOutcome(
                    videos: Array(group.videos.prefix(InnerTubeClients.maxVideoResults)),
                    token: group.nextPageToken,
                    failed: false
                )
            case .home:
                let rows = try await api.fetchHomeRows()
                let token = rows.last(where: { $0.nextPageToken != nil })?.nextPageToken
                var seen = Set<String>()
                let deduped = rows.flatMap(\.videos).filter { seen.insert($0.id).inserted }
                let fetchedShortsCount = deduped.filter { $0.isShort }.count
                homeLog.notice(
                    "fetchVideos home: total=\(deduped.count) shorts=\(fetchedShortsCount) regular=\(deduped.count - fetchedShortsCount)"
                )
                if deduped.isEmpty {
                    // Home feed empty (no watch history / feedNudgeRenderer) — fall back to popular
                    do {
                        let popular = try await api.search(query: "popular")
                        return HomeFetchOutcome(
                            videos: popular.videos, token: popular.nextPageToken, failed: false)
                    } catch {
                        homeLog.error(
                            "HomeViewModel fetch popular fallback: \(error.localizedDescription)")
                        return HomeFetchOutcome(videos: [], token: nil, failed: true)
                    }
                }
                return HomeFetchOutcome(
                    videos: Array(deduped.prefix(InnerTubeClients.maxVideoResults)),
                    token: token,
                    failed: false
                )
            default:
                return HomeFetchOutcome(videos: [], token: nil, failed: false)
            }
        } catch {
            homeLog.error("HomeViewModel fetch \(String(describing: type)): \(error.localizedDescription)")
            return HomeFetchOutcome(videos: [], token: nil, failed: true)
        }
    }

    private static func fetchMoreVideos(
        type: BrowseSection.SectionType, token: String, api: any InnerTubeAPIProtocol
    ) async -> ([Video], String?) {
        do {
            switch type {
            case .subscriptions:
                let group = try await retryWithBackoff(label: "HomeVM.subs") {
                    try await api.fetchSubscriptions(continuationToken: token)
                }
                let shortsCount = group.videos.filter { $0.isShort }.count
                homeLog.notice(
                    "fetchMoreVideos subs: total=\(group.videos.count) shorts=\(shortsCount) regular=\(group.videos.count - shortsCount)"
                )
                return (group.videos, group.nextPageToken)
            case .home:
                let rows = try await retryWithBackoff(label: "HomeVM.home") {
                    try await api.fetchHomeRows(continuationToken: token)
                }
                let nextToken = rows.last(where: { $0.nextPageToken != nil })?.nextPageToken
                // Dedup within the page — YouTube can return the same video ID
                // in multiple shelves of the same continuation response.
                var seen = Set<String>()
                let deduped = rows.flatMap(\.videos).filter { seen.insert($0.id).inserted }
                return (deduped, nextToken)
            default:
                return ([], nil)
            }
        } catch {
            homeLog.error("HomeViewModel loadMore \(String(describing: type)): \(error.localizedDescription)")
            return ([], nil)
        }
    }
}
