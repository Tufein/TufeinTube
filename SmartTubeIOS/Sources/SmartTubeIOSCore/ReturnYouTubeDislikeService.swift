import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - ReturnYouTubeDislikeVote

/// Community dislike estimate from the Return YouTube Dislike API
/// (`https://returnyoutubedislikeapi.com/votes?videoId=…`).
/// Every payload field is optional because the API returns `{ "deleted": true }` or
/// partial data for videos it has no estimates for.
public struct ReturnYouTubeDislikeVote: Codable, Sendable, Equatable {
    public let id: String?
    public let likes: Int?
    public let dislikes: Int?
    public let rating: Double?
    public let viewCount: Int?
    public let deleted: Bool?

    public init(
        id: String? = nil,
        likes: Int? = nil,
        dislikes: Int? = nil,
        rating: Double? = nil,
        viewCount: Int? = nil,
        deleted: Bool? = nil
    ) {
        self.id = id
        self.likes = likes
        self.dislikes = dislikes
        self.rating = rating
        self.viewCount = viewCount
        self.deleted = deleted
    }

    public var likeCount: Int { max(0, likes ?? 0) }
    public var dislikeCount: Int { max(0, dislikes ?? 0) }
    public var totalVotes: Int { likeCount + dislikeCount }
    public var likeFraction: Double { totalVotes > 0 ? Double(likeCount) / Double(totalVotes) : 0 }
    public var dislikeFraction: Double { totalVotes > 0 ? Double(dislikeCount) / Double(totalVotes) : 0 }

    // MARK: - Formatting (VX-04)

    /// Exact count with locale-aware grouping separators, e.g. `1,234`.
    public static func exactCountText(_ count: Int, locale: Locale = .autoupdatingCurrent) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale
        return formatter.string(from: NSNumber(value: max(0, count))) ?? "\(max(0, count))"
    }

    /// Compact count matching the rest of the app, e.g. `1.2K`, `12K`, `1.2M`.
    public static func compactCountText(_ count: Int) -> String {
        Video.compactCount(max(0, count))
    }

    public static func formattedCount(
        _ count: Int,
        exact: Bool,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        exact ? exactCountText(count, locale: locale) : compactCountText(count)
    }

    public func likeCountText(exact: Bool, locale: Locale = .autoupdatingCurrent) -> String {
        Self.formattedCount(likeCount, exact: exact, locale: locale)
    }

    public func dislikeCountText(exact: Bool, locale: Locale = .autoupdatingCurrent) -> String {
        Self.formattedCount(dislikeCount, exact: exact, locale: locale)
    }

    /// Formats a 0...1 fraction as a whole percentage when possible, otherwise
    /// with one decimal (e.g. `96%`, `95.3%`).
    public static func percentageText(for fraction: Double, locale: Locale = .autoupdatingCurrent) -> String {
        let clamped = max(0, min(1, fraction))
        let percent = clamped * 100
        let rounded = percent.rounded()
        if abs(percent - rounded) < 0.05 {
            return "\(Int(rounded))%"
        }
        return String(format: "%.1f%%", locale: locale, percent)
    }

    public func likePercentageText(locale: Locale = .autoupdatingCurrent) -> String {
        Self.percentageText(for: likeFraction, locale: locale)
    }

    public func dislikePercentageText(locale: Locale = .autoupdatingCurrent) -> String {
        // Derive from the like fraction so the two rounded values always sum to 100%.
        totalVotes > 0 ? Self.percentageText(for: 1 - likeFraction, locale: locale) : "0%"
    }

    public var likePercentageText: String { likePercentageText() }
    public var dislikePercentageText: String { dislikePercentageText() }

    /// Compact two-sided display for `.pill` ratio style, e.g. `96% / 4%`.
    public func percentageSummaryText(locale: Locale = .autoupdatingCurrent) -> String {
        "\(likePercentageText(locale: locale)) / \(dislikePercentageText(locale: locale))"
    }

    public var percentageSummaryText: String { percentageSummaryText() }

    /// Like-to-dislike ratio, e.g. `12.4 : 1`. Returns `nil` when there are no
    /// dislikes to divide by or no votes at all.
    public var likeToDislikeRatio: Double? {
        guard dislikeCount > 0 else { return nil }
        return Double(likeCount) / Double(dislikeCount)
    }

    /// Human-readable like:dislike ratio (e.g. `12.4 : 1`, `1 : 3.0`).
    public var likeToDislikeRatioText: String {
        guard totalVotes > 0 else { return "—" }
        guard let ratio = likeToDislikeRatio else { return "—" }
        if ratio >= 1 {
            return "\(Self.ratioNumber(ratio)) : 1"
        } else {
            return "1 : \(Self.ratioNumber(dislikeCount > 0 ? Double(dislikeCount) / Double(max(1, likeCount)) : 0))"
        }
    }

    private static func ratioNumber(_ value: Double) -> String {
        if value >= 100 { return String(format: "%.0f", value) }
        if abs(value - value.rounded()) < 0.05 { return String(format: "%.0f", value) }
        return String(format: "%.1f", value)
    }
}

