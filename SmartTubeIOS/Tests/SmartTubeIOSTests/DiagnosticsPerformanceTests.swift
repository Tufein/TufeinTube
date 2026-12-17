import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

// MARK: - Helpers

private final class TestClockBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64

    init(_ value: UInt64 = 0) {
        self.value = value
    }

    var now: UInt64 {
        lock.withLock { value }
    }

    func advance(by nanoseconds: UInt64) {
        lock.withLock { value &+= nanoseconds }
    }
}

private final class DiagnosticsGatewayTestState: @unchecked Sendable {
    private let lock = NSLock()
    private var summary: DiagnosticsCacheSummary
    private var clearCalls = 0

    init(summary: DiagnosticsCacheSummary) {
        self.summary = summary
    }

    var currentSummary: DiagnosticsCacheSummary {
        lock.withLock { summary }
    }

    var clearCount: Int {
        lock.withLock { clearCalls }
    }

    func markCleared(empty: DiagnosticsCacheSummary) {
        lock.withLock {
            clearCalls += 1
            summary = empty
        }
    }
}

private func makeCacheSummary(
    videoMemoryEntries: Int = 3,
    videoDiskFiles: Int = 2,
    videoDiskBytes: Int = 4096,
    videoDiskMaxBytes: Int = 20 * 1024 * 1024,
    rydEntries: Int = 1,
    rydMaxEntries: Int = 500,
    hlsEntries: Int = 2,
    hlsMaxEntries: Int = 30,
    thumbnailEntries: Int = 4,
    thumbnailCostBytes: Int = 8192,
    thumbnailHits: Int = 5,
    thumbnailMisses: Int = 2,
    thumbnailCountLimit: Int = 400,
    thumbnailCostLimit: Int = 120 * 1024 * 1024
) -> DiagnosticsCacheSummary {
    DiagnosticsCacheSummary(
        videoMemoryEntries: videoMemoryEntries,
        videoDiskFiles: videoDiskFiles,
        videoDiskBytes: videoDiskBytes,
        videoDiskMaxBytes: videoDiskMaxBytes,
        rydEntries: rydEntries,
        rydMaxEntries: rydMaxEntries,
        hlsEntries: hlsEntries,
        hlsMaxEntries: hlsMaxEntries,
        thumbnailEntries: thumbnailEntries,
        thumbnailCostBytes: thumbnailCostBytes,
        thumbnailHitCount: thumbnailHits,
        thumbnailMissCount: thumbnailMisses,
        thumbnailCountLimit: thumbnailCountLimit,
        thumbnailCostLimit: thumbnailCostLimit)
}

// MARK: - Redactor tests

@Suite("Diagnostics redactor extended (ENG-03)")
struct DiagnosticsRedactorExtendedTests {

    @Test("Redacts tokeninfo, SAPISIDHASH, cookies, MultiBearer and JSON token fields")
    func redactsExtendedSecrets() {
        let input = """
            [cookies] tokeninfo={"access_token":"json-secret","refresh_token":"refresh-secret"}
            Authorization: SAPISIDHASH 1700000000_deadbeef
            Cookie: SAPISID=cookie-secret; HSID=hsid-secret
            Set-Cookie: __Secure-3PSID=psid-secret; Path=/
            Authorization: MultiBearer mb-token:12345
            sapisid=sapisid-secret
            normal=value
            """
        let output = DiagnosticsRedactor.redact(input)
        for secret in [
            "json-secret", "refresh-secret", "deadbeef", "cookie-secret", "hsid-secret",
            "psid-secret", "mb-token", "sapisid-secret",
        ] {
            #expect(!output.contains(secret), "Secret \(secret) leaked: \(output)")
        }
        #expect(output.contains("normal=value"))
        #expect(output.contains("[REDACTED]"))
    }

    @Test("Bearer tokeninfo URL query is redacted")
    func redactsTokeninfoQuery() {
        let input = "GET https://www.googleapis.com/oauth2/v3/tokeninfo?access_token=ya29.secret"
        let output = DiagnosticsRedactor.redact(input)
        #expect(!output.contains("ya29.secret"))
        #expect(output.contains("[REDACTED]"))
    }
}

// MARK: - Performance metrics & clock

@Suite("Performance metrics and monotonic clock (ENG-04)")
@MainActor
struct PerformanceMetricsTests {

    @Test("Elapsed math is monotonic and handles backwards/negative inputs")
    func elapsedMath() {
        let box = TestClockBox(1_000_000)
        let clock = MonotonicClock(nowNanoseconds: { box.now })
        let timer = clock.startTimer()
        box.advance(by: 1_250_000_000)

        let elapsed = timer.elapsed()
        #expect(elapsed.nanoseconds == 1_250_000_000)
        #expect(abs(elapsed.milliseconds - 1250.0) < 0.0001)
        #expect(abs(elapsed.seconds - 1.25) < 0.000001)
        #expect(elapsed.millisecondsRounded == 1250)

        let later = MonotonicInstant(nanoseconds: 5_000)
        let earlier = MonotonicInstant(nanoseconds: 1_000)
        #expect(later.elapsed(to: earlier).nanoseconds == 0)
        #expect(earlier.elapsed(to: later).nanoseconds == 4_000)
        #expect(PerformanceElapsed(milliseconds: 12.5).nanoseconds == 12_500_000)
        #expect(PerformanceElapsed(milliseconds: -5).nanoseconds == 0)
    }

