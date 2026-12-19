import Foundation
import Observation

// MARK: - ServiceHealthStore
//
// VX-04: lightweight health tracker for the three community-data services used
// by playback (Return YouTube Dislike, SponsorBlock, DeArrow). Services report
// every network attempt's start and outcome so the Service Health screen can
// show accurate status, last fetch time and errors — including failures that
// must NOT be cached as empty results.
//
// W13: a successful response with no items (SponsorBlock 404 / zero segments,
// DeArrow without branding, RYD without votes) is reported as a success with
// an item count of zero and derives `.noData` ("No data yet") — a healthy
// empty result, never a failure. Genuine failures (5xx, timeout, DNS,
// decoding) are still reported via `recordFailure` and derive `.failing`.

public enum ServiceKind: String, CaseIterable, Sendable, Identifiable, Hashable {
    case returnYouTubeDislike
    case sponsorBlock
    case deArrow
    case innerTube
    case botGuard

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .returnYouTubeDislike: return "Return YouTube Dislike"
        case .sponsorBlock: return "SponsorBlock"
        case .deArrow: return "DeArrow"
        case .innerTube: return "InnerTube"
        case .botGuard: return "BotGuard"
        }
    }

    /// Community-data services with manual Retry support. Core request services
    /// (InnerTube/BotGuard) report outcomes but are retried by normal app/playback flows.
    public var isCommunityService: Bool {
        switch self {
        case .returnYouTubeDislike, .sponsorBlock, .deArrow: return true
        case .innerTube, .botGuard: return false
        }
    }

    public var supportsManualRetry: Bool { isCommunityService }
}

public enum ServiceHealthStatus: String, Sendable, Equatable {
    case unknown
    case healthy
    /// Most recent completed request succeeded but returned no items (for
    /// example SponsorBlock has no segments for the video, DeArrow has no
    /// branding, or RYD has no votes). Healthy-empty: the service responded,
    /// there is simply nothing to report — never style this as a failure.
    case noData
    case failing

    public var label: String {
        switch self {
        case .unknown: return "Not checked yet"
        case .healthy: return "Working"
        case .noData: return "No data yet"
        case .failing: return "Failing"
        }
    }

    /// True only for a genuine failure (5xx, timeout, DNS, decoding errors).
    public var isFailure: Bool { self == .failing }

    /// True for a successful-but-empty response. This is a healthy outcome.
    public var isHealthyEmpty: Bool { self == .noData }
}

public struct ServiceHealth: Equatable, Sendable {
    public var lastAttemptAt: Date?
    public var lastSuccessAt: Date?
    public var lastFailureAt: Date?
    public var lastError: String?
    public var lastItemCount: Int?
    public var lastVideoId: String?
    public var successCount: Int = 0
    public var failureCount: Int = 0

    public init() {}

    /// Status derived from the most recent completed outcome. A failure at
    /// or after the last success is `.failing`; otherwise a last success
    /// recorded with an item count of zero is `.noData`, and any other last
    /// success (positive count, or a nil count from the nil-count reporters
    /// InnerTube/BotGuard) is `.healthy`. An attempt with no recorded
    /// outcome yet stays `.unknown`.
    public var status: ServiceHealthStatus {
        guard lastAttemptAt != nil else { return .unknown }
        if let failure = lastFailureAt, failure >= (lastSuccessAt ?? .distantPast) {
            return .failing
        }
        guard lastSuccessAt != nil else { return .unknown }
        return lastItemCount == 0 ? .noData : .healthy
    }

    /// Kind-aware status. `.noData` only applies to the item-based community
    /// services (SponsorBlock/DeArrow/RYD report empty results with a zero
    /// count); a successful InnerTube/BotGuard request is `.healthy` even if
    /// a caller ever records a zero count for it.
    public func status(for kind: ServiceKind) -> ServiceHealthStatus {
        let derived = status
        guard derived == .noData, !kind.isCommunityService else { return derived }
        return .healthy
    }

    /// Manual retry is only meaningful after a genuine failure of a
    /// community service for which a video id was recorded.
    public func canManuallyRetry(for kind: ServiceKind) -> Bool {
        kind.supportsManualRetry
            && status(for: kind).isFailure
            && !(lastVideoId?.isEmpty ?? true)
    }

    public var lastFetchAt: Date? {
        lastSuccessAt ?? lastAttemptAt
    }
}