// MARK: - ReturnYouTubeDislikeFetchResult

/// Distinguishes a network/decoding failure from an API-confirmed empty result
/// (`deleted: true` or zero votes). Failures are never cached; confirmed empty
/// results are also not cached as votes.
public enum ReturnYouTubeDislikeFetchResult: Sendable, Equatable {
    case success(ReturnYouTubeDislikeVote)
    case empty
    case failure(String)

    public var vote: ReturnYouTubeDislikeVote? {
        if case .success(let vote) = self { return vote }
        return nil
    }
}

// MARK: - ReturnYouTubeDislikeCacheStats

public struct ReturnYouTubeDislikeCacheStats: Sendable, Equatable {
    public let count: Int
    public let maxEntries: Int
    public let ttl: TimeInterval

    public init(count: Int, maxEntries: Int, ttl: TimeInterval) {
        self.count = count
        self.maxEntries = maxEntries
        self.ttl = ttl
    }

    public var isEmpty: Bool { count <= 0 }
}

// MARK: - ReturnYouTubeDislikeService

/// Lightweight fetcher + in-memory cache for Return YouTube Dislike votes.
/// Mirrors the ReVanced/Vanced "Return YouTube Dislike" patch: YouTube removed public
/// dislike counts, so community estimates are fetched from the RYD API.
public actor ReturnYouTubeDislikeService {
    public static let shared = ReturnYouTubeDislikeService()

    /// Community votes change slowly; a 6-hour TTL avoids stale-looking counts
    /// while keeping repeat visits to the same video network-free.
    public static let defaultCacheTTL: TimeInterval = 6 * 3600
    /// Bounded in-memory cache so long sessions don't grow without limit.
    public static let defaultMaxEntries = 500

    private struct CachedVote: Sendable {
        let vote: ReturnYouTubeDislikeVote
        let storedAt: Date
    }

    private let session: URLSession
    private let cacheTTL: TimeInterval
    private let maxEntries: Int
    private let now: @Sendable () -> Date
    private let healthReporter: ServiceHealthReporter
    private var cache: [String: CachedVote] = [:]

    public init(session: URLSession = .shared, healthReporter: ServiceHealthReporter = .shared) {
        self.init(
            session: session,
            cacheTTL: Self.defaultCacheTTL,
            maxEntries: Self.defaultMaxEntries,
            now: Date.init,
            healthReporter: healthReporter)
    }

    /// Test-friendly initializer with injectable clock/TTL/cap.
    public init(
        session: URLSession,
        cacheTTL: TimeInterval,
        maxEntries: Int,
        now: @escaping @Sendable () -> Date = Date.init,
        healthReporter: ServiceHealthReporter = .shared
    ) {
        self.session = session
        self.cacheTTL = cacheTTL
        self.maxEntries = maxEntries
        self.now = now
        self.healthReporter = healthReporter
    }

    public func cachedVote(for videoId: String) -> ReturnYouTubeDislikeVote? {
        pruneExpired()
        guard let entry = cache[videoId] else { return nil }
        guard now().timeIntervalSince(entry.storedAt) < cacheTTL else {
            cache.removeValue(forKey: videoId)
            return nil
        }
        return entry.vote
    }

    /// Fetches (and caches) the RYD vote for `videoId`. Returns `nil` on network failure,
    /// non-2xx status, decoding failure, or when RYD marks the video as deleted.
    public func fetchVote(for videoId: String) async -> ReturnYouTubeDislikeVote? {
        await fetchVoteResult(for: videoId).vote
    }

    /// Fetches the RYD vote with an explicit result so callers/health tracking can
    /// tell a failure apart from an API-confirmed empty/deleted response.
    public func fetchVoteResult(for videoId: String) async -> ReturnYouTubeDislikeFetchResult {
        guard !videoId.isEmpty else { return .empty }
        if let cached = cachedVote(for: videoId) { return .success(cached) }
        guard var components = URLComponents(string: "https://returnyoutubedislikeapi.com/votes") else {
            await healthReporter.onFailure(
                .returnYouTubeDislike, videoId, ServiceFetchError.invalidURL.localizedDescription)
            return .failure(ServiceFetchError.invalidURL.localizedDescription)
        }
        components.queryItems = [URLQueryItem(name: "videoId", value: videoId)]
        guard let url = components.url else {
            await healthReporter.onFailure(
                .returnYouTubeDislike, videoId, ServiceFetchError.invalidURL.localizedDescription)
            return .failure(ServiceFetchError.invalidURL.localizedDescription)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("TufeinTube/1.0 (iOS; native)", forHTTPHeaderField: "User-Agent")
        await healthReporter.onAttempt(.returnYouTubeDislike, videoId)
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw ServiceFetchError.unsupportedResponse
            }
            guard (200..<300).contains(http.statusCode) else {
                throw ServiceFetchError.httpStatus(http.statusCode)
            }
            let vote: ReturnYouTubeDislikeVote
            do {
                vote = try JSONDecoder().decode(ReturnYouTubeDislikeVote.self, from: data)
            } catch {
                throw ServiceFetchError.decoding(error.localizedDescription)
            }
            guard vote.deleted != true, vote.totalVotes > 0 else {
                await healthReporter.onSuccess(.returnYouTubeDislike, videoId, 0)
                return .empty
            }
            cacheVote(vote, for: videoId)
            await healthReporter.onSuccess(.returnYouTubeDislike, videoId, vote.totalVotes)
            return .success(vote)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            await healthReporter.onFailure(.returnYouTubeDislike, videoId, message)
            return .failure(message)
        }
    }

    public func cacheStats() -> ReturnYouTubeDislikeCacheStats {
        pruneExpired()
        return ReturnYouTubeDislikeCacheStats(count: cache.count, maxEntries: maxEntries, ttl: cacheTTL)
    }

    public func clearCache() {
        cache.removeAll()
    }

    public func removeCachedVote(for videoId: String) {
        cache.removeValue(forKey: videoId)
    }

    // MARK: - Private cache helpers

    private func cacheVote(_ vote: ReturnYouTubeDislikeVote, for videoId: String) {
        pruneExpired()
        guard maxEntries > 0 else { return }
        if cache[videoId] == nil, cache.count >= maxEntries,
            let oldest = cache.min(by: { $0.value.storedAt < $1.value.storedAt })
        {
            cache.removeValue(forKey: oldest.key)
        }
        cache[videoId] = CachedVote(vote: vote, storedAt: now())
    }

    private func pruneExpired() {
        let cutoff = now().addingTimeInterval(-cacheTTL)
        cache = cache.filter { $0.value.storedAt > cutoff }
    }
}
