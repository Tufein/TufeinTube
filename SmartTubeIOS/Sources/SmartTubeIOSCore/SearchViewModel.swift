import Foundation
import Observation
import os

private let searchLog = Logger(subsystem: appSubsystem, category: "SearchViewModel")

// MARK: - SearchViewModel
//
// Mirrors the Android `SearchPresenter`.

@MainActor
@Observable
public final class SearchViewModel {

    public var query: String = ""
    public var filter: SearchFilter {
        didSet {
            guard filter != oldValue else { return }
            filterStore.save(filter)
        }
    }
    public private(set) var results: [Video] = []
    public private(set) var channels: [Channel] = []
    public private(set) var playlists: [PlaylistInfo] = []
    public private(set) var didYouMean: String?
    public private(set) var suggestions: [String] = []
    public private(set) var history: [SearchHistoryEntry] = []
    public private(set) var isLoading: Bool = false
    public var error: Error?

    private let api: any InnerTubeAPIProtocol
    private let historyStore: SearchHistoryStore
    private let filterStore: SearchFilterStore
    private var nextPageToken: String?
    var searchTask: Task<Void, Never>?
    private var suggestTask: Task<Void, Never>?
    private var hideObserverTasks: [Task<Void, Never>] = []

    private static let recommendedTerms: [String] = [
        "trending videos", "music 2025", "cooking recipes", "travel vlog",
        "programming tutorial", "workout", "movie trailer", "lofi hip hop",
        "documentary", "gaming highlights",
    ]

    /// History entries that match the current query (case-insensitive). Returns
    /// the full history when the query is empty.
    public var filteredHistory: [SearchHistoryEntry] {
        guard !query.isEmpty else { return history }
        return history.filter { $0.query.localizedCaseInsensitiveContains(query) }
    }

    public init(
        api: any InnerTubeAPIProtocol = InnerTubeAPI(),
        historyStore: SearchHistoryStore = .shared,
        filterStore: SearchFilterStore = .shared
    ) {
        self.api = api
        self.historyStore = historyStore
        self.filterStore = filterStore
        self.filter = filterStore.load()
        suggestions = Self.recommendedTerms
        Task { loadHistory() }
        observeFeedHideNotifications()
    }

    /// Whether another page is available for the current search.
    public var hasMore: Bool { nextPageToken != nil }

    /// Awaits the currently scheduled search task. Intended for tests so they can
    /// avoid timing sleeps while the Task-based public API stays unchanged.
    func waitForSearch() async {
        await searchTask?.value
    }

    /// Call from `.task(id: query)` in the view to debounce live suggestions.
    /// When `q` is empty, restores the recommended terms immediately.
    public func updateSuggestions(for queryText: String) async {
        searchLog.debug("updateSuggestions q='\(queryText, privacy: .public)'")
        if queryText.isEmpty {
            searchLog.debug("Empty query — restoring recommended terms")
            suggestions = Self.recommendedTerms
            return
        }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else {
            searchLog.debug("Suggestions task cancelled before fetch")
            return
        }
        fetchSuggestions(for: queryText)
    }

    /// Runs a search for the current query. The query is recorded in search
    /// history unless `recordInHistory` is `false` — the search UI passes
    /// `false` in Incognito mode so incognito queries are never persisted.
    public func search(recordInHistory: Bool = true) {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        startSearch(query: trimmed)
        if recordInHistory { recordSearch(trimmed) }
    }

    /// Clears any previous error and re-runs the current query from the first page.
    /// Used by the shared error state's Retry action.
    public func retry() {
        error = nil
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        startSearch(query: trimmed)
    }

    /// Runs a fresh search for `trimmed`, clearing the previous page synchronously.
    private func startSearch(query trimmed: String) {
        results = []
        channels = []
        playlists = []
        didYouMean = nil
        error = nil
        nextPageToken = nil
        searchTask?.cancel()
        searchTask = Task { await performSearch(query: trimmed, filter: filter) }
    }

    // MARK: - History management

    /// Loads history from the store into the published `history` property.
    public func loadHistory() {
        history = historyStore.all
    }

