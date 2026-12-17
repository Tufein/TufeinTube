import Foundation
import SmartTubeIOSCore

// MARK: - RSSFeedsViewModel

/// Fetches and merges videos from all active RSS feed subscriptions.
/// Deduplicates by video ID and sorts newest-first.

@MainActor
@Observable
public final class RSSFeedsViewModel {

    // MARK: - State

    public private(set) var videos: [Video] = []
    public private(set) var isLoading = false
    public var error: Error?

    // MARK: - Dependencies

    private let feedStore: RSSFeedStore
    private let session: URLSession

    // MARK: - Init

    public init(feedStore: RSSFeedStore = .shared, session: URLSession = .shared) {
        self.feedStore = feedStore
        self.session = session
    }

    // MARK: - Load

    public func load() {
        isLoading = true
        Task { [weak self] in
            await self?.loadAsync()
        }
    }

    /// Performs one complete load. Exposed internally so tests can await
    /// completion without fixed sleeps.
    func loadAsync() async {
        isLoading = true
        defer { isLoading = false }
        await fetchAll()
    }

    private struct FeedFetchOutcome: Sendable {
        let videos: [Video]
        let errorMessage: String?
    }

    private func fetchAll() async {
        let activeFeeds = await feedStore.allFeeds().filter { $0.isActive }
        guard !activeFeeds.isEmpty else {
            videos = []
            error = nil
            return
        }

        let sessionCopy = session
        var allVideos: [Video] = []
        var failureMessages: [String] = []

        await withTaskGroup(of: FeedFetchOutcome.self) { group in
            for feed in activeFeeds {
                let feedURL = feed.feedURL
                let channelId = RSSFeedInfo.channelId(from: feedURL) ?? "unknown"
                group.addTask {
                    do {
                        let (data, response) = try await sessionCopy.data(from: feedURL)
                        guard let http = response as? HTTPURLResponse,
                            (200..<300).contains(http.statusCode)
                        else {
                            return FeedFetchOutcome(
                                videos: [],
                                errorMessage: String(localized: "RSS feed returned an error.", bundle: .module)
                            )
                        }
                        return FeedFetchOutcome(
                            videos: parseYouTubeRSS(data, channelId: channelId).videos,
                            errorMessage: nil
                        )
                    } catch {
                        return FeedFetchOutcome(videos: [], errorMessage: error.localizedDescription)
                    }
                }
            }
            for await outcome in group {
                allVideos.append(contentsOf: outcome.videos)
                if let message = outcome.errorMessage {
                    failureMessages.append(message)
                }
            }
        }

        var seen = Set<String>()
        videos =
            allVideos
            .sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
            .filter { seen.insert($0.id).inserted }

        if videos.isEmpty, let firstMessage = failureMessages.first {
            error = RSSFeedLoadError(message: firstMessage)
        } else {
            error = nil
        }
    }

    public func removeFeed(id: UUID) {
        Task {
            await feedStore.removeFeed(id: id)
            await fetchAll()
        }
    }
}

// MARK: - RSSFeedLoadError

struct RSSFeedLoadError: LocalizedError, Sendable {
    let message: String

    var errorDescription: String? { message }
}
