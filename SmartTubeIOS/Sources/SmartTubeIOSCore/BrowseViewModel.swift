import Foundation
import Observation
import os

private let browseLog = ViewModelLogger(category: "Browse")

// MARK: - BrowseError

public enum BrowseError: LocalizedError {
    case timeout

    public var errorDescription: String? {
        switch self {
        case .timeout:
            return "The feed took too long to load. Check your connection and try again."
        }
    }
}

/// The `AppSettings` fields that affect `BrowseViewModel.displayVideos`.
/// Compared on every `updateDisplaySettings` call so an unchanged snapshot
/// never rebuilds the cached list.
private struct BrowseDisplaySettingsFingerprint: Equatable {
    let hideShorts: Bool
    let contentFiltersEnabled: Bool
    let blockedKeywords: [String]
    let blockedChannels: [String: String]
    let safeModeEnabled: Bool

    init(_ settings: AppSettings) {
        hideShorts = settings.hideShorts
        contentFiltersEnabled = settings.contentFiltersEnabled
        blockedKeywords = settings.blockedKeywords
        blockedChannels = settings.blockedChannels
        safeModeEnabled = settings.safeModeEnabled
    }
}

// MARK: - BrowseViewModel
//
// Drives the main browse screen.  Mirrors the Android `BrowsePresenter`.

@MainActor
@Observable
public final class BrowseViewModel {

    // MARK: - State

    public private(set) var sections: [BrowseSection] = BrowseSection.defaultSections
    public private(set) var currentSection: BrowseSection = BrowseSection.defaultSections[0]
    public private(set) var videoGroups: [VideoGroup] = [] {
        didSet { rebuildDisplayVideos() }
    }
    /// Flat concatenation of `videoGroups` videos, rebuilt on change (see
    /// `rebuildDisplayVideos`) so views never re-flatten per body evaluation.
    public private(set) var flattenedVideos: [Video] = []
    /// BrowseView's display list: `flattenedVideos` filtered by the effective
    /// display settings (`hideShorts` + `ContentFilterPolicy`), rebuilt on
    /// change instead of per body evaluation. Pagination tokens stay on
    /// `videoGroups`; this list is display-only and never mutates the groups.
    public private(set) var displayVideos: [Video] = []
    /// Bumped on every display-list rebuild; plain reads never bump it.
    /// Tests use it to prove the lists are cached (no recompute on read,
    /// recompute on groups/settings/hidden/focus change).
    @ObservationIgnored var displayVideosGeneration: Int = 0
    /// Populated when the current section is `.channels`; empty for all other sections.
    public private(set) var subscribedChannels: [Channel] = []
    public private(set) var isLoading: Bool = false
    /// True while a pagination (loadMore) request is in flight. Distinct from `isLoading`,
    /// which covers the initial/refresh fetch. Keeping these separate prevents the preload
    /// cache work that follows the initial fetch from blocking subsequent loadMore calls.
    private var isLoadingMore: Bool = false
    public var error: Error?
    /// True when the current section requires authentication and the user is not signed in.
    public private(set) var isAuthRequired: Bool = false
    /// Shorts fetched from FEshorts for the Recommended section.
    /// Always empty for all other sections.
    public private(set) var recommendedShortsVideos: [Video] = []
    /// Keeps track of Most Relevant shelf videos
    public private(set) var mostRelevantVideos: [Video] = []
    /// Timestamp of the last successful content fetch for the current section.
    /// Used to detect stale feeds after the app returns from background.
    public private(set) var loadedAt: Date? = nil
    /// A video to open immediately via deeplink / URL interception.
    /// Cleared by the UI after the player is presented.
    public var deepLinkedVideo: Video?
    /// Called with the Home page's videos after each successful Home load (empty when
    /// signed out). The iOS app uses it to refresh the Home Screen widget (task #353).
    @ObservationIgnored public var onHomeLoaded: (@MainActor ([Video]) -> Void)?

    // MARK: - Dependencies

    private let api: any InnerTubeAPIProtocol
    private let localHistory: LocalWatchHistoryStore
    private let watchLaterMembership: WatchLaterMembershipStore
    private let notificationCenter: NotificationCenter
    private let performanceMetrics: PerformanceMetricsStore
    private let performanceClock: MonotonicClock
    private let hiddenVideoStore: HiddenVideoStore
    /// Supplies the persisted settings snapshot consulted for feed focus
    /// filtering (`feedFocusMode` + `hideWatchedThreshold`). The default
    /// reads the persisted `AppSettings` store, so a mode changed in
    /// Settings (persisted synchronously by `SettingsStore`) applies on
    /// the next load/pagination; `.feedFocusModeDidChange` reloads the
    /// current section immediately when it is a focus-filtered section.
    private let focusSettingsProvider: @MainActor () -> AppSettings

    /// Feed sections the persisted focus mode applies to. History (watched
    /// videos are its point), the dedicated Shorts/Live sections (opening
    /// that chip is the explicit intent), Watch Later, Playlists, Channels
    /// and the category sections (Music/Gaming/News/Sports) are deliberately
    /// unaffected — the same rule that keeps Search/Library/Channel out.
    private static let focusFilteredSectionTypes: Set<BrowseSection.SectionType> = [
        .home, .recommended, .subscriptions,
    ]

    /// The feed focus mode currently applied to focus-filtered sections.
    public var feedFocusMode: AppSettings.FeedFocusMode {
        focusSettingsProvider().feedFocusMode
    }

    /// Settings snapshot pushed by the view layer (`SettingsStore`) for
    /// display filtering. `nil` falls back to `focusSettingsProvider()`, so
    /// injected providers (tests) and persisted settings keep working when
    /// no view has pushed a snapshot yet.
    private var displaySettingsOverride: AppSettings?
    private var lastDisplaySettingsFingerprint: BrowseDisplaySettingsFingerprint?

    private func effectiveDisplaySettings() -> AppSettings {
        displaySettingsOverride ?? focusSettingsProvider()
    }

