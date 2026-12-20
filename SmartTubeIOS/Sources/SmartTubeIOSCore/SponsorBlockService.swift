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

    // MARK: Privacy-preserving hashed fetch (V4-sb-privacy-hash)
    //
    // Evidence (verified 2026-12-20):
    // - Wiki API Docs, `GET /api/skipSegments/:sha256HashPrefix` — prefix is
    //   the first 5-32 chars of sha256(videoID) (5 recommended), with the
    //   same `categories`/`actionTypes`/`service` params as the full-ID
    //   route; the response is an ARRAY of `{videoID, segments}` entries
    //   (not an object map like DeArrow's branding), errors 400/404.
    //   https://wiki.sponsor.ajay.app/index.php/API_Docs
    // - SponsorBlockServer source: `GET /api/skipSegments/:prefix`
    //   (`src/app.ts`) -> `getSkipSegmentsByHash.ts` — `hashPrefixTester`
    //   allows 3-32 hex chars (config defaults), prefix lowercased, shared
    //   `parseSkipSegments` (so `categories` composes identically), replies
    //   404 with `[]` when no entries survive filtering, else 200 with the
    //   entries; `postSkipSegments.ts` stores
    //   `hashedVideoID = getHash(videoID, 1)` = one SHA256 hex digest.
    //   https://github.com/ajayyy/SponsorBlockServer
    // - Live read-only probes: sha256("aqz-KE-bpKQ") = 671ea8bb…; the
    //   full-ID query returned one `outro` segment, and both hashed
    //   `/671e` (48 KB, ~149 entries) and `/671ea` returned our entry with
    //   identical segments; a sponsor-only filter returned 200 WITHOUT
    //   our entry (absent = no segments for this video); a category with
    //   no bucket matches returned 404 `[]`; a 2-char prefix returned 400
    //   "Hash prefix does not match format requirements."
    //
    // We send 4 hex chars (server-supported and live-verified above;
    // DeArrow parity, larger anonymity set than 5 at higher bandwidth).
    // Submission (`submitSegment`) deliberately stays full-ID: the server
    // must store the real `videoID` alongside its hash.

    /// Fetches sponsor segments for `videoId`.
    ///
    /// Primary path is the hashed-prefix route
    /// `GET /api/skipSegments/<first4hex(sha256(videoId))>` with the same
    /// `categories` param as the legacy query; only our video's entry in
    /// the returned array is used. Any hashed-route failure other than
    /// the verified no-data answers (HTTP 404, or a 200 whose entries do
    /// not include `videoId`) — other non-2xx statuses, malformed or
    /// unexpected-shaped JSON, network errors — falls back ONCE to the
    /// legacy full-ID query, whose result or error is what surfaces. The
    /// fallback is not reported as a separate health attempt/failure, and
    /// the full ID reaches the server only on that fallback.
    ///
    /// Throws on network failure, non-2xx HTTP status, or malformed JSON so callers
    /// can distinguish a failed request from a successful empty segment list — and
    /// never cache a failure as "this video has no segments".
    ///
    /// Exception (W13, live-verified): SponsorBlock answers HTTP 404 for a video
    /// with no segments at all. That is a healthy "no data" answer, not a failure —
    /// it returns an empty list and is reported to the health reporter as a
    /// success with item count 0 (the reporter's only no-data signal today; see
    /// `ServiceHealthReporter` in ServiceHealthStore.swift). The hashed route's
    /// 404 (body `[]`) and absent-entry 200 preserve this exactly.
    public func fetchSegments(
        videoId: String,
        categories: Set<SponsorSegment.Category>
    ) async throws -> [SponsorSegment] {
        guard !categories.isEmpty else { return [] }
        let cats = categories.map { "\"\($0.rawValue)\"" }.joined(separator: ",")

        await healthReporter.onAttempt(.sponsorBlock, videoId)
        do {
            let segments: [SponsorSegment]
            switch await fetchSegmentsViaHash(videoId: videoId, categoriesParam: cats) {
            case .segments(let hashedSegments):
                segments = hashedSegments
            case .fallback:
                segments = try await fetchSegmentsByVideoID(videoId: videoId, categoriesParam: cats)
            }
            await healthReporter.onSuccess(.sponsorBlock, videoId, segments.count)
            return segments
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            await healthReporter.onFailure(.sponsorBlock, videoId, message)
            throw error
        }
    }

    private enum HashedFetchResult {
        case segments([SponsorSegment])
        /// Hashed route failed unexpectedly — caller retries once via the
        /// legacy full-ID query and surfaces that result instead.
        case fallback
    }

    /// Hashed-prefix fetch. Never throws: every failure except the verified
    /// no-data answers (404, or 200 without our entry) maps to `.fallback`.
    private func fetchSegmentsViaHash(
        videoId: String,
        categoriesParam: String
    ) async -> HashedFetchResult {
        let prefix = DeArrowService.hashPrefix(for: videoId)
        let urlStr = "\(baseURL)/skipSegments/\(prefix)?categories=[\(categoriesParam)]"
        guard
            let url = URL(
                string: urlStr.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? urlStr)
        else {
            return .fallback
        }
        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse {
                if http.statusCode == 404 {
                    // No segments for this prefix bucket — the same healthy
                    // "no data" answer as the full-ID route's W13 404.
                    return .segments([])
                }
                guard (200..<300).contains(http.statusCode) else {
                    return .fallback
                }
            }
            return parseHashedResponse(data, videoId: videoId)
        } catch {
            return .fallback
        }
    }

    /// Parses a 200 hashed-route body. Verified shape: array of
    /// `{videoID, segments}` entries; only `videoId`'s entry is used and
    /// its absence means no (matching) segments. A legacy flat segment
    /// array (the full-ID shape) is accepted defensively, mirroring
    /// `DeArrowService`'s legacy-object tolerance; anything else falls back.
    private func parseHashedResponse(_ data: Data, videoId: String) -> HashedFetchResult {
        guard
            let json = try? JSONSerialization.jsonObject(with: data),
            let raw = json as? [[String: Any]]
        else {
            return .fallback
        }
        if raw.contains(where: { $0["segments"] != nil }) {
            guard let entry = raw.first(where: { $0["videoID"] as? String == videoId }) else {
                return .segments([])
            }
            guard let entrySegments = entry["segments"] as? [[String: Any]] else {
                return .fallback
            }
            return .segments(entrySegments.compactMap { parse($0) })
        }
        return .segments(raw.compactMap { parse($0) })
    }

    /// Legacy full-ID query (the pre-V4 behavior, unchanged), used only as
    /// the one-time fallback when the hashed route fails unexpectedly.
    private func fetchSegmentsByVideoID(
        videoId: String,
        categoriesParam: String
    ) async throws -> [SponsorSegment] {
        let urlStr = "\(baseURL)/skipSegments?videoID=\(videoId)&categories=[\(categoriesParam)]"
        guard
            let url = URL(
                string: urlStr.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? urlStr)
        else {
            throw ServiceFetchError.invalidURL
        }
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 404 {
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
        return raw.compactMap { parse($0) }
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

    /// `userAgent` sent with submissions, in the documented
    /// `"Name of Client/Version"` form (the official extension sends
    /// `"<extension-id>/v<version>"`). The production server's request
    /// validator silently "drops" submissions whose userAgent it rejects
    /// (HTTP 200 with a fabricated UUID, nothing inserted — see
    /// `postSkipSegments.ts`'s drop path); invalid-payload probes
    /// (end < start, which the server rejects before any insert) confirmed
    /// `TufeinTube/v…` reaches real validation while bot-like agents do not.
    static var submissionUserAgent: String {
        let version =
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "1.0"
        return "TufeinTube/v\(version)"
    }

    /// Submits a NEW segment to SponsorBlock (V3-sb-submit).
    ///
    /// Verified 2026-12-20 against the public contract:
    /// - Wiki API Docs, `POST /api/skipSegments` (JSON-body form) —
    ///   https://wiki.sponsor.ajay.app/index.php/API_Docs
    /// - SponsorBlockServer source (`src/routes/postSkipSegments.ts`:
    ///   `preprocessInput`/`checkInvalidFields`/`checkEachSegmentValid`;
    ///   `src/types/segments.model.ts` for `IncomingSegment`/`ActionType`)
    ///   — https://github.com/ajayyy/SponsorBlockServer
    /// - Official client `sendSubmitMessage` posts the same JSON shape to
    ///   `/api/skipSegments` — https://github.com/ajayyy/SponsorBlock
    ///
    /// There is no `/api/segment` route (probed: `404 Cannot POST
    /// /api/segment`); submission is `POST /api/skipSegments`, the same
    /// path `fetchSegments` GETs. Like voting, submission is accountless:
    /// `userID` is the locally persisted anonymous `SponsorBlockUserID`.
    ///
    /// Throws `SponsorBlockSubmissionValidator.ValidationError` before any
    /// network call when the segment is locally invalid, otherwise
    /// `ServiceFetchError.httpStatus` on a non-2xx response (400 invalid,
    /// 403 locked/rejected, 409 duplicate, 429 busy, 5xx server error) so
    /// callers can map the failure. On 2xx returns the server-assigned
    /// segment UUID when the response body carries one.
    public func submitSegment(
        videoID: String,
        start: TimeInterval,
        end: TimeInterval,
        category: SponsorSegment.Category,
        duration: TimeInterval,
        minSegmentDuration: TimeInterval = 0
    ) async throws -> String? {
        if let validationError = SponsorBlockSubmissionValidator.validate(
            start: start, end: end, category: category, duration: duration,
            minSegmentDuration: minSegmentDuration)
        {
            throw validationError
        }
        guard let url = URL(string: "\(baseURL)/skipSegments") else {
            await healthReporter.onFailure(
                .sponsorBlock, videoID, ServiceFetchError.invalidURL.localizedDescription)
            throw ServiceFetchError.invalidURL
        }
        let userAgent = Self.submissionUserAgent
        let payload: [String: Any] = [
            "videoID": videoID,
            "userID": SponsorBlockUserID.current,
            "userAgent": userAgent,
            "service": "YouTube",
            "videoDuration": duration,
            "segments": [
                [
                    "segment": [start, end],
                    "category": category.rawValue,
                    "actionType": SponsorBlockSubmissionValidator.actionType(for: category),
                    "description": "",
                ]
            ],
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        await healthReporter.onAttempt(.sponsorBlock, videoID)
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse {
                guard (200..<300).contains(http.statusCode) else {
                    throw ServiceFetchError.httpStatus(http.statusCode)
                }
            }
            await healthReporter.onSuccess(.sponsorBlock, videoID, 1)
            if let json = try? JSONSerialization.jsonObject(with: data),
                let raw = json as? [[String: Any]],
                let uuid = raw.first?["UUID"] as? String
            {
                return uuid
            }
            return nil
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            await healthReporter.onFailure(.sponsorBlock, videoID, message)
            throw error
        }
    }
}

// MARK: - SponsorBlockSubmissionValidator
//
// Pure client-side validation for `submitSegment`, mirroring the server
// rules in SponsorBlockServer's `checkEachSegmentValid` so the UI can
// disable Submit and explain a rejection before any network call.
// `nil` from `validate` means the segment is submittable.
public enum SponsorBlockSubmissionValidator {

    public enum ValidationError: Error, Equatable, Sendable {
        /// Non-finite or negative start/end.
        case invalidTimes
        /// `end <= start` for a ranged segment.
        case endNotAfterStart
        /// Ranged segment shorter than the effective minimum.
        case segmentTooShort(minimum: TimeInterval)
        /// End lies beyond a known (`> 0`) video duration.
        case exceedsDuration
        /// `poi_highlight` requires `start == end` (a single moment).
        case highlightNotPoint
        /// `poi_highlight` too early (server `poiMinimumStartTime`).
        case highlightTooEarly(minimumStart: TimeInterval)
    }

    /// Server config default `poiMinimumStartTime` (non-VIP submissions).
    public static let poiMinimumStartTime: TimeInterval = 2
    /// Server-hardcoded rule: `sponsor` + `skip` under 1s is rejected.
    public static let sponsorMinimumDuration: TimeInterval = 1

    /// The `actionType` the server expects for `category`: highlights are
    /// point segments (`"poi"`, `start == end`); everything else is a
    /// ranged `"skip"`. Mirrors `categorySupport` in the server config
    /// for the categories `SponsorSegment.Category` covers.
    public static func actionType(for category: SponsorSegment.Category) -> String {
        category == .poiHighlight ? "poi" : "skip"
    }

    /// Effective minimum ranged-segment length: the caller's setting
    /// (`AppSettings.sponsorBlockMinSegmentDuration`), raised to the
    /// server's 1s floor for `sponsor`. Highlights are points (0).
    public static func effectiveMinimumDuration(
        category: SponsorSegment.Category,
        minSegmentDuration: TimeInterval
    ) -> TimeInterval {
        guard category != .poiHighlight else { return 0 }
        let setting = max(0, minSegmentDuration)
        return category == .sponsor ? max(setting, sponsorMinimumDuration) : setting
    }

    /// Returns the first validation error, or `nil` when submittable.
    /// `duration <= 0` means unknown/live: bounds are then not checked
    /// client-side (the server falls back to the API duration).
    public static func validate(
        start: TimeInterval,
        end: TimeInterval,
        category: SponsorSegment.Category,
        duration: TimeInterval,
        minSegmentDuration: TimeInterval
    ) -> ValidationError? {
        guard start.isFinite, end.isFinite, start >= 0, end >= 0 else {
            return .invalidTimes
        }
        if duration.isFinite, duration > 0, end > duration {
            return .exceedsDuration
        }
        if category == .poiHighlight {
            guard start == end else { return .highlightNotPoint }
            guard start >= poiMinimumStartTime else {
                return .highlightTooEarly(minimumStart: poiMinimumStartTime)
            }
            return nil
        }
        guard end > start else { return .endNotAfterStart }
        let minimum = effectiveMinimumDuration(
            category: category, minSegmentDuration: minSegmentDuration)
        if minimum > 0, end - start < minimum {
            return .segmentTooShort(minimum: minimum)
        }
        return nil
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