    /// Saves `query` to history and refreshes the in-memory list.
    private func recordSearch(_ query: String) {
        historyStore.record(query)
        history = historyStore.all
    }

    /// Removes a single entry from history.
    public func removeHistoryEntry(_ query: String) {
        historyStore.remove(query)
        history = historyStore.all
    }

    /// Clears all history entries.
    public func clearHistory() {
        historyStore.clear()
        history = historyStore.all
    }

    /// Apply a new filter and re-run the current search immediately.
    public func applyFilter(_ newFilter: SearchFilter) {
        filter = newFilter
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        startSearch(query: trimmed)
    }

    /// Applies the did-you-mean correction: replaces the query, runs the
    /// suggested search and records it in history (unless `recordInHistory`
    /// is `false`, e.g. in Incognito mode).
    public func applyDidYouMean(recordInHistory: Bool = true) {
        guard let suggestion = didYouMean?.trimmingCharacters(in: .whitespacesAndNewlines),
            !suggestion.isEmpty
        else { return }
        query = suggestion
        startSearch(query: suggestion)
        if recordInHistory { recordSearch(suggestion) }
    }

    public func loadMore() {
        guard let token = nextPageToken, !isLoading else { return }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        searchTask = Task {
            await performSearch(query: trimmed, continuationToken: token, filter: filter)
        }
    }

    private func performSearch(
        query: String, continuationToken: String? = nil, filter: SearchFilter = .default
    ) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await retryWithBackoff(label: "SearchVM") {
                try await api.searchAll(query: query, continuationToken: continuationToken, filter: filter)
            }
            guard !Task.isCancelled else { return }
            if continuationToken == nil {
                results = page.videos
                channels = page.channels
                playlists = page.playlists
                didYouMean = page.didYouMean
            } else {
                results.append(contentsOf: page.videos)
                channels.append(contentsOf: page.channels)
                playlists.append(contentsOf: page.playlists)
                if let correction = page.didYouMean, !correction.isEmpty {
                    didYouMean = correction
                }
            }
            nextPageToken = page.nextPageToken
            self.error = nil
        } catch {
            if !Task.isCancelled { self.error = error }
        }
    }

    private func fetchSuggestions(for query: String) {
        searchLog.debug("fetchSuggestions spawning task for q='\(query, privacy: .public)'")
        suggestTask?.cancel()
        suggestTask = Task {
            do {
                let fetched = try await api.fetchSearchSuggestions(query: query)
                guard !Task.isCancelled else {
                    searchLog.debug("Suggestions task cancelled after fetch")
                    return
                }
                let result = fetched.isEmpty ? Self.recommendedTerms : fetched
                searchLog.debug("Setting \(result.count, privacy: .public) suggestions")
                suggestions = result
            } catch {
                searchLog.error("fetchSearchSuggestions threw: \(error.localizedDescription, privacy: .public)")
                if !Task.isCancelled { suggestions = Self.recommendedTerms }
            }
        }
    }

    // MARK: - Feed hide handling

    private func observeFeedHideNotifications() {
        hideObserverTasks.append(
            Task { [weak self] in
                for await videoId in NotificationCenter.default.sendableNotifications(
                    named: .hideVideoFromFeed,
                    payload: { $0.userInfo?["videoId"] as? String }
                ) {
                    guard let self, let videoId else { continue }
                    self.results.removeAll { $0.id == videoId }
                }
            })
        hideObserverTasks.append(
            Task { [weak self] in
                for await channelId in NotificationCenter.default.sendableNotifications(
                    named: .hideChannelFromFeed,
                    payload: { $0.userInfo?["channelId"] as? String }
                ) {
                    guard let self, let channelId else { continue }
                    self.results.removeAll { $0.channelId == channelId }
                    self.channels.removeAll { $0.id == channelId }
                }
            })
    }
}

// MARK: - ChannelViewModel

@MainActor
@Observable
public final class ChannelViewModel {

