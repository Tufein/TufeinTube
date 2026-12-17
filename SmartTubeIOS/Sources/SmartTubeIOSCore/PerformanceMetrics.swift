import Foundation
import Observation

// MARK: - MonotonicInstant
//
// ENG-04: Foundation-only monotonic timing primitives shared by the core layer
// and the UI-layer PerformanceSignposts service. The clock is injectable so
// elapsed-time math can be tested deterministically without wall-clock sleeps.

/// A point on a monotonic timeline, expressed as nanoseconds since an arbitrary
/// origin. Comparable and value-type so it can be passed across actors.
public struct MonotonicInstant: Sendable, Hashable, Comparable {
    public let nanoseconds: UInt64

    public init(nanoseconds: UInt64) {
        self.nanoseconds = nanoseconds
    }

    public static func < (lhs: MonotonicInstant, rhs: MonotonicInstant) -> Bool {
        lhs.nanoseconds < rhs.nanoseconds
    }

    /// Elapsed time from `self` to `end`, clamped to zero if the timeline moved
    /// backwards (e.g. a test clock reset).
    public func elapsed(to end: MonotonicInstant) -> PerformanceElapsed {
        let delta = end.nanoseconds >= nanoseconds ? end.nanoseconds - nanoseconds : 0
        return PerformanceElapsed(nanoseconds: delta)
    }
}

// MARK: - PerformanceElapsed

/// A non-negative elapsed duration with convenient unit conversions.
public struct PerformanceElapsed: Sendable, Hashable, Comparable {
    public let nanoseconds: UInt64

    public init(nanoseconds: UInt64) {
        self.nanoseconds = nanoseconds
    }

    public init(milliseconds: Double) {
        let clamped = max(0, milliseconds)
        let raw = (clamped * 1_000_000.0).rounded()
        let capped = min(raw, Double(UInt64.max))
        self.nanoseconds = UInt64(capped)
    }

    public var milliseconds: Double {
        Double(nanoseconds) / 1_000_000.0
    }

    public var millisecondsRounded: Int {
        Int(milliseconds.rounded())
    }

    public var seconds: Double {
        Double(nanoseconds) / 1_000_000_000.0
    }

    public static func < (lhs: PerformanceElapsed, rhs: PerformanceElapsed) -> Bool {
        lhs.nanoseconds < rhs.nanoseconds
    }
}

// MARK: - MonotonicClock

/// Injectable monotonic clock. Production uses `ProcessInfo.systemUptime`
/// (monotonic, Foundation-only, available on iOS/macOS/tvOS); tests inject a
/// closure stepping a deterministic counter.
public struct MonotonicClock: Sendable {
    private let nowNanoseconds: @Sendable () -> UInt64

    public init(nowNanoseconds: @escaping @Sendable () -> UInt64) {
        self.nowNanoseconds = nowNanoseconds
    }

    public func now() -> MonotonicInstant {
        MonotonicInstant(nanoseconds: nowNanoseconds())
    }

    public func elapsed(since start: MonotonicInstant) -> PerformanceElapsed {
        start.elapsed(to: now())
    }

    public func startTimer() -> PerformanceTimer {
        PerformanceTimer(clock: self, start: now())
    }

    public static let system = MonotonicClock(nowNanoseconds: {
        let uptime = ProcessInfo.processInfo.systemUptime
        return UInt64(max(0, uptime) * 1_000_000_000.0)
    })
}

// MARK: - PerformanceTimer

/// A started interval anchored to a useful `MonotonicClock`.
public struct PerformanceTimer: Sendable {
    private let clock: MonotonicClock
    public let start: MonotonicInstant

    public init(clock: MonotonicClock = .system) {
        self.clock = clock
        self.start = clock.now()
    }

    public init(clock: MonotonicClock, start: MonotonicInstant) {
        self.clock = clock
        self.start = start
    }

    public func elapsed() -> PerformanceElapsed {
        clock.elapsed(since: start)
    }
}

// MARK: - PerformanceMetric / PerformanceCounter

/// Durable timing metrics surfaced in Diagnostics. Raw values are stable and
/// safe to log; display names are not localized yet (i18n pass later).
public enum PerformanceMetric: String, CaseIterable, Sendable {
    case launchToFirstActive
    case homeFirstContent
    case playbackFirstFrame

    public var displayName: String {
        switch self {
        case .launchToFirstActive: return "App launch to first active"
        case .homeFirstContent: return "Home first content"
        case .playbackFirstFrame: return "Playback first frame"
        }
    }
}

/// Simple monotonic counters surfaced in Diagnostics (no user identifiers).
public enum PerformanceCounter: String, CaseIterable, Sendable {
    case thumbnailCacheHit
    case thumbnailCacheMiss

    public var displayName: String {
        switch self {
        case .thumbnailCacheHit: return "Thumbnail cache hits"
        case .thumbnailCacheMiss: return "Thumbnail cache misses"
        }
    }
}

// MARK: - PerformanceTimingStats

public struct PerformanceTimingStats: Sendable, Equatable {
    public let count: Int
    public let lastMilliseconds: Double
    public let maxMilliseconds: Double
    public let totalMilliseconds: Double

    public init(count: Int, lastMilliseconds: Double, maxMilliseconds: Double, totalMilliseconds: Double) {
        self.count = count
        self.lastMilliseconds = lastMilliseconds
        self.maxMilliseconds = maxMilliseconds
        self.totalMilliseconds = totalMilliseconds
    }