/// Injectable sink used by the community-data services to report attempts and
/// outcomes. Production uses `.shared` (the @Observable store rendering the
/// Service Health screen); tests can pass `.noop` or a local recorder so they
/// never mutate global state in parallel test runs.
public struct ServiceHealthReporter: Sendable {
    public var onAttempt: @Sendable (ServiceKind, String?) async -> Void
    public var onSuccess: @Sendable (ServiceKind, String?, Int?) async -> Void
    public var onFailure: @Sendable (ServiceKind, String?, String) async -> Void

    public init(
        onAttempt: @escaping @Sendable (ServiceKind, String?) async -> Void,
        onSuccess: @escaping @Sendable (ServiceKind, String?, Int?) async -> Void,
        onFailure: @escaping @Sendable (ServiceKind, String?, String) async -> Void
    ) {
        self.onAttempt = onAttempt
        self.onSuccess = onSuccess
        self.onFailure = onFailure
    }

    public static let shared = ServiceHealthReporter(
        onAttempt: { kind, videoId in
            await ServiceHealthStore.reportAttempt(for: kind, videoId: videoId)
        },
        onSuccess: { kind, videoId, itemCount in
            await ServiceHealthStore.reportSuccess(for: kind, videoId: videoId, itemCount: itemCount)
        },
        onFailure: { kind, videoId, message in
            await ServiceHealthStore.reportFailure(for: kind, videoId: videoId, error: message)
        })

    public static let noop = ServiceHealthReporter(
        onAttempt: { _, _ in },
        onSuccess: { _, _, _ in },
        onFailure: { _, _, _ in })
}

@MainActor
@Observable
public final class ServiceHealthStore {
    public static let shared = ServiceHealthStore()

    public private(set) var entries: [ServiceKind: ServiceHealth] = [:]

    public init() {}

    public func health(for kind: ServiceKind) -> ServiceHealth {
        entries[kind] ?? ServiceHealth()
    }

    public func status(for kind: ServiceKind) -> ServiceHealthStatus {
        health(for: kind).status(for: kind)
    }

    public func canManuallyRetry(for kind: ServiceKind) -> Bool {
        health(for: kind).canManuallyRetry(for: kind)
    }

    public func recordAttempt(for kind: ServiceKind, videoId: String? = nil, at date: Date = Date()) {
        var entry = health(for: kind)
        entry.lastAttemptAt = date
        if let videoId, !videoId.isEmpty { entry.lastVideoId = videoId }
        entries[kind] = entry
    }

    /// Records a successful response. An `itemCount` of zero means the
    /// service responded successfully but had no items (healthy-empty
    /// `.noData`); `nil` means the service does not count items.
    public func recordSuccess(
        for kind: ServiceKind,
        videoId: String? = nil,
        itemCount: Int? = nil,
        at date: Date = Date()
    ) {
        var entry = health(for: kind)
        entry.lastAttemptAt = max(entry.lastAttemptAt ?? date, date)
        entry.lastSuccessAt = date
        entry.lastError = nil
        entry.lastItemCount = itemCount
        if let videoId, !videoId.isEmpty { entry.lastVideoId = videoId }
        entry.successCount += 1
        entries[kind] = entry
    }

    public func recordFailure(
        for kind: ServiceKind,
        videoId: String? = nil,
        error: String,
        at date: Date = Date()
    ) {
        var entry = health(for: kind)
        entry.lastAttemptAt = max(entry.lastAttemptAt ?? date, date)
        entry.lastFailureAt = date
        entry.lastError = error
        if let videoId, !videoId.isEmpty { entry.lastVideoId = videoId }
        entry.failureCount += 1
        entries[kind] = entry
    }

    public func reset(_ kind: ServiceKind) {
        entries.removeValue(forKey: kind)
    }

    public func resetAll() {
        entries.removeAll()
    }

    // MARK: - Actor-friendly static hops

    /// Records an attempt from a background actor/service without requiring
    /// callers to hop to the main actor themselves.
    nonisolated public static func reportAttempt(
        for kind: ServiceKind,
        videoId: String? = nil,
        at date: Date = Date()
    ) async {
        await MainActor.run {
            shared.recordAttempt(for: kind, videoId: videoId, at: date)
        }
    }

    nonisolated public static func reportSuccess(
        for kind: ServiceKind,
        videoId: String? = nil,
        itemCount: Int? = nil,
        at date: Date = Date()
    ) async {
        await MainActor.run {
            shared.recordSuccess(for: kind, videoId: videoId, itemCount: itemCount, at: date)
        }
    }

    nonisolated public static func reportFailure(
        for kind: ServiceKind,
        videoId: String? = nil,
        error: String,
        at date: Date = Date()
    ) async {
        await MainActor.run {
            shared.recordFailure(for: kind, videoId: videoId, error: error, at: date)
        }
    }
}
