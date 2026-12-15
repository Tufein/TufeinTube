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
}

// MARK: - ReturnYouTubeDislikeService

/// Lightweight fetcher + in-memory cache for Return YouTube Dislike votes.
/// Mirrors the ReVanced/Vanced "Return YouTube Dislike" patch: YouTube removed public
/// dislike counts, so community estimates are fetched from the RYD API.
public actor ReturnYouTubeDislikeService {
    public static let shared = ReturnYouTubeDislikeService()

    private let session: URLSession
    private var cache: [String: ReturnYouTubeDislikeVote] = [:]

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func cachedVote(for videoId: String) -> ReturnYouTubeDislikeVote? {
        cache[videoId]
    }

    /// Fetches (and caches) the RYD vote for `videoId`. Returns `nil` on network failure,
    /// non-2xx status, decoding failure, or when RYD marks the video as deleted.
    public func fetchVote(for videoId: String) async -> ReturnYouTubeDislikeVote? {
        guard !videoId.isEmpty else { return nil }
        if let cached = cache[videoId] { return cached }
        guard var components = URLComponents(string: "https://returnyoutubedislikeapi.com/votes")
        else { return nil }
        components.queryItems = [URLQueryItem(name: "videoId", value: videoId)]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("TufeinTube/1.0 (iOS; native)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            let vote = try JSONDecoder().decode(ReturnYouTubeDislikeVote.self, from: data)
            guard vote.deleted != true, vote.totalVotes > 0 else { return nil }
            cache[videoId] = vote
            return vote
        } catch {
            return nil
        }
    }

    public func clearCache() {
        cache.removeAll()
    }
}
