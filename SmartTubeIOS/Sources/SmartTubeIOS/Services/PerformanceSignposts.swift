import Foundation
import Observation
import SmartTubeIOSCore

#if canImport(os)
import os
#endif

// MARK: - TOSEmbedLoadTiming (ENG-04)

/// Generation-guarded start/end pairing for one TOS embed load.
///
/// `begin` anchors the first start of a generation and ignores repeats
/// (the bridge script posts `ping` from every frame, and a future
/// `loadEmbed` hook may anchor even earlier). `finish` always consumes the
/// anchor and only hands it back for a genuine `!isReady → ready`
/// transition, mirroring the capture-once guards (`embedFrameInfo`,
/// `hasReceivedFirstTick`): a stuck-buffering iframe reload re-posts
/// "ready" while `isReady` stayed true and must not double-record, while a
/// reconnect reload resets `isReady` in TOSPlayerViewModel and legitimately
/// starts a new generation. Pure value type — no clock or store access — so
/// the guard is unit-testable without a WKWebView.
struct TOSEmbedLoadTiming: Equatable, Sendable {
    private(set) var pendingStart: MonotonicInstant?

    /// Anchors the pending generation; the first anchor wins.
    mutating func begin(at instant: MonotonicInstant) {
        guard pendingStart == nil else { return }
        pendingStart = instant
    }

    /// Ends the pending generation. Returns the anchored start only when
    /// `isNewReadyTransition` is true; false (a repeat "ready" for the same
    /// load) discards the anchor and records nothing.
    mutating func finish(isNewReadyTransition: Bool) -> MonotonicInstant? {
        let start = pendingStart
        pendingStart = nil
        guard isNewReadyTransition else { return nil }
        return start
    }
}

// MARK: - PerformanceSignposts (ENG-04)
//
// UI-layer instrumentation facade: records monotonic timings into the shared
// Core metrics store, emits OSSignposter events (Points of Interest) and writes
// concise os.Logger diagnostics. Contains only durations/counts — never video
// IDs, URLs, tokens or other user data.

@MainActor
@Observable
public final class PerformanceSignposts {
    public static let shared = PerformanceSignposts()

    private let clock: MonotonicClock
    private let store: PerformanceMetricsStore
    #if canImport(os)
    private let logger: Logger
    private let signposter: OSSignposter
    #endif
    private var appLaunchInstant: MonotonicInstant?
    private var firstActiveRecorded = false

    /// Latest cache-counter snapshot recorded with a signpost/log event.
    public private(set) var latestCacheSnapshot: PerformanceCacheSnapshot?

    public init(
        clock: MonotonicClock = .system,
        store: PerformanceMetricsStore = .shared,
        subsystem: String = appSubsystem
    ) {
        self.clock = clock
        self.store = store
        #if canImport(os)
        self.logger = Logger(subsystem: subsystem, category: "Performance")
        self.signposter = OSSignposter(subsystem: subsystem, category: .pointsOfInterest)
        #endif
    }

    /// Current in-memory performance summary (for Diagnostics/Service Health).
    public var metrics: PerformanceMetrics {
        store.metrics
    }

    // MARK: - Clock helpers

    public func now() -> MonotonicInstant {
        clock.now()
    }

    public func elapsed(since start: MonotonicInstant) -> PerformanceElapsed {
        clock.elapsed(since: start)
    }

    // MARK: - App launch / first active

    public func markAppLaunch() {
        guard appLaunchInstant == nil else { return }
        appLaunchInstant = clock.now()
        #if canImport(os)
        signposter.emitEvent("AppLaunch")
        logger.debug("[perf] app launch marked")
        #endif
    }

    public func markFirstActive() {
        guard let start = appLaunchInstant, !firstActiveRecorded else { return }
        firstActiveRecorded = true
        let elapsed = clock.elapsed(since: start)
        store.recordTiming(.launchToFirstActive, elapsed: elapsed)
        #if canImport(os)
        signposter.emitEvent("FirstActive")
        logger.notice("[perf] launchToFirstActive=\(elapsed.millisecondsRounded, privacy: .public) ms")
        #endif
    }

    // MARK: - Playback

    @discardableResult
    public func recordPlaybackFirstFrame(
        since start: MonotonicInstant,
        streamType: String = "unknown"
    ) -> PerformanceElapsed {
        let elapsed = clock.elapsed(since: start)
        store.recordTiming(.playbackFirstFrame, elapsed: elapsed)
        #if canImport(os)
        signposter.emitEvent("PlaybackFirstFrame")
        logger.notice(
            "[perf] playbackFirstFrame=\(elapsed.millisecondsRounded, privacy: .public) ms stream=\(streamType, privacy: .public)"
        )
        #endif
        return elapsed
    }

    /// Records one TOS embed load (bridge `ping` → first `ready`).
    /// Generation guarding lives in `TOSEmbedLoadTiming` (WebBridge side);
    /// this recorder is intentionally dumb so tests can drive it directly.
    @discardableResult
    public func recordTOSEmbedReady(since start: MonotonicInstant) -> PerformanceElapsed {
        let elapsed = clock.elapsed(since: start)
        store.recordTiming(.tosEmbedReady, elapsed: elapsed)
        #if canImport(os)
        signposter.emitEvent("TOSEmbedReady")
        logger.notice("[perf] tosEmbedReady=\(elapsed.millisecondsRounded, privacy: .public) ms")
        #endif
        return elapsed
    }

    // MARK: - Thumbnail cache

    public func recordThumbnailCacheLookup(hit: Bool) {
        store.increment(hit ? .thumbnailCacheHit : .thumbnailCacheMiss)
        #if canImport(os)
        if hit {
            signposter.emitEvent("ThumbnailCacheHit")
        } else {
            signposter.emitEvent("ThumbnailCacheMiss")
        }
        #endif
    }

    // MARK: - Cache stats

    public func recordCacheStats(_ snapshot: PerformanceCacheSnapshot) {
        latestCacheSnapshot = snapshot
        #if canImport(os)
        signposter.emitEvent("CacheStats")
        logger.notice("[perf] cache \(snapshot.summaryLine, privacy: .public)")
        #endif
    }
}