    /// Pushes the view layer's current settings for display filtering.
    /// Rebuilds the cached display lists only when a display-relevant field
    /// (`hideShorts`, content-filter rules) actually changed.
    public func updateDisplaySettings(_ settings: AppSettings) {
        displaySettingsOverride = settings
        guard BrowseDisplaySettingsFingerprint(settings) != lastDisplaySettingsFingerprint else { return }
        rebuildDisplayVideos()
    }

    /// Rebuilds `flattenedVideos` and `displayVideos` from the current
    /// groups and effective display settings. Called on every
    /// groups/settings/hidden/focus change (the same points that call
    /// `applyHiddenFilter`), never on view reads.
    private func rebuildDisplayVideos() {
        let settings = effectiveDisplaySettings()
        lastDisplaySettingsFingerprint = BrowseDisplaySettingsFingerprint(settings)
        flattenedVideos = videoGroups.flatMap(\.videos)
        let filterPolicy = ContentFilterPolicy(settings: settings)
        displayVideos = filterPolicy.filter(
            flattenedVideos.filter { !settings.hideShorts || !$0.isShort })
        displayVideosGeneration += 1
    }

    private var fetchTask: Task<Void, Never>?
    private var enrichTask: Task<Void, Never>?
    /// When `false`, the History section returns empty content rather than fetching from YouTube.
    private var historyEnabled: Bool = true
    /// Counts consecutive pages fetched for the Shorts chip that produced 0 new unique videos
    /// (all results were already in the list). After 3 consecutive empty pages we clear the
    /// nextPageToken so the scroll-trigger sentinel cannot loop forever on a sparse result set.
    private var consecutiveEmptyShortPages: Int = 0
    /// True when the Recommended section fell back to a `/search?q=popular` result
    /// because the unauthenticated `/browse` home feed returned 0 videos.
    /// In this mode, pagination must also go through `/search` (not `/browse`).
    private var recommendedUsesSearchFallback: Bool = false
    /// True when a non-nil auth token has been set via updateAuthToken(_:).
    /// Used to select between the authenticated YouTube endpoints and the local RSS feed path.
    private var hasAuthToken: Bool = false
    private var settingsProvider: (any BrowseSettingsProviding)?
    private var hideObserverTasks: [Task<Void, Never>] = []

