import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - SponsorBlockService
//
// Queries the SponsorBlock API (https://sponsor.ajay.app) to retrieve
// ad-skip segments for a given video, mirroring the Android
// SponsorBlockController functionality.

public actor SponsorBlockService {

    private let session: URLSession
    private let baseURL = "https://sponsor.ajay.app/api"
    private let healthReporter: ServiceHealthReporter

    public init(healthReporter: ServiceHealthReporter = .shared) {
        let config = URLSessionConfiguration.default
        self.session = URLSession(configuration: config)
        self.healthReporter = healthReporter
    }

    /// Test-only hook for injecting a stubbed `URLSession` (mirrors `InnerTubeAPI`'s
    /// equivalent init) — lets unit tests assert on the exact request `reportIncorrect`
    /// builds without hitting the live SponsorBlock API.
    init(session: URLSession, healthReporter: ServiceHealthReporter = .shared) {
        self.session = session
        self.healthReporter = healthReporter
    }

    /// Fetches sponsor segments for `videoId`.
    ///
    /// Throws on network failure, non-2xx HTTP status, or malformed JSON so callers
    /// can distinguish a failed request from a successful empty segment list — and
    /// never cache a failure as "this video has no segments".
    ///
    /// Exception (W13, live-verified): SponsorBlock answers HTTP 404 for a video
    /// with no segments at all. That is a healthy "no data" answer, not a failure —
    /// it returns an empty list and is reported to the health reporter as a
    /// success with item count 0 (the reporter's only no-data signal today; see
    /// `ServiceHealthReporter` in ServiceHealthStore.swift).
    public func fetchSegments(
        videoId: String,
        categories: Set<SponsorSegment.Category>
    ) async throws -> [SponsorSegment] {
        guard !categories.isEmpty else { return [] }
        let cats = categories.map { "\"\($0.rawValue)\"" }.joined(separator: ",")
        let urlStr = "\(baseURL)/skipSegments?videoID=\(videoId)&categories=[\(cats)]"
        guard
            let url = URL(
                string: urlStr.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? urlStr)
        else {
            await healthReporter.onFailure(
                .sponsorBlock, videoId, ServiceFetchError.invalidURL.localizedDescription)
            throw ServiceFetchError.invalidURL
        }

        await healthReporter.onAttempt(.sponsorBlock, videoId)
        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse {
                if http.statusCode == 404 {
                    // No segments exist for this video — success with no data,
                    // not an outage. Real failures (5xx etc.) still throw below.
                    await healthReporter.onSuccess(.sponsorBlock, videoId, 0)
                    return []
                }
                guard (200..<300).contains(http.statusCode) else {
                    throw ServiceFetchError.httpStatus(http.statusCode)
                }
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) else {
                throw ServiceFetchError.decoding("SponsorBlock response is not valid JSON")
            }
            guard let raw = json as? [[String: Any]] else {
                throw ServiceFetchError.decoding("SponsorBlock response is not an array")
            }
            let segments = raw.compactMap { parse($0) }
            await healthReporter.onSuccess(.sponsorBlock, videoId, segments.count)
            return segments
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            await healthReporter.onFailure(.sponsorBlock, videoId, message)
            throw error
        }
    }

    private func parse(_ dict: [String: Any]) -> SponsorSegment? {
        guard
            let segment = dict["segment"] as? [Double],
            segment.count == 2,
            let categoryStr = dict["category"] as? String,
            let category = SponsorSegment.Category(rawValue: categoryStr)
        else { return nil }
        return SponsorSegment(
            start: segment[0], end: segment[1], category: category, apiUUID: dict["UUID"] as? String)
    }

    /// Reports a segment as incorrect (#67) — SponsorBlock's downvote (`type=0`).
    /// `uuid` is the segment's `apiUUID` (its own identifier), not `SponsorSegment.id`.
    /// SponsorBlock requires a `userID` even for anonymous voting, to rate-limit abuse
    /// without any account — `SponsorBlockUserID.current` generates and persists one
    /// locally the first time it's needed.
    /// Returns `true` if the API accepted the vote (a 200 response).
    /// A 404 here is deliberately not a success/no-data case (unlike
    /// `fetchSegments`): it means the vote target was not found, so `false`.
    /// This file has no videoDuration or segment-submission path to apply
    /// 404-as-empty semantics to.
    public func reportIncorrect(uuid: String) async -> Bool {
        var comps = URLComponents(string: "\(baseURL)/voteOnSponsorTime")
        comps?.queryItems = [
            URLQueryItem(name: "UUID", value: uuid),
            URLQueryItem(name: "userID", value: SponsorBlockUserID.current),
            URLQueryItem(name: "type", value: "0"),
        ]
        guard let url = comps?.url else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        do {
            let (_, response) = try await session.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (200..<300).contains(statusCode)
        } catch {
            return false
        }
    }
}

// MARK: - SponsorBlockUserID
//
// SponsorBlock's vote/submit endpoints require a `userID` even for fully anonymous
// use — it's a random, locally-generated, non-account-linked string used only to
// rate-limit abuse. Generated once and persisted so repeat votes from this install
// are attributed consistently (matters for SponsorBlock's own reputation system,
// even though the app never surfaces an identity for it).
enum SponsorBlockUserID {
    private static let defaultsKey = "com.smarttube.sponsorBlockUserID"

