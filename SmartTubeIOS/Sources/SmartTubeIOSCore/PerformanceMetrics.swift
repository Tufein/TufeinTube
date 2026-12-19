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
    /// TOS embed load: first bridge-script message (`ping`) to the first
    /// "ready" bridge message of a load generation. Recorded by
    /// `PerformanceSignposts.recordTOSEmbedReady`. Deliberately has no
    /// `PerformanceBudget` case yet: there is no agreed threshold, and the
    /// store + summary-line recording below is the measurable output of this
    /// slice (see TOSPlayerViewModel+WebBridge.swift).
    case tosEmbedReady

    public var displayName: String {
        switch self {
        case .launchToFirstActive: return "App launch to first active"
        case .homeFirstContent: return "Home first content"
        case .playbackFirstFrame: return "Playback first frame"
        case .tosEmbedReady: return "TOS embed ready"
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
        totalMilliseconds / Double(Swift.max(count, 1))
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

// MARK: - Performance budgets (ENG-04 / S6)
//
// Pure evaluator for the Definition-of-Awesome performance budgets. Inputs are
// values the app already records (see `PerformanceBudgetInput`); no device
// identifiers, account data or new tracking are involved. `.noData` means the
// budget has not been measured (yet) and must never render as a failure.

/// Budgets evaluated in Diagnostics. Thresholds live in
/// `PerformanceBudgetEvaluator` (one definition per threshold).
public enum PerformanceBudget: String, CaseIterable, Identifiable, Sendable {
    case coldStart
    case homeFirstContent
    case playbackFirstFrame
    case thumbnailHitRatio

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .coldStart: return "Cold start"
        case .homeFirstContent: return "Home first content"
        case .playbackFirstFrame: return "Playback first frame (warm)"
        case .thumbnailHitRatio: return "Thumbnail cache hit ratio"
        }
    }
}

/// Per-budget outcome. `noData` is deliberately distinct from `overBudget`.
public enum PerformanceBudgetStatus: CaseIterable, Sendable {
    case withinBudget
    case overBudget
    case noData

    public var displayLabel: String {
        switch self {
        case .withinBudget: return "Within budget"
        case .overBudget: return "Over budget"
        case .noData: return "No data"
        }
    }

    /// Stable tag used in the exported (redacted) diagnostics report.
    public var reportTag: String {
        switch self {
        case .withinBudget: return "WITHIN BUDGET"
        case .overBudget: return "OVER BUDGET"
        case .noData: return "NO DATA"
        }
    }
}

/// One evaluated budget: status plus deterministic measured/budget text.
public struct PerformanceBudgetResult: Sendable, Equatable, Identifiable {
    public let budget: PerformanceBudget
    public let status: PerformanceBudgetStatus
    public let measuredText: String
    public let budgetText: String

    public init(
        budget: PerformanceBudget,
        status: PerformanceBudgetStatus,
        measuredText: String,
        budgetText: String
    ) {
        self.budget = budget
        self.status = status
        self.measuredText = measuredText
        self.budgetText = budgetText
    }

    public var id: PerformanceBudget { budget }

    /// Deterministic single line for the diagnostics report, e.g.
    /// `Cold start: WITHIN BUDGET — measured 1.25 s, budget ≤ 2.50 s`.
    public var summaryLine: String {
        "\(budget.title): \(status.reportTag) — measured \(measuredText), budget \(budgetText)"
    }
}

/// Sanitized evaluator input: the last recorded sample per timing metric plus
/// thumbnail cache hit/miss counters. Negative/non-finite values are treated
/// as "not recorded" / zero so formatting stays deterministic.
public struct PerformanceBudgetInput: Sendable, Equatable {
    public let launchToFirstActiveMilliseconds: Double?
    public let homeFirstContentMilliseconds: Double?
    public let playbackFirstFrameMilliseconds: Double?
    public let thumbnailHits: Int
    public let thumbnailMisses: Int

    public init(
        launchToFirstActiveMilliseconds: Double?,
        homeFirstContentMilliseconds: Double?,
        playbackFirstFrameMilliseconds: Double?,
        thumbnailHits: Int = 0,
        thumbnailMisses: Int = 0
    ) {
        self.launchToFirstActiveMilliseconds = Self.sanitized(launchToFirstActiveMilliseconds)
        self.homeFirstContentMilliseconds = Self.sanitized(homeFirstContentMilliseconds)
        self.playbackFirstFrameMilliseconds = Self.sanitized(playbackFirstFrameMilliseconds)
        self.thumbnailHits = Swift.max(0, thumbnailHits)
        self.thumbnailMisses = Swift.max(0, thumbnailMisses)
    }

    /// Builds input from recorded metrics. When the metrics counters are
    /// still zero, thumbnail counters fall back to the cache snapshot (the
    /// two record the same lookups; they are never summed).
    public init(metrics: PerformanceMetrics, cacheSnapshot: PerformanceCacheSnapshot? = nil) {
        let hits = metrics.count(for: .thumbnailCacheHit)
        let misses = metrics.count(for: .thumbnailCacheMiss)
        let useSnapshot = hits + misses == 0
        self.init(
            launchToFirstActiveMilliseconds: metrics.stats(for: .launchToFirstActive)?.lastMilliseconds,
            homeFirstContentMilliseconds: metrics.stats(for: .homeFirstContent)?.lastMilliseconds,
            playbackFirstFrameMilliseconds: metrics.stats(for: .playbackFirstFrame)?.lastMilliseconds,
            thumbnailHits: useSnapshot ? cacheSnapshot?.thumbnailHits ?? 0 : hits,
            thumbnailMisses: useSnapshot ? cacheSnapshot?.thumbnailMisses ?? 0 : misses)
    }