    @Test("Metrics aggregate count, max, average and deterministic summary lines")
    func metricsSummary() {
        var metrics = PerformanceMetrics()
        metrics.recordTiming(.playbackFirstFrame, milliseconds: 900)
        metrics.recordTiming(.playbackFirstFrame, milliseconds: 1500)
        metrics.increment(.thumbnailCacheHit, by: 3)
        metrics.increment(.thumbnailCacheMiss)
        metrics.increment(.thumbnailCacheMiss, by: 0)

        let stats = metrics.stats(for: .playbackFirstFrame)
        #expect(stats?.count == 2)
        #expect(stats?.lastMilliseconds == 1500)
        #expect(stats?.maxMilliseconds == 1500)
        #expect(stats?.averageMilliseconds == 1200)
        #expect(metrics.count(for: .thumbnailCacheHit) == 3)
        #expect(metrics.count(for: .thumbnailCacheMiss) == 1)

        let lines = metrics.summaryLines()
        #expect(lines.contains { $0.contains("Playback first frame: 1500 ms") })
        #expect(lines.contains { $0.contains("App launch to first active: (not recorded)") })
        #expect(lines.contains { $0.contains("3 hits, 1 misses (75%)") })
    }

    @Test("PerformanceSignposts records launch, playback and thumbnail metrics in injected store")
    func signpostsRecordIntoInjectedStore() {
        let box = TestClockBox()
        let clock = MonotonicClock(nowNanoseconds: { box.now })
        let store = PerformanceMetricsStore()
        let signposts = PerformanceSignposts(clock: clock, store: store, subsystem: "test.performance")

        signposts.markAppLaunch()
        box.advance(by: 250_000_000)
        signposts.markFirstActive()
        box.advance(by: 100_000_000)
        signposts.markFirstActive()  // idempotent — first active recorded once

        #expect(store.metrics.stats(for: .launchToFirstActive)?.lastMilliseconds == 250)
        #expect(store.metrics.stats(for: .launchToFirstActive)?.count == 1)

        let playbackStart = signposts.now()
        box.advance(by: 800_000_000)
        let elapsed = signposts.recordPlaybackFirstFrame(since: playbackStart, streamType: "primaryHLS")
        #expect(elapsed.millisecondsRounded == 800)
        #expect(store.metrics.stats(for: .playbackFirstFrame)?.lastMilliseconds == 800)

        signposts.recordThumbnailCacheLookup(hit: true)
        signposts.recordThumbnailCacheLookup(hit: false)
        #expect(store.metrics.count(for: .thumbnailCacheHit) == 1)
        #expect(store.metrics.count(for: .thumbnailCacheMiss) == 1)

        let snapshot = makeCacheSummary().performanceSnapshot
        signposts.recordCacheStats(snapshot)
        #expect(signposts.latestCacheSnapshot == snapshot)
        #expect(snapshot.summaryLine.contains("video.memory=3"))
        #expect(snapshot.summaryLine.contains("thumbnail.hits=5"))
    }
}

// MARK: - Cache stats and clearing

@Suite("Cache stats and clearing (ENG-03)")
struct CacheStatsAndClearingTests {

    @Test("HLS manifest cache exposes stats and clears all entries")
    func hlsManifestCacheStatsAndClear() {
        var cache = HLSManifestCache()
        #expect(cache.stats().count == 0)

        cache.store([1080: URL(string: "https://example.com/1080.m3u8")!], for: "v1")
        cache.store([720: URL(string: "https://example.com/720.m3u8")!], for: "v2")
        let stats = cache.stats()
        #expect(stats.count == 2)
        #expect(stats.maxEntries == HLSManifestCache.maxEntries)
        #expect(stats.ttl == HLSManifestCache.ttl)
        #expect(cache.variants(for: "v1") != nil)

        cache.invalidate(for: "v1")
        #expect(cache.stats().count == 1)
        cache.clearAll()
        #expect(cache.stats().count == 0)
        #expect(cache.variants(for: "v2") == nil)
    }