    public init(
        api: any InnerTubeAPIProtocol = InnerTubeAPI(), initialSection: BrowseSection? = nil,
        localHistory: LocalWatchHistoryStore = .shared,
        watchLaterMembership: WatchLaterMembershipStore = .shared,
        notificationCenter: NotificationCenter = .default,
        performanceMetrics: PerformanceMetricsStore = .shared,
        performanceClock: MonotonicClock = .system,
        hiddenVideoStore: HiddenVideoStore = .shared,
        focusSettingsProvider: @escaping @MainActor () -> AppSettings = { AppSettings.load() }
    ) {
        self.localHistory = localHistory
        self.watchLaterMembership = watchLaterMembership
        self.notificationCenter = notificationCenter
        self.performanceMetrics = performanceMetrics
        self.performanceClock = performanceClock
        self.hiddenVideoStore = hiddenVideoStore
        self.focusSettingsProvider = focusSettingsProvider
        self.api = api
        if let initial = initialSection {
            // Ensure the initial section appears in the picker list.
            if !sections.contains(initial) {
                sections = [initial] + sections
            }
            currentSection = initial
        }
        rebuildDisplayVideos()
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
                for await change in center.sendableNotifications(
                    named: .watchLaterDidChange,
                    payload: { note in
                        (
                            videoId: note.userInfo?["videoId"] as? String,
                            added: note.userInfo?["added"] as? Bool ?? false
                        )
                    }
                ) {
                    guard let self, let videoId = change.videoId else { continue }
                    self.applyWatchLaterChange(videoId: videoId, added: change.added)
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
                    self.loadContent(refresh: true, source: "channelSwitch")
                }
            })
        hideObserverTasks.append(
            Task { [weak self] in
                for await change in center.sendableNotifications(
                    named: .localWatchHistoryDidChange,
                    payload: { note in
                        (
                            action: note.userInfo?["action"] as? String,
                            videoId: note.userInfo?["videoId"] as? String
                        )
                    }
                ) {
                    guard let self, self.currentSection.type == .history else { continue }
                    if change.action == "clear" {
                        self.videoGroups = []
                        self.rebuildDisplayVideos()
                    } else if change.action == "remove", let videoId = change.videoId {
                        self.removeVideo(id: videoId)
                    } else if change.action == "record" {
                        self.loadContent(refresh: true, source: "localHistoryRecord")
                    }
                }
            })
        hideObserverTasks.append(
            Task { [weak self] in
                for await _ in center.notificationSignals(named: .playlistsDidChange) {
                    guard let self, self.hasAuthToken, self.currentSection.type == .playlists else { continue }
                    self.loadContent(for: self.currentSection, refresh: true, source: "playlistsDidChange")
                }
            })
        hideObserverTasks.append(
            Task { [weak self] in
                for await _ in center.notifications(named: .feedFocusModeDidChange) {
                    guard let self,
                        Self.focusFilteredSectionTypes.contains(self.currentSection.type)
                    else { continue }
                    browseLog.notice("feedFocusModeDidChange — reloading \(self.currentSection.title)")
                    self.loadContent(
                        for: self.currentSection, refresh: true, source: "feedFocusModeDidChange")
                }
            })
    }

    public func removeVideo(id: String) {
        for index in videoGroups.indices {
            videoGroups[index].videos.removeAll { $0.id == id }
        }
        rebuildDisplayVideos()
    }

    /// Removes a single video from on-device watch history (and its saved resume
    /// position) and drops it from the open History list immediately.
    public func removeHistoryItem(videoId: String) {
        localHistory.remove(videoId: videoId)
        removeVideo(id: videoId)
        Task { await VideoStateStore.shared.clear(videoId: videoId) }
    }

    /// Clears on-device watch history and saved resume positions. The visible
    /// History list empties immediately; account history refreshes on next load.
    public func clearHistory() {
        localHistory.clear()
        if currentSection.type == .history {
            videoGroups = []
            rebuildDisplayVideos()
        }
        Task { await VideoStateStore.shared.clearAll() }
    }

    /// Keeps an open Watch Later section in step with adds/removes made in this app, instead
    /// of waiting for a refresh (and YouTube's index) — #157.
    func applyWatchLaterChange(videoId: String, added: Bool) {
        guard currentSection.type == .watchLater else { return }
        if !added {
            removeVideo(id: videoId)
            return
        }
        guard let video = watchLaterMembership.savedVideo(videoId),
            !videoGroups.contains(where: { $0.videos.contains { $0.id == videoId } })
        else { return }
        if videoGroups.isEmpty {
            videoGroups = [VideoGroup(title: BrowseSection.SectionType.watchLater.defaultTitle, videos: [video])]
        } else {
            videoGroups[0].videos.insert(video, at: 0)
        }
        rebuildDisplayVideos()
    }

    public func removeChannel(id: String) {
        for index in videoGroups.indices {
            videoGroups[index].videos.removeAll { $0.channelId == id }
        }
        rebuildDisplayVideos()
    }

    // MARK: - Section selection

    public func select(section: BrowseSection) {
        guard section != currentSection else {
            browseLog.notice("select: already on section \(section.title) — ignored")
            return
        }
        let fromTitle = currentSection.title
        browseLog.notice("select: switching to \(section.title) from \(fromTitle)")
        currentSection = section
        loadContent(for: section, refresh: true, source: "select")
    }

    /// Reloads the given section unconditionally, bypassing the same-section guard in `select`.
    /// Use this to retry a failed/empty fetch or to recover from an observation gap.
    public func reload(section: BrowseSection) {
        browseLog.notice("reload: forcing refresh of \(section.title)")
        currentSection = section
        loadContent(for: section, refresh: true, source: "reload")
    }

    /// Rebuilds the visible sections list from settings.
    /// Call this when AppSettings.enabledSections changes.
    public func configureSections(_ enabledTypes: [BrowseSection.SectionType]) {
        let allSections = BrowseSection.allSections
        let ordered = enabledTypes.compactMap { type in allSections.first { $0.type == type } }
        sections = ordered.isEmpty ? BrowseSection.defaultSections : ordered
        // If current section is no longer in the list, switch to first
        if !sections.contains(currentSection), let first = sections.first {
            currentSection = first
        }
    }

    // MARK: - Loading

    public func loadContent(for section: BrowseSection? = nil, refresh: Bool = false, source: String = "unknown") {
        let target = section ?? currentSection
        let chCount = subscribedChannels.count
        let vCount = videoGroups.flatMap(\.videos).count
        let loading = isLoading
        browseLog.notice(
            "loadContent source=\(source) section=\(target.title) refresh=\(refresh) channels=\(chCount) videos=\(vCount) loading=\(loading)"
        )
        if refresh {
            videoGroups = []
            subscribedChannels = []
            recommendedShortsVideos = []
            loadedAt = nil
            consecutiveEmptyShortPages = 0
            enrichTask?.cancel()
            enrichTask = nil
        }
        // UI-testing synchronous inject: when `--uitesting-inject-recommended-ids=<ids>`
        // is present and the target section is `.recommended`, populate videoGroups
        // immediately on the main actor without an async fetch. This avoids race
        // conditions between the Task scheduling / cancellation and the view update.
        if target.type == .recommended,
            let arg = ProcessInfo.processInfo.arguments.first(where: {
                $0.hasPrefix("--uitesting-inject-recommended-ids=")
            })
        {
            let raw = String(arg.dropFirst("--uitesting-inject-recommended-ids=".count))
            let ids = raw.split(separator: ",").map(String.init).filter { !$0.isEmpty }
            if !ids.isEmpty {
                isAuthRequired = false
                recommendedUsesSearchFallback = false
                isLoading = false
                // Use .row layout (eager HStack inside ScrollView(.horizontal)) so all cards
                // are always rendered in the accessibility tree on iOS 26. LazyVGrid (.grid)
                // uses lazy rendering and its items do not appear in the XCTest accessibility tree.
                // Create 5 rows so the vertical scroll view has enough content for scroll-position
                // tests to swipe and move rows off-screen.
                videoGroups = (0..<5).map { rowIdx in
                    let rowVideos = ids.enumerated().map { i, id in
                        Video(
                            id: rowIdx == 0 ? id : "\(id)-\(rowIdx)",
                            title: id, channelTitle: "Test Channel")
                    }
                    return VideoGroup(
                        title: rowIdx == 0 ? "Recommended" : nil,
                        videos: rowVideos, layout: .row)
                }
                rebuildDisplayVideos()
                browseLog.notice("UI-testing inject: populated \(ids.count) recommended videos synchronously")
                return
            }
        }
        fetchTask?.cancel()
        fetchTask = Task { await fetchSection(target) }
    }

    public func loadMoreIfNeeded(lastVideo: Video) {
        // Use `contains` instead of `==` on the raw last video: when "Hide Shorts" is on,
        // the caller's last visible video may not be the raw last video (the raw last video
        // might be a Short that was filtered out). The user has reached the end of filtered
        // content as long as their last visible video appears anywhere in the last raw group.
        guard let lastGroup = videoGroups.last,
            lastGroup.videos.contains(where: { $0.id == lastVideo.id }),
            lastGroup.nextPageToken != nil,
            !isLoadingMore
        else {
            let hasToken = videoGroups.last?.nextPageToken != nil
            let lastVideoInGroup = videoGroups.last?.videos.contains(where: { $0.id == lastVideo.id }) == true
            browseLog.notice(
                "loadMore skipped: section=\(currentSection.title) isLoading=\(isLoading) isLoadingMore=\(isLoadingMore) hasToken=\(hasToken) lastVideoMatch=\(lastVideoInGroup)"
            )
            return
        }
        browseLog.notice(
            "loadMore triggered: section=\(currentSection.title) currentCount=\(videoGroups.first?.videos.count ?? 0)")
        isLoadingMore = true  // synchronous guard — prevents duplicate pagination tasks before the Task body runs
        fetchTask = Task { await fetchNextPage(for: currentSection) }
    }

    /// Refreshes the current section's feed if the last successful fetch was more than
    /// `threshold` seconds ago (default 15 min). No-op while a fetch is already in flight.
    public func refreshIfStale(threshold: TimeInterval = 15 * 60) {
        guard !isLoading else { return }
        let age = loadedAt.map { Date().timeIntervalSince($0) } ?? .infinity
        guard age > threshold else { return }
        let ageDesc = age.isFinite ? "\(Int(age))s" : "never loaded"
        browseLog.notice(
            "refreshIfStale: age=\(ageDesc) > threshold=\(Int(threshold))s — refreshing \(currentSection.title)")
        loadContent(refresh: true, source: "refreshIfStale")
    }

    /// Update whether history is enabled. If currently on the history section, reloads it.
    public func updateHistoryEnabled(_ enabled: Bool) {
        guard historyEnabled != enabled else { return }
        historyEnabled = enabled
        if currentSection.type == .history {
            loadContent(refresh: true, source: "updateHistoryEnabled")
        }
    }

    public func setSettingsProvider(_ settingsProvider: any BrowseSettingsProviding) {
        self.settingsProvider = settingsProvider
    }

    // MARK: - Auth

    /// Triggers a content reload when auth state changes.
    /// Sets the token on the API first so that the fetch always runs authenticated.
    public func updateAuthToken(_ token: String?) async {
        let wasAuthenticated = hasAuthToken
        hasAuthToken = token != nil
        await api.setAuthToken(token)
        if token != nil {
            // Signed in — reload everything
            loadContent(refresh: true, source: "updateAuthToken")
        } else if wasAuthenticated {
            // Signed out — reload auth-gated sections to show local content instead
            let authSections: Set<BrowseSection.SectionType> = [.subscriptions, .channels]
            if authSections.contains(currentSection.type) {
                loadContent(refresh: true, source: "updateAuthToken.signOut")
            }
        }
    }

    // MARK: - Private fetching

    private static var fetchTimeoutSeconds: TimeInterval {
        ProcessInfo.processInfo.arguments.contains("--uitesting-extended-fetch-timeout") ? 60 : 20
    }

    private func fetchSection(_ section: BrowseSection) async {
        let fetchStartedAt = performanceClock.now()
        isLoading = true
        defer { isLoading = false }
        browseLog.notice("Fetching section: \(section.title) (\(String(describing: section.type)))")
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { try await self.fetchSectionBody(section) }
                group.addTask {
                    try await Task.sleep(for: .seconds(Self.fetchTimeoutSeconds))
                    throw BrowseError.timeout
                }
                try await group.next()
                group.cancelAll()
            }
            if section.type == .home, !Task.isCancelled {
                let elapsed = performanceClock.elapsed(since: fetchStartedAt)
                performanceMetrics.recordTiming(.homeFirstContent, elapsed: elapsed)
                browseLog.notice("[perf] homeFirstContent=\(elapsed.millisecondsRounded) ms")
            }
        } catch {
            if !Task.isCancelled {
                let authSections: Set<BrowseSection.SectionType> = [.subscriptions, .history, .playlists, .channels]
                if let apiErr = error as? APIError,
                    case .httpError(let code) = apiErr,
                    (code == 401 || code == 403),
                    authSections.contains(section.type)
                {
                    isAuthRequired = true
                    browseLog.notice("Auth required for \(section.title) (HTTP \(code))")
                } else {
                    isAuthRequired = false
                    if case BrowseError.timeout = error {
                        browseLog.error("⏱ \(section.title) timed out after \(Int(Self.fetchTimeoutSeconds))s")
                    } else {
                        browseLog.error("❌ \(section.title) error: \(String(describing: error))")
                    }
                    self.error = error
                }
            }
        }
    }

    private func fetchSectionBody(_ section: BrowseSection) async throws {
        switch section.type {

        case .home:
            let rows = try await api.fetchHomeRows()
            if !Task.isCancelled {
                if rows.flatMap({ $0.videos }).isEmpty {
                    isAuthRequired = true
                    let popular = try await api.search(query: "popular")
                    var deduped = popular
                    deduped.videos = deduplicated(popular.videos)
                    videoGroups = [deduped]
                } else {
                    isAuthRequired = false
                    // Dedup within each row — YouTube can return the same video ID
                    // in multiple shelves of the initial home response.
                    var seen = Set<String>()
                    let dedupedRows = rows.map { row -> VideoGroup in
                        var copy = row
                        copy.videos = row.videos.filter { seen.insert($0.id).inserted }
                        return copy
                    }.filter { !$0.videos.isEmpty }
                    videoGroups = dedupedRows
                }
                // Signed out, Home shows a sign-in prompt over a "popular" search fallback;
                // the widget gets nothing (and clears) rather than those search results.
                onHomeLoaded?(isAuthRequired ? [] : videoGroups.flatMap(\.videos))
            }

        case .recommended:
            // UI-testing injection: bypass the network fetch when
            // `--uitesting-inject-recommended-ids=<id1,id2,...>` is present.
            // Allows Recommended chip tests to run on unauthenticated parallel
            // simulator clones without auth or visitor-session dependency.
            if let arg = ProcessInfo.processInfo.arguments.first(where: {
                $0.hasPrefix("--uitesting-inject-recommended-ids=")
            }) {
                let raw = String(arg.dropFirst("--uitesting-inject-recommended-ids=".count))
                let ids = raw.split(separator: ",").map(String.init).filter { !$0.isEmpty }
                guard !ids.isEmpty, !Task.isCancelled else { break }
                let videos = ids.map { Video(id: $0, title: $0, channelTitle: "Test Channel") }
                isAuthRequired = false
                recommendedUsesSearchFallback = false
                videoGroups = [VideoGroup(title: "Recommended", videos: videos)]
                break
            }
            let group = try await api.fetchHome()
            // Fetch Shorts in parallel: dedicated search + subs feed.
            // FEshorts browseId is deprecated (HTTP 400). The subs TV-browse
            // (tileRenderer, ustreamerConfig "GgIIBQ==") is the most reliable
            // source of many Shorts — mirrors HomeViewModel.homeShortsVideos.
            async let shortsFetch: VideoGroup? = try? api.fetchShorts()
            async let subsFetch: VideoGroup? = try? api.fetchSubscriptions()
            let (shortsGroup, subsGroup) = await (shortsFetch, subsFetch)
            if !Task.isCancelled {
                let searchShorts = shortsGroup?.videos ?? []
                let subsShorts = (subsGroup?.videos ?? []).filter { $0.isShort }
                let homeShorts = group.videos.filter { $0.isShort }
                var seen = Set<String>()
                recommendedShortsVideos = (searchShorts + subsShorts + homeShorts)
                    .filter { seen.insert($0.id).inserted }
                browseLog.notice(
                    "Recommended: \(recommendedShortsVideos.count) shorts (search=\(searchShorts.count) subs=\(subsShorts.count) home=\(homeShorts.count))"
                )
                if group.videos.isEmpty {
                    isAuthRequired = true
                    recommendedUsesSearchFallback = true
                    let popular = try await api.search(query: "popular")
                    browseLog.notice(
                        "Recommended: home feed empty, using search fallback (nextToken=\(popular.nextPageToken != nil))"
                    )
                    var deduped = popular
                    deduped.videos = deduplicated(popular.videos)
                    videoGroups = [deduped]
                } else {
                    isAuthRequired = false
                    recommendedUsesSearchFallback = false
                    var deduped = group
                    deduped.videos = deduplicated(group.videos)
                    videoGroups = [deduped]
                }
            }

        case .subscriptions:
            if hasAuthToken {
                let group = try await api.fetchSubscriptions()
                if !Task.isCancelled {
                    isAuthRequired = group.videos.isEmpty
                    mostRelevantVideos = group.videos.filter(\.isMostRelevant)
                    let initialLoad = group.videos.map {
                        "id=\($0.id),isMostRelevant=\($0.isMostRelevant),isShort=\($0.isShort)"
                    }
                    browseLog.debug("fetchSectionBody fetchSubscriptions initialLoad=\(initialLoad)")
                    let hideMostRelevantSection = settingsProvider?.hideMostRelevantSection ?? false
                    var deduped = group
                    deduped.videos =
                        hideMostRelevantSection
                        ? group.videos.filter { !$0.isMostRelevant }
                        : deduplicated(group.videos)
                    deduped.videos = deduped.videos.sorted {
                        ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast)
                    }
                    videoGroups = deduped.videos.isEmpty ? [] : [deduped]
                }
            } else {
                let videos = await LocalSubscriptionFeedService.shared.fetchFeed(api: api)
                if !Task.isCancelled {
                    isAuthRequired = false
                    let deduped = deduplicated(videos)
                        .sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
                    videoGroups = deduped.isEmpty ? [] : [VideoGroup(title: "Subscriptions", videos: deduped)]
                }
            }

        case .history:
            guard historyEnabled else {
                if !Task.isCancelled {
                    videoGroups = []
                    isAuthRequired = false
                }
                return
            }
            // #150: YouTube doesn't reliably credit watches to the account for device-code
            // sign-in, so the app keeps its own on-device history and shows it first, followed by whatever the account
            // history returns (best-effort — signed-out/failed fetches just yield local).
            let local = localHistory.videos
            let remote: VideoGroup? = try? await api.fetchHistory()
            if !Task.isCancelled {
                let localIds = Set(local.map(\.id))
                var group = remote ?? VideoGroup(title: "History", videos: [])
                group.videos = local + group.videos.filter { !localIds.contains($0.id) }
                isAuthRequired = group.videos.isEmpty
                videoGroups = group.videos.isEmpty ? [] : [group]
            }

        case .playlists:
            let playlists = try await api.fetchUserPlaylists()
            if !Task.isCancelled {
                isAuthRequired = playlists.isEmpty
                // Convert PlaylistInfo list into a VideoGroup of placeholder videos
                let videos = playlists.map { pl -> Video in
                    Video(
                        id: pl.id, title: pl.title, channelTitle: pl.videoCount.map { "\($0) videos" } ?? "",
                        thumbnailURL: pl.thumbnailURL, playlistId: pl.id)
                }
                videoGroups = videos.isEmpty ? [] : [VideoGroup(title: "Playlists", videos: videos)]
            }

        case .channels:
            if hasAuthToken {
                let channels = try await api.fetchSubscribedChannels()
                browseLog.notice("channels fetch complete: \(channels.count) channels, isCancelled=\(Task.isCancelled)")
                if !Task.isCancelled {
                    isAuthRequired = channels.isEmpty
                    subscribedChannels = channels
                    videoGroups = []
                    let chCount = subscribedChannels.count
                    let authReq = isAuthRequired
                    browseLog.notice("channels state set: subscribedChannels=\(chCount) isAuthRequired=\(authReq)")
                    // Background-enrich avatars — the guide/params approaches yield no thumbnails;
                    // fetch each channel's About tab concurrently to get the avatar URL.
                    if !channels.isEmpty {
                        enrichTask?.cancel()
                        enrichTask = Task { await self.enrichChannelAvatars() }
                    }
                }
            } else {
                let localChannels = await LocalSubscriptionStore.shared.allChannelsSortedBySubscriptionDate()
                browseLog.notice(
                    "channels (local): \(localChannels.count) followed channels sorted by subscription date, isCancelled=\(Task.isCancelled)"
                )
                if !Task.isCancelled {
                    isAuthRequired = false
                    subscribedChannels = localChannels.map { $0.toChannel() }
                    videoGroups = []
                }
            }

        case .shorts:
            let group = try await api.fetchShorts()
            if !Task.isCancelled { videoGroups = group.videos.isEmpty ? [] : [group] }

        case .music:
            let group = try await api.fetchMusic()
            if !Task.isCancelled { videoGroups = [group] }

        case .gaming:
            let group = try await api.fetchGaming()
            if !Task.isCancelled { videoGroups = [group] }

        case .news:
            let group = try await api.fetchNews()
            if !Task.isCancelled { videoGroups = [group] }

        case .live:
            let group = try await api.fetchLive()
            if !Task.isCancelled { videoGroups = [group] }

        case .sports:
            let group = try await api.fetchSports()
            if !Task.isCancelled { videoGroups = [group] }

        case .watchLater:
            // #125: direct "Watch Later" home tab, easier access than Library > Playlists >
            // Watch Later. Stamps playlistId = "WL" on each video (parsePlaylistVideoRenderer
            // doesn't set it) so VideoCardView's Remove/Move-to-Playlist actions work here too
            // (VideoCardView falls back to video.playlistId when its explicit currentPlaylistId
            // parameter isn't passed — this section renders through the generic BrowseView
            // grid, which doesn't thread section context per-card).
            if !hasAuthToken {
                if !Task.isCancelled {
                    isAuthRequired = true
                    videoGroups = []
                }
            } else {
                var group = try await api.fetchPlaylistVideos(playlistId: "WL", continuationToken: nil)
                // #157: a video just added via this app can be momentarily missing here —
                // YouTube's own playlist index doesn't always reflect an add immediately, so even
                // an explicit pull-to-refresh right after saving can race it. One short delayed
                // re-fetch covers that window. Only *recent* saves count: the persisted membership
                // set is never pruned and only this first page is compared, so using it would add
                // a delay + second fetch to every load for anyone with an old or deep entry.
                let justSaved = watchLaterMembership.recentlySaved(within: 120)
                let fetchedIds = Set(group.videos.map(\.id))
                if !justSaved.isEmpty, !justSaved.isSubset(of: fetchedIds), !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    if !Task.isCancelled {
                        group = try await api.fetchPlaylistVideos(playlistId: "WL", continuationToken: nil)
                    }
                }
                if !Task.isCancelled {
                    isAuthRequired = false
                    var stamped = group
                    stamped.videos = group.videos.map { video -> Video in
                        var video = video
                        video.playlistId = "WL"
                        return video
                    }
                    // Saves YouTube still hasn't indexed after the retry are shown on top from
                    // what this app saved, so they don't seem lost until a later refresh.
                    let present = Set(stamped.videos.map(\.id))
                    let missing = watchLaterMembership.recentlySavedVideos(within: 15 * 60)
                        .filter { !present.contains($0.id) }
                    stamped.videos.insert(contentsOf: missing, at: 0)
                    videoGroups = stamped.videos.isEmpty ? [] : [stamped]
                }
            }

        case .settings:
            break
        }
        if !Task.isCancelled {
            applyHiddenFilter()
            rebuildDisplayVideos()
            loadedAt = Date()
        }
    }

    /// Removes videos hidden via feed feedback ("Not interested"/"Don't like")
    /// from loaded groups so they stay hidden across refreshes and chip switches,
    /// and — for focus-filtered sections (Home/Recommended/Subscriptions) —
    /// videos the persisted feed focus mode hides. Focus filtering is applied
    /// alongside hidden filtering at this same point (after the initial load
    /// and after every pagination merge), never instead of it.
    private func applyHiddenFilter() {
        let settings = focusSettingsProvider()
        let mode = settings.feedFocusMode
        let applyFocus = mode != .all && Self.focusFilteredSectionTypes.contains(currentSection.type)
        guard applyFocus || !hiddenVideoStore.videoIDs.isEmpty else { return }
        for index in videoGroups.indices {
            var videos = hiddenVideoStore.filter(videoGroups[index].videos)
            if applyFocus {
                videos = mode.filter(videos, watchedThreshold: settings.hideWatchedThreshold)
            }
            videoGroups[index].videos = videos
        }
        // Drop groups emptied by filtering, but preserve pagination: a removed
        // group's continuation token is transferred to the last surviving
        // group when that group has no token of its own, so `loadMoreIfNeeded`
        // (which keys off `videoGroups.last?.nextPageToken`) keeps working
        // after a page that filtered down to nothing.
        var preservedToken: String?
        videoGroups.removeAll { group in
            guard group.videos.isEmpty else { return false }
            if let token = group.nextPageToken { preservedToken = token }
            return true
        }
        if let preservedToken, let lastIndex = videoGroups.indices.last,
            videoGroups[lastIndex].nextPageToken == nil
        {
            videoGroups[lastIndex].nextPageToken = preservedToken
        }
        // These shelves only exist within focus-filtered sections
        // (Recommended Shorts / Subscriptions most-relevant), so focus
        // filtering them whenever a mode is active is correct regardless
        // of which section is current when this runs.
        recommendedShortsVideos = mode.filter(
            hiddenVideoStore.filter(recommendedShortsVideos),
            watchedThreshold: settings.hideWatchedThreshold)
        mostRelevantVideos = mode.filter(
            hiddenVideoStore.filter(mostRelevantVideos),
            watchedThreshold: settings.hideWatchedThreshold)
    }

    private func fetchNextPage(for section: BrowseSection, autoChainDepth: Int = 0) async {
        guard let token = videoGroups.last?.nextPageToken else {
            browseLog.notice("fetchNextPage: no token for section=\(section.title) — skipping")
            return
        }
        browseLog.notice("fetchNextPage start: section=\(section.title) token=\(token.prefix(20))…")
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            switch section.type {
            case .home:
                let newRows = try await retryWithBackoff(label: "BrowseVM[\(section.title)]") {
                    try await api.fetchHomeRows(continuationToken: token)
                }
                if Task.isCancelled {
                    browseLog.notice("fetchNextPage cancelled: section=\(section.title)")
                } else {
                    // Deduplicate new rows against all videos already in the feed.
                    // YouTube continuation responses occasionally re-include videos
                    // from earlier pages, causing blank cells in the grid.
                    let existingIds = Set(videoGroups.flatMap(\.videos).map(\.id))
                    var seenInPage = existingIds
                    let filteredRows = newRows.map { row -> VideoGroup in
                        var copy = row
                        copy.videos = row.videos.filter { seenInPage.insert($0.id).inserted }
                        return copy
                    }.filter { !$0.videos.isEmpty }
                    let count = filteredRows.flatMap(\.videos).count
                    browseLog.notice(
                        "fetchNextPage success: section=\(section.title) newVideos=\(count) nextToken=\(newRows.last?.nextPageToken != nil)"
                    )
                    videoGroups.append(contentsOf: filteredRows)
                }
            case .recommended:
                if recommendedUsesSearchFallback {
                    browseLog.notice("fetchNextPage: Recommended using search fallback path")
                    let group = try await retryWithBackoff(label: "BrowseVM[\(section.title)]") {
                        try await api.search(query: "popular", continuationToken: token, filter: .default)
                    }
                    if Task.isCancelled {
                        browseLog.notice("fetchNextPage cancelled: section=\(section.title)")
                    } else {
                        browseLog.notice(
                            "fetchNextPage success (search fallback): section=\(section.title) newVideos=\(group.videos.count) nextToken=\(group.nextPageToken != nil)"
                        )
                        mergeIntoFirstGroup(group)
                    }
                } else {
                    let group = try await retryWithBackoff(label: "BrowseVM[\(section.title)]") {
                        try await api.fetchHome(continuationToken: token)
                    }
                    if Task.isCancelled {
                        browseLog.notice("fetchNextPage cancelled: section=\(section.title)")
                    } else {
                        browseLog.notice(
                            "fetchNextPage success: section=\(section.title) newVideos=\(group.videos.count) nextToken=\(group.nextPageToken != nil)"
                        )
                        mergeIntoFirstGroup(group)
                    }
                }
            case .subscriptions:
                let group = try await retryWithBackoff(label: "BrowseVM[\(section.title)]") {
                    try await api.fetchSubscriptions(continuationToken: token)
                }
                if Task.isCancelled {
                    browseLog.notice("fetchNextPage cancelled: section=\(section.title)")
                } else {
                    let subs = group.videos.map {
                        "id=\($0.id),isMostRelevant=\($0.isMostRelevant),isShort=\($0.isShort)"
                    }
                    browseLog.notice(
                        "fetchNextPage success: section=\(section.title) newVideos=\(subs) nextToken=\(group.nextPageToken != nil)"
                    )
                    // Append new videos at the bottom without re-sorting. Re-sorting the
                    // already-rendered feed after every page reorders visible rows mid-scroll,
                    // which is jarring. The initial load (loadContent) sorts once before
                    // anything is on screen; subsequent pages are simply appended in the
                    // order the API returns them.
                    if videoGroups.isEmpty {
                        videoGroups.append(group)
                    } else {
                        // Use a growing set so duplicate IDs within group.videos itself
                        // (same video appearing twice in one page) are also caught.
                        let firstGroupIDs = Set(videoGroups[0].videos.map(\.id))
                        let mostRelevantIDs = Set(mostRelevantVideos.map(\.id))
                        // When hideMostRelevantSection is enabled, allow the insertion of most relevant videos
                        // when retrieved from pagination requests to preserver order, otherwise dedup as normal
                        // since they might already have been fetched in the in first page load in the most relevant shelf
                        var seenIds =
                            (settingsProvider?.hideMostRelevantSection ?? false)
                            ? firstGroupIDs.subtracting(mostRelevantIDs)
                            : firstGroupIDs
                        let newVideos = group.videos.filter { seenIds.insert($0.id).inserted }
                        videoGroups[0].videos.append(contentsOf: newVideos)
                        videoGroups[0].nextPageToken = group.nextPageToken
                    }
                }
            case .history:
                let group = try await retryWithBackoff(label: "BrowseVM[\(section.title)]") {
                    try await api.fetchHistory(continuationToken: token)
                }
                if Task.isCancelled {
                    browseLog.notice("fetchNextPage cancelled: section=\(section.title)")
                } else {
                    browseLog.notice(
                        "fetchNextPage success: section=\(section.title) newVideos=\(group.videos.count) nextToken=\(group.nextPageToken != nil)"
                    )
                    mergeIntoFirstGroup(group)
                    // Auto-chain: when every video on this page is a Short, the view's
                    // .onAppear sentinel won't re-fire (the visible filtered list doesn't
                    // grow). Immediately fetch the next page so history keeps loading.
                    if autoChainDepth < 5,
                        group.videos.allSatisfy(\.isShort),
                        group.nextPageToken != nil
                    {
                        browseLog.notice(
                            "fetchNextPage auto-chain (all-Shorts page): section=\(section.title) depth=\(autoChainDepth)"
                        )
                        await fetchNextPage(for: section, autoChainDepth: autoChainDepth + 1)
                    }
                }
            case .channels:
                break  // channel list doesn't paginate via videoGroups
            case .shorts:
                let group = try await retryWithBackoff(label: "BrowseVM[\(section.title)]") {
                    try await api.fetchShortsMore(continuationToken: token)
                }
                if Task.isCancelled {
                    browseLog.notice("fetchNextPage cancelled: section=\(section.title)")
                } else {
                    let before = videoGroups.first?.videos.count ?? 0
                    mergeIntoFirstGroup(group)
                    let after = videoGroups.first?.videos.count ?? 0
                    let added = after - before
                    browseLog.notice(
                        "fetchNextPage success: section=\(section.title) newVideos=\(added) nextToken=\(group.nextPageToken != nil)"
                    )
                    if added == 0 {
                        consecutiveEmptyShortPages += 1
                        browseLog.notice("fetchNextPage: Shorts empty page #\(consecutiveEmptyShortPages)")
                        if consecutiveEmptyShortPages >= 3 {
                            // API is cycling through already-seen or empty results.
                            // Clear the token so the scroll-trigger sentinel stops looping.
                            browseLog.notice(
                                "fetchNextPage: clearing Shorts token after \(consecutiveEmptyShortPages) consecutive empty pages"
                            )
                            videoGroups[0].nextPageToken = nil
                            consecutiveEmptyShortPages = 0
                        }
                    } else {
                        consecutiveEmptyShortPages = 0
                    }
                }
            case .music:
                let group = try await retryWithBackoff(label: "BrowseVM[\(section.title)]") {
                    try await api.fetchMusic()
                }
                if Task.isCancelled {
                    browseLog.notice("fetchNextPage cancelled: section=\(section.title)")
                } else {
                    browseLog.notice(
                        "fetchNextPage success: section=\(section.title) newVideos=\(group.videos.count) nextToken=\(group.nextPageToken != nil)"
                    )
                    mergeIntoFirstGroup(group)
                }
            case .gaming:
                let group = try await retryWithBackoff(label: "BrowseVM[\(section.title)]") {
                    try await api.fetchGaming()
                }
                if Task.isCancelled {
                    browseLog.notice("fetchNextPage cancelled: section=\(section.title)")
                } else {
                    browseLog.notice(
                        "fetchNextPage success: section=\(section.title) newVideos=\(group.videos.count) nextToken=\(group.nextPageToken != nil)"
                    )
                    mergeIntoFirstGroup(group)
                }
            case .news:
                let group = try await retryWithBackoff(label: "BrowseVM[\(section.title)]") {
                    try await api.fetchNews()
                }
                if Task.isCancelled {
                    browseLog.notice("fetchNextPage cancelled: section=\(section.title)")
                } else {
                    browseLog.notice(
                        "fetchNextPage success: section=\(section.title) newVideos=\(group.videos.count) nextToken=\(group.nextPageToken != nil)"
                    )
                    mergeIntoFirstGroup(group)
                }
            case .live:
                let group = try await retryWithBackoff(label: "BrowseVM[\(section.title)]") {
                    try await api.fetchLive()
                }
                if Task.isCancelled {
                    browseLog.notice("fetchNextPage cancelled: section=\(section.title)")
                } else {
                    browseLog.notice(
                        "fetchNextPage success: section=\(section.title) newVideos=\(group.videos.count) nextToken=\(group.nextPageToken != nil)"
                    )
                    mergeIntoFirstGroup(group)
                }
            case .sports:
                let group = try await retryWithBackoff(label: "BrowseVM[\(section.title)]") {
                    try await api.fetchSports()
                }
                if Task.isCancelled {
                    browseLog.notice("fetchNextPage cancelled: section=\(section.title)")
                } else {
                    browseLog.notice(
                        "fetchNextPage success: section=\(section.title) newVideos=\(group.videos.count) nextToken=\(group.nextPageToken != nil)"
                    )
                    mergeIntoFirstGroup(group)
                }
            case .watchLater:
                let group = try await retryWithBackoff(label: "BrowseVM[\(section.title)]") {
                    try await api.fetchPlaylistVideos(playlistId: "WL", continuationToken: token)
                }
                if Task.isCancelled {
                    browseLog.notice("fetchNextPage cancelled: section=\(section.title)")
                } else {
                    var stamped = group
                    stamped.videos = group.videos.map { video -> Video in
                        var copy = video
                        copy.playlistId = "WL"
                        return copy
                    }
                    browseLog.notice(
                        "fetchNextPage success: section=\(section.title) newVideos=\(stamped.videos.count) nextToken=\(group.nextPageToken != nil)"
                    )
                    mergeIntoFirstGroup(stamped)
                }
            default:
                break
            }
        } catch {
            if !Task.isCancelled {
                browseLog.error("fetchNextPage failed: section=\(section.title) error=\(String(describing: error))")
                self.error = error
            }
        }
        if !Task.isCancelled {
            applyHiddenFilter()
            rebuildDisplayVideos()
        }
    }

    /// Appends `group.videos` into `videoGroups[0]` and updates its pagination token.
    /// Falls back to inserting `group` as a new group if none exist yet.
    private func mergeIntoFirstGroup(_ group: VideoGroup) {
        if videoGroups.isEmpty {
            videoGroups.append(group)
        } else {
            // Use a growing set so duplicate IDs within group.videos itself
            // (same video appearing twice in one page) are also caught.
            var seenIds = Set(videoGroups[0].videos.map(\.id))
            let newVideos = group.videos.filter { seenIds.insert($0.id).inserted }
            videoGroups[0].videos.append(contentsOf: newVideos)
            videoGroups[0].nextPageToken = group.nextPageToken
        }
    }

    /// Returns `videos` with duplicate IDs removed, preserving first-occurrence order.
    private func deduplicated(_ videos: [Video]) -> [Video] {
        var seen = Set<String>()
        return videos.filter { seen.insert($0.id).inserted }
    }

    // MARK: - Channel avatar enrichment

    /// Concurrently fetches the avatar thumbnail URL for each subscribed channel and
    /// patches it into `subscribedChannels` as results arrive.
    ///
    /// The TV subscription feed only returns video tiles (no channel avatars), so we
    /// fetch each channel's About tab to get the avatar URL. Requests are fired
    /// concurrently. The task is cancelled automatically when the user leaves the
    /// Channels section (enrichTask?.cancel() in loadContent).
    private func enrichChannelAvatars() async {
        let snapshot = subscribedChannels
        guard !snapshot.isEmpty else { return }
        let missing = snapshot.filter { $0.thumbnailURL == nil }
        guard !missing.isEmpty else { return }
        browseLog.notice("enrichChannelAvatars: fetching avatars for \(missing.count) channels")

        let apiRef = api
        let indexByID: [String: Int] = Dictionary(
            uniqueKeysWithValues: snapshot.enumerated().map { ($1.id, $0) }
        )

        await withTaskGroup(of: (String, URL?).self) { group in
            for channel in missing {
                guard !Task.isCancelled else { break }
                let channelId = channel.id
                group.addTask {
                    let url = try? await apiRef.fetchChannelThumbnailURL(channelId: channelId)
                    return (channelId, url)
                }
            }
            for await (channelId, thumbURL) in group {
                guard !Task.isCancelled else { break }
                guard let thumbURL,
                    let idx = indexByID[channelId],
                    idx < self.subscribedChannels.count
                else { continue }
                self.subscribedChannels[idx].thumbnailURL = thumbURL
            }
        }

        let finalCount = self.subscribedChannels.filter { $0.thumbnailURL != nil }.count
        let total = self.subscribedChannels.count
        browseLog.notice("enrichChannelAvatars done: \(finalCount)/\(total) have avatars")
    }
}