    private static func sanitized(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return Swift.max(0, value)
    }
}

/// Stateless budget evaluator. Timing budgets compare the *last* recorded
/// sample (the summary lines still expose max/n): one transient spike must
/// not fail the dashboard for the rest of the session.
public enum PerformanceBudgetEvaluator {
    /// Cold start (launch → first active) budget from TUFEIN-2.0-ROADMAP:
    /// ≤ 2.5 s on a warm network.
    public static let coldStartBudgetMilliseconds: Double = 2500

    /// Home first content uses the same 2.5 s window: the roadmap budget is
    /// "cold start to interactive Home", and the recorded sample spans fetch
    /// start → first content, so the fetch alone must fit the window to leave
    /// headroom for launch overhead.
    public static let homeFirstContentBudgetMilliseconds: Double = 2500

    /// First-frame budget is the documented ≤ 4 s *warm* target. Recorded
    /// samples do not distinguish warm from cold (≤ 7 s) starts, so results
    /// are labelled "(warm)" and a slow cold start may read as over budget.
    public static let playbackFirstFrameWarmBudgetMilliseconds: Double = 4000

    /// Thumbnail hit-ratio target: ≥ 50% hits. Rationale: every distinct
    /// thumbnail must miss once, so 50% is the floor at which repeat views
    /// (revisits, scrolling back) at least match first loads — the cache is
    /// then serving at least half of all lookups. A stricter target would
    /// flag normal first-scroll behaviour.
    public static let thumbnailHitRatioTargetPercent: Double = 50

    /// Minimum lookups before the hit ratio is judged at all. Below this the
    /// sample is too small (e.g. a fresh feed is all first-load misses) and
    /// the budget reads `.noData`, never a failure.
    public static let thumbnailHitRatioMinimumLookups: Int = 20

    public static func evaluate(_ input: PerformanceBudgetInput) -> [PerformanceBudgetResult] {
        [
            timingResult(
                budget: .coldStart,
                milliseconds: input.launchToFirstActiveMilliseconds,
                budgetMilliseconds: coldStartBudgetMilliseconds),
            timingResult(
                budget: .homeFirstContent,
                milliseconds: input.homeFirstContentMilliseconds,
                budgetMilliseconds: homeFirstContentBudgetMilliseconds),
            timingResult(
                budget: .playbackFirstFrame,
                milliseconds: input.playbackFirstFrameMilliseconds,
                budgetMilliseconds: playbackFirstFrameWarmBudgetMilliseconds),
            thumbnailResult(input),
        ]
    }

    public static func evaluate(
        metrics: PerformanceMetrics,
        cacheSnapshot: PerformanceCacheSnapshot? = nil
    ) -> [PerformanceBudgetResult] {
        evaluate(PerformanceBudgetInput(metrics: metrics, cacheSnapshot: cacheSnapshot))
    }

    private static func timingResult(
        budget: PerformanceBudget,
        milliseconds: Double?,
        budgetMilliseconds: Double
    ) -> PerformanceBudgetResult {
        let budgetText = "≤ \(formatSeconds(milliseconds: budgetMilliseconds)) s"
        guard let milliseconds else {
            return PerformanceBudgetResult(
                budget: budget,
                status: .noData,
                measuredText: "Not recorded",
                budgetText: budgetText)
        }
        return PerformanceBudgetResult(
            budget: budget,
            status: milliseconds <= budgetMilliseconds ? .withinBudget : .overBudget,
            measuredText: "\(formatSeconds(milliseconds: milliseconds)) s",
            budgetText: budgetText)
    }

    private static func thumbnailResult(_ input: PerformanceBudgetInput) -> PerformanceBudgetResult {
        let budgetText = "≥ \(Int(thumbnailHitRatioTargetPercent))% hit ratio"
        let total = input.thumbnailHits + input.thumbnailMisses
        guard total > 0 else {
            return PerformanceBudgetResult(
                budget: .thumbnailHitRatio,
                status: .noData,
                measuredText: "No lookups recorded",
                budgetText: budgetText)
        }
        let percent = Int((Double(input.thumbnailHits) / Double(total) * 100).rounded())
        let measuredText = "\(percent)% hit (\(input.thumbnailHits)/\(total) lookups)"
        guard total >= thumbnailHitRatioMinimumLookups else {
            return PerformanceBudgetResult(
                budget: .thumbnailHitRatio,
                status: .noData,
                measuredText: measuredText,
                budgetText: budgetText)
        }
        let hitPercent = Double(input.thumbnailHits) / Double(total) * 100
        return PerformanceBudgetResult(
            budget: .thumbnailHitRatio,
            status: hitPercent >= thumbnailHitRatioTargetPercent ? .withinBudget : .overBudget,
            measuredText: measuredText,
            budgetText: budgetText)
    }

    private static func formatSeconds(milliseconds: Double) -> String {
        String(format: "%.2f", milliseconds / 1000)
    }
}