    public private(set) var channel: Channel?
    /// The channel's Videos tab, newest first. This is the only list that pages.
    public private(set) var videos: [Video] = []
    /// Shorts from the channel's Home tab plus the dedicated Shorts tab once loaded.
    public private(set) var shorts: [Video] = []
    /// The channel's Live tab (live now + past streams).
    public private(set) var liveVideos: [Video] = []
    /// The channel's Playlists tab.
    public private(set) var playlists: [PlaylistInfo] = []
    public private(set) var isLoading: Bool = false
    public private(set) var isLoadingShortsTab: Bool = false
    public private(set) var isLoadingLive: Bool = false
    public private(set) var isLoadingPlaylists: Bool = false
    public private(set) var isLoadingMorePlaylists: Bool = false
    public private(set) var hasLoadedShortsTab: Bool = false
    public private(set) var hasLoadedLive: Bool = false
    public private(set) var hasLoadedPlaylists: Bool = false
    /// True when the latest Shorts/Live/Playlists tab fetch failed with no
    /// loaded content to show, so the view can surface an explicit retry state.
    public private(set) var shortsLoadFailed: Bool = false
    public private(set) var liveLoadFailed: Bool = false
    public private(set) var playlistsLoadFailed: Bool = false
    public private(set) var playlistsLoadMoreFailed: Bool = false
    public var error: Error?

    private let api: any InnerTubeAPIProtocol
    private var nextPageToken: String?
    private var playlistsNextPageToken: String?
    private var hideObserverTasks: [Task<Void, Never>] = []

    public var hasMorePlaylists: Bool { playlistsNextPageToken != nil }

    public init(api: any InnerTubeAPIProtocol = InnerTubeAPI()) {
        self.api = api
        observeFeedHideNotifications()
    }

    public func load(channelId: String) {
        Task { await loadAsync(channelId: channelId) }
    }

    func loadAsync(channelId: String) async {
        isLoading = true
        error = nil
        hasLoadedShortsTab = false
        hasLoadedLive = false
        hasLoadedPlaylists = false
        shortsLoadFailed = false
        liveLoadFailed = false
        playlistsLoadFailed = false
        playlistsLoadMoreFailed = false
        playlistsNextPageToken = nil
        liveVideos = []
        playlists = []
        defer { isLoading = false }
        do {
            let (ch, home) = try await api.fetchChannel(channelId: channelId)
            channel = ch
            // The Home tab's continuation tokens are per shelf and return no videos, so paging
            // them stopped the list after the first page (#138). Page the Videos tab instead,
            // and keep Home for the header and the Shorts shelf.
            let grid = try? await retryWithBackoff(label: "ChannelVM") {
                try await api.fetchChannelVideos(channelId: ch.id, continuationToken: nil)
            }
            if let grid, !grid.videos.isEmpty {
                videos = grid.videos
                nextPageToken = grid.nextPageToken
            } else {
                // No Videos tab (or the request failed): show what Home has, as before.
                videos = home.videos
                nextPageToken = home.nextPageToken
            }
            var seen = Set<String>()
            shorts = (home.videos + videos).filter { $0.isShort && seen.insert($0.id).inserted }
        } catch {
            self.error = error
        }
    }

    // MARK: - Channel tabs

    /// Loads the dedicated Shorts tab and merges it with Home-tab Shorts (deduplicated).
    public func loadShortsTabIfNeeded(force: Bool = false) {
        guard let id = channel?.id, !isLoadingShortsTab, force || !hasLoadedShortsTab else { return }
        isLoadingShortsTab = true
        shortsLoadFailed = false
        Task {
            defer { isLoadingShortsTab = false }
            do {
                let group = try await api.fetchChannelShorts(channelId: id, continuationToken: nil)
                var seen = Set(shorts.map(\.id))
                shorts.append(contentsOf: group.videos.filter { seen.insert($0.id).inserted })
                hasLoadedShortsTab = true
                shortsLoadFailed = false
            } catch {
                // Keep any Home-tab Shorts; the tab shows an error/retry state.
                shortsLoadFailed = true
            }
        }
    }