    public var averageMilliseconds: Double {
        count > 0 ? totalMilliseconds / Double(count) : 0
    }
}

// MARK: - PerformanceMetrics

/// Pure value-type metrics container with deterministic summary formatting.
public struct PerformanceMetrics: Sendable, Equatable {
    private var timings: [PerformanceMetric: PerformanceTimingStats] = [:]
    private var counters: [PerformanceCounter: Int] = [:]

    public init() {}

    public mutating func recordTiming(_ metric: PerformanceMetric, milliseconds: Double) {
        let value = max(0, milliseconds)
        let existing = timings[metric]
        timings[metric] = PerformanceTimingStats(
            count: (existing?.count ?? 0) + 1,
            lastMilliseconds: value,
            maxMilliseconds: max(existing?.maxMilliseconds ?? 0, value),
            totalMilliseconds: (existing?.totalMilliseconds ?? 0) + value
        )
    }

    public mutating func recordTiming(_ metric: PerformanceMetric, elapsed: PerformanceElapsed) {
        recordTiming(metric, milliseconds: elapsed.milliseconds)
    }

    public mutating func increment(_ counter: PerformanceCounter, by amount: Int = 1) {
        guard amount > 0 else { return }
        counters[counter, default: 0] += amount
    }

    public func stats(for metric: PerformanceMetric) -> PerformanceTimingStats? {
        timings[metric]
    }

    public func count(for counter: PerformanceCounter) -> Int {
        counters[counter] ?? 0
    }

    /// Concise, deterministic lines for the Diagnostics report. No device or
    /// account identifiers are included.
    public func summaryLines() -> [String] {
        var lines: [String] = []
        for metric in PerformanceMetric.allCases {
            guard let stats = timings[metric] else {
                lines.append("\(metric.displayName): (not recorded)")
                continue
            }
            lines.append(
                "\(metric.displayName): \(Int(stats.lastMilliseconds.rounded())) ms (max \(Int(stats.maxMilliseconds.rounded())) ms, n=\(stats.count))"
            )
        }
        let hits = count(for: .thumbnailCacheHit)
        let misses = count(for: .thumbnailCacheMiss)
        let total = hits + misses
        let hitRate = total > 0 ? Int((Double(hits) / Double(total) * 100).rounded()) : 0
        lines.append("Thumbnail cache lookups: \(hits) hits, \(misses) misses (\(hitRate)%)")
        return lines
    }
}

// MARK: - PerformanceCacheSnapshot

/// Low-cardinality cache counters recorded alongside performance signposts.
/// Deliberately contains only counts and byte sizes (never cache keys/URLs).
public struct PerformanceCacheSnapshot: Sendable, Equatable {
    public let videoMemoryEntries: Int
    public let videoDiskFiles: Int
    public let videoDiskBytes: Int
    public let rydEntries: Int
    public let hlsManifestEntries: Int
    public let thumbnailEntries: Int
    public let thumbnailCostBytes: Int
    public let thumbnailHits: Int
    public let thumbnailMisses: Int

    public init(
        videoMemoryEntries: Int,
        videoDiskFiles: Int,
        videoDiskBytes: Int,
        rydEntries: Int,
        hlsManifestEntries: Int,
        thumbnailEntries: Int,
        thumbnailCostBytes: Int,
        thumbnailHits: Int,
        thumbnailMisses: Int
    ) {
        self.videoMemoryEntries = videoMemoryEntries
        self.videoDiskFiles = videoDiskFiles
        self.videoDiskBytes = videoDiskBytes
        self.rydEntries = rydEntries
        self.hlsManifestEntries = hlsManifestEntries
        self.thumbnailEntries = thumbnailEntries
        self.thumbnailCostBytes = thumbnailCostBytes
        self.thumbnailHits = thumbnailHits
        self.thumbnailMisses = thumbnailMisses
    }

    public var summaryLine: String {
        "video.memory=\(videoMemoryEntries) video.disk=\(videoDiskFiles) video.bytes=\(videoDiskBytes) "
            + "ryd=\(rydEntries) hls=\(hlsManifestEntries) thumbnails=\(thumbnailEntries) "
            + "thumbnail.bytes=\(thumbnailCostBytes) thumbnail.hits=\(thumbnailHits) "
            + "thumbnail.misses=\(thumbnailMisses)"
    }
}

// MARK: - PerformanceMetricsStore

/// Main-actor-isolated metrics sink shared by the app. Tests construct their
/// own store instead of mutating `.shared`.
@MainActor
@Observable
public final class PerformanceMetricsStore {
    public static let shared = PerformanceMetricsStore()

    public private(set) var metrics = PerformanceMetrics()

    public init() {}

    public func recordTiming(_ metric: PerformanceMetric, elapsed: PerformanceElapsed) {
        metrics.recordTiming(metric, elapsed: elapsed)
    }

    public func recordTiming(_ metric: PerformanceMetric, milliseconds: Double) {
        metrics.recordTiming(metric, milliseconds: milliseconds)
    }

    public func increment(_ counter: PerformanceCounter, by amount: Int = 1) {
        metrics.increment(counter, by: amount)
    }

    public func reset() {
        metrics = PerformanceMetrics()
    }
}