    @Test("Thumbnail cache tracks hits, misses, cost and clear")
    func thumbnailCacheStatsAndClear() {
        let cache = ThumbnailImageCache(countLimit: 10, totalCostLimit: 10_000_000)
        let url = URL(string: "https://example.com/thumb.jpg")!
        #expect(cache.image(for: url) == nil)

        #if canImport(AppKit)
        let image = NSImage(size: NSSize(width: 8, height: 8))
        #elseif canImport(UIKit)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in }
        #endif
        cache.insert(image, for: url)
        #expect(cache.image(for: url) != nil)

        var stats = cache.stats()
        #expect(stats.entryCount == 1)
        #expect(stats.totalCostBytes > 0)
        #expect(stats.hitCount == 1)
        #expect(stats.missCount == 1)
        #expect(stats.insertionCount == 1)
        #expect(stats.countLimit == 10)
        #expect(stats.totalCostLimit == 10_000_000)

        cache.clear()
        stats = cache.stats()
        #expect(stats.entryCount == 0)
        #expect(stats.totalCostBytes == 0)
        #expect(cache.image(for: url) == nil)
    }
}

// MARK: - Diagnostics report & cache gateway

@Suite("Diagnostics report and cache management (ENG-03)")
@MainActor
struct DiagnosticsReportTests {

    @Test("Report includes memory footprint, performance, cache counts and redacts secrets")
    func reportCompositionAndRedaction() {
        let summary = makeCacheSummary()
        let snapshot = DiagnosticsReportSnapshot(
            generatedAt: Date(timeIntervalSince1970: 0),
            appVersion: "2.0.0 (7)",
            osVersion: "Test OS 1.0",
            logSubsystem: "test.subsystem",
            analyticsDisabled: false,
            themeName: "dark",
            appLockEnabled: true,
            logText: """
                Authorization: Bearer top.secret.token
                access_token=json-secret
                Cookie: SAPISID=cookie-secret
                normal log line
                """,
            logError: nil,
            memoryFootprintBytes: 32 * 1024 * 1024,
            cacheSummary: summary,
            performanceLines: ["App launch to first active: 120 ms (max 120 ms, n=1)"])

        let report = DiagnosticsReportBuilder.build(snapshot: snapshot)
        #expect(report.contains("Memory Footprint: 32.0 MB"))
        #expect(report.contains("App launch to first active: 120 ms"))
        #expect(report.contains("Video cache: 3 memory entries"))
        #expect(report.contains("Thumbnail cache: 4 images"))
        #expect(report.contains("Analytics & Crash Reporting: Enabled"))
        #expect(report.contains("normal log line"))
        #expect(!report.contains("top.secret.token"))
        #expect(!report.contains("json-secret"))
        #expect(!report.contains("cookie-secret"))

        let missingFootprint = DiagnosticsReportSnapshot(
            generatedAt: Date(timeIntervalSince1970: 0), appVersion: "1", osVersion: "OS",
            logSubsystem: "s", analyticsDisabled: true, themeName: "dark", appLockEnabled: false,
            logText: "", logError: nil, memoryFootprintBytes: nil, cacheSummary: nil,
            performanceLines: [])
        #expect(DiagnosticsReportBuilder.build(snapshot: missingFootprint).contains("Memory Footprint: Unavailable"))
    }

    @Test("prepareReport caches report, collects cache stats and clearCaches routes through gateway")
    func prepareReportAndClearCaches() async {
        let initial = makeCacheSummary()
        let empty = makeCacheSummary(
            videoMemoryEntries: 0, videoDiskFiles: 0, videoDiskBytes: 0, rydEntries: 0,
            hlsEntries: 0, thumbnailEntries: 0, thumbnailCostBytes: 0, thumbnailHits: 5,
            thumbnailMisses: 2)
        let state = DiagnosticsGatewayTestState(summary: initial)
        let gateway = DiagnosticsCacheGateway(
            summary: { state.currentSummary },
            clear: { state.markCleared(empty: empty) })

        let clock = MonotonicClock(nowNanoseconds: { 0 })
        let store = PerformanceMetricsStore()
        store.recordTiming(.playbackFirstFrame, milliseconds: 950)
        let signposts = PerformanceSignposts(clock: clock, store: store, subsystem: "test.diagnostics")
        let service = DiagnosticsService(
            memoryFootprintProvider: { 64 * 1024 * 1024 },
            cacheGateway: gateway,
            performanceSignposts: signposts)

        var settings = AppSettings()
        settings.disableAnalytics = true
        await service.prepareReport(settings: settings, generatedAt: Date(timeIntervalSince1970: 0))

        #expect(service.reportText.contains("Memory Footprint: 64.0 MB"))
        #expect(service.reportText.contains("Playback first frame: 950 ms"))
        #expect(service.reportText.contains("Video cache: 3 memory entries"))
        #expect(service.cacheSummary == initial)
        #expect(service.memoryFootprintBytes == 64 * 1024 * 1024)
        #expect(signposts.latestCacheSnapshot == initial.performanceSnapshot)
        #expect(service.performanceSummaryLines.contains { $0.contains("Playback first frame: 950 ms") })

        await service.clearCaches()
        #expect(state.clearCount == 1)
        #expect(service.cacheSummary == empty)
        #expect(service.cacheStatus?.contains("Cleared") == true)
        #expect(service.reportRevision == 1)
        #expect(signposts.latestCacheSnapshot == empty.performanceSnapshot)
    }
}