    /// Loads the Live tab (live now + past streams). Retries are allowed while
    /// `hasLoadedLive` is false.
    public func loadLiveTabIfNeeded(force: Bool = false) {
        guard let id = channel?.id, !isLoadingLive, force || !hasLoadedLive else { return }
        isLoadingLive = true
        liveLoadFailed = false
        Task {
            defer { isLoadingLive = false }
            do {
                let group = try await retryWithBackoff(label: "ChannelVM.live") {
                    try await api.fetchChannelLive(channelId: id, continuationToken: nil)
                }
                liveVideos = group.videos
                hasLoadedLive = true
                liveLoadFailed = false
            } catch {
                // Leave hasLoadedLive false so the tab can retry and surface the error state.
                liveLoadFailed = true
            }
        }
    }

    /// Loads the Playlists tab.
    public func loadPlaylistsTabIfNeeded(force: Bool = false) {
        guard let id = channel?.id, !isLoadingPlaylists, force || !hasLoadedPlaylists else { return }
        isLoadingPlaylists = true
        playlistsLoadFailed = false
        playlistsLoadMoreFailed = false
        Task {
            defer { isLoadingPlaylists = false }
            do {
                let result = try await retryWithBackoff(label: "ChannelVM.playlists") {
                    try await api.fetchChannelPlaylists(channelId: id, continuationToken: nil)
                }
                playlists = result.playlists
                playlistsNextPageToken = result.nextPageToken
                hasLoadedPlaylists = true
                playlistsLoadFailed = false
            } catch {
                // Leave hasLoadedPlaylists false so the tab can retry and surface the error state.
                playlistsLoadFailed = true
            }
        }
    }

    /// Loads the next page of the Playlists tab when YouTube returned a continuation token.
    public func loadMorePlaylists() {
        Task { await loadMorePlaylistsAsync() }
    }

    func loadMorePlaylistsAsync() async {
        guard let id = channel?.id, let token = playlistsNextPageToken, !isLoadingMorePlaylists,
            !isLoadingPlaylists
        else { return }
        isLoadingMorePlaylists = true
        playlistsLoadMoreFailed = false
        defer { isLoadingMorePlaylists = false }
        do {
            let result = try await retryWithBackoff(label: "ChannelVM.playlistsMore") {
                try await api.fetchChannelPlaylists(channelId: id, continuationToken: token)
            }
            var seen = Set(playlists.map(\.id))
            playlists.append(contentsOf: result.playlists.filter { seen.insert($0.id).inserted })
            playlistsNextPageToken = result.nextPageToken
            playlistsLoadMoreFailed = false
        } catch {
            // Keep loaded playlists + token so the user can retry.
            playlistsLoadMoreFailed = true
        }
    }

    public func loadMore() {
        Task { await loadMoreAsync() }
    }

    func loadMoreAsync() async {
        guard let id = channel?.id, let token = nextPageToken, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let group = try await retryWithBackoff(label: "ChannelVM") {
                try await api.fetchChannelVideos(channelId: id, continuationToken: token)
            }
            videos.append(contentsOf: group.videos)
            nextPageToken = group.nextPageToken
        } catch {
            self.error = error
        }
    }

    // MARK: - Feed hide handling

    private func observeFeedHideNotifications() {
        hideObserverTasks.append(
            Task { [weak self] in
                for await videoId in NotificationCenter.default.sendableNotifications(
                    named: .hideVideoFromFeed,
                    payload: { $0.userInfo?["videoId"] as? String }
                ) {
                    guard let self, let videoId else { continue }
                    self.videos.removeAll { $0.id == videoId }
                    self.shorts.removeAll { $0.id == videoId }
                    self.liveVideos.removeAll { $0.id == videoId }
                }
            })
        hideObserverTasks.append(
            Task { [weak self] in
                for await channelId in NotificationCenter.default.sendableNotifications(
                    named: .hideChannelFromFeed,
                    payload: { $0.userInfo?["channelId"] as? String }
                ) {
                    guard let self, let channelId else { continue }
                    self.videos.removeAll { $0.channelId == channelId }
                    self.shorts.removeAll { $0.channelId == channelId }
                    self.liveVideos.removeAll { $0.channelId == channelId }
                }
            })
    }
}