    static var current: String {
        if let existing = UserDefaults.standard.string(forKey: defaultsKey) {
            return existing
        }
        let generated = UUID().uuidString
        UserDefaults.standard.set(generated, forKey: defaultsKey)
        return generated
    }
}

// MARK: - DeArrowService
//
// Queries the DeArrow API to retrieve community-provided titles and
// thumbnails, mirroring the Android DeArrowController functionality.

public actor DeArrowService {

    private let session: URLSession
    private let baseURL = "https://sponsor.ajay.app/api/branding"
    private let healthReporter: ServiceHealthReporter

    public init(healthReporter: ServiceHealthReporter = .shared) {
        let config = URLSessionConfiguration.default
        self.session = URLSession(configuration: config)
        self.healthReporter = healthReporter
    }

    /// Test-only hook for injecting a stubbed `URLSession`.
    init(session: URLSession, healthReporter: ServiceHealthReporter = .shared) {
        self.session = session
        self.healthReporter = healthReporter
    }

    public struct BrandingInfo: Sendable, Codable, Equatable {
        public let title: String?
        public let thumbnailTimestamp: Double?

        public init(title: String?, thumbnailTimestamp: Double?) {
            self.title = title
            self.thumbnailTimestamp = thumbnailTimestamp
        }

        public static let empty = BrandingInfo(title: nil, thumbnailTimestamp: nil)

        public var isEmpty: Bool { title == nil && thumbnailTimestamp == nil }
    }

    /// First 4 hex characters of SHA256(`videoId`) — the hash-prefix key the
    /// current DeArrow endpoint requires (`GET /api/branding/<prefix>`, W13
    /// live-verified; the old full-videoId path now answers 400 "Hash prefix
    /// does not match format requirements").
    ///
    /// Reuses `SettingsPINHasher`'s CryptoKit-backed SHA256 hex digest (the
    /// codebase's existing Core-target hash utility) instead of duplicating it.
    nonisolated static func hashPrefix(for videoId: String) -> String {
        String(SettingsPINHasher.hash(videoId).prefix(4))
    }

    /// Fetches DeArrow branding for `videoId`.
    ///
    /// Requests `GET /api/branding/<first4hex(SHA256(videoId))>`. The response
    /// is a map from videoId to branding entry for every video sharing that
    /// prefix; only `videoId`'s entry is used. An absent entry, empty
    /// titles/thumbnails, or HTTP 404 (no branding stored for this prefix —
    /// the same no-data convention skipSegments uses on this host) is a
    /// successful "no branding" result (`.empty`, reported as success with
    /// item count 0), never an error.
    ///
    /// Throws on network failure, other non-2xx HTTP status (e.g. 400 for a
    /// malformed prefix, 5xx), or malformed JSON so callers can tell a failure
    /// apart from a successful "no community branding" result.
    ///
    /// Defensive back-compat: a legacy direct-object response
    /// (`{"titles": …, "thumbnails": …}` at the top level, the pre-migration
    /// shape) is still parsed as this video's entry when no map entry matches.
    public func fetchBranding(videoId: String) async throws -> BrandingInfo {
        guard let url = URL(string: "\(baseURL)/\(Self.hashPrefix(for: videoId))") else {
            await healthReporter.onFailure(
                .deArrow, videoId, ServiceFetchError.invalidURL.localizedDescription)
            throw ServiceFetchError.invalidURL
        }
        await healthReporter.onAttempt(.deArrow, videoId)
        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse {
                if http.statusCode == 404 {
                    await healthReporter.onSuccess(.deArrow, videoId, 0)
                    return .empty
                }
                guard (200..<300).contains(http.statusCode) else {
                    throw ServiceFetchError.httpStatus(http.statusCode)
                }
            }
            guard let object = try? JSONSerialization.jsonObject(with: data) else {
                throw ServiceFetchError.decoding("DeArrow response is not valid JSON")
            }
            guard let json = object as? [String: Any] else {
                throw ServiceFetchError.decoding("DeArrow response is not an object")
            }
            let entry: [String: Any]?
            if let byVideoId = json[videoId] as? [String: Any] {
                entry = byVideoId
            } else if json["titles"] != nil || json["thumbnails"] != nil {
                entry = json
            } else {
                entry = nil
            }
            let titles = entry?["titles"] as? [[String: Any]]
            let title = titles?.first(where: { ($0["votes"] as? Int ?? 0) >= 0 })?["title"] as? String
            let thumbs = entry?["thumbnails"] as? [[String: Any]]
            let ts = thumbs?.first(where: { ($0["votes"] as? Int ?? 0) >= 0 })?["timestamp"] as? Double
            let info = BrandingInfo(title: title, thumbnailTimestamp: ts)
            await healthReporter.onSuccess(.deArrow, videoId, info.isEmpty ? 0 : 1)
            return info
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            await healthReporter.onFailure(.deArrow, videoId, message)
            throw error
        }
    }
}
