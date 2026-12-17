import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Helpers

private func budgetResult(
    _ results: [PerformanceBudgetResult],
    _ budget: PerformanceBudget
) -> PerformanceBudgetResult? {
    results.first { $0.budget == budget }
}

private func makeBudgetSnapshot(thumbnailHits: Int, thumbnailMisses: Int) -> PerformanceCacheSnapshot {
    PerformanceCacheSnapshot(
        videoMemoryEntries: 0,
        videoDiskFiles: 0,
        videoDiskBytes: 0,
        rydEntries: 0,
        hlsManifestEntries: 0,
        thumbnailEntries: 0,
        thumbnailCostBytes: 0,
        thumbnailHits: thumbnailHits,
        thumbnailMisses: thumbnailMisses)
}

private func makeBudgetCacheSummary(
    thumbnailHits: Int,
    thumbnailMisses: Int
) -> DiagnosticsCacheSummary {
    DiagnosticsCacheSummary(
        videoMemoryEntries: 0,
        videoDiskFiles: 0,
        videoDiskBytes: 0,
        videoDiskMaxBytes: 20 * 1024 * 1024,
        rydEntries: 0,
        rydMaxEntries: 500,
        hlsEntries: 0,
        hlsMaxEntries: 30,
        thumbnailEntries: 0,
        thumbnailCostBytes: 0,
        thumbnailHitCount: thumbnailHits,
        thumbnailMissCount: thumbnailMisses,
        thumbnailCountLimit: 400,
        thumbnailCostLimit: 120 * 1024 * 1024)
}

// MARK: - Evaluator

@Suite("Performance budget evaluator (ENG-04)")
struct PerformanceBudgetEvaluatorTests {

    @Test("Empty input is all no-data and never a failure")
    func emptyInputIsNoData() {
        let results = PerformanceBudgetEvaluator.evaluate(
            PerformanceBudgetInput(
                launchToFirstActiveMilliseconds: nil,
                homeFirstContentMilliseconds: nil,
                playbackFirstFrameMilliseconds: nil))

        #expect(results.count == PerformanceBudget.allCases.count)
        #expect(results.allSatisfy { $0.status == .noData })
        #expect(!results.contains { $0.status == .overBudget })

        let coldStart = budgetResult(results, .coldStart)
        #expect(coldStart?.measuredText == "Not recorded")
        #expect(coldStart?.budgetText == "≤ 2.50 s")
        #expect(coldStart?.summaryLine == "Cold start: NO DATA — measured Not recorded, budget ≤ 2.50 s")

        let thumbnail = budgetResult(results, .thumbnailHitRatio)
        #expect(thumbnail?.measuredText == "No lookups recorded")
        #expect(thumbnail?.budgetText == "≥ 50% hit ratio")
    }

    @Test("Cold start budget is 2.5 s with an inclusive boundary")
    func coldStartBoundaries() {
        func evaluate(_ milliseconds: Double?) -> PerformanceBudgetResult? {
            budgetResult(
                PerformanceBudgetEvaluator.evaluate(
                    PerformanceBudgetInput(
                        launchToFirstActiveMilliseconds: milliseconds,
                        homeFirstContentMilliseconds: nil,
                        playbackFirstFrameMilliseconds: nil)),
                .coldStart)
        }

        #expect(evaluate(1250)?.status == .withinBudget)
        #expect(evaluate(1250)?.measuredText == "1.25 s")
        #expect(evaluate(2500)?.status == .withinBudget)
        #expect(evaluate(2501)?.status == .overBudget)
        #expect(evaluate(3200)?.measuredText == "3.20 s")
        #expect(evaluate(3200)?.summaryLine == "Cold start: OVER BUDGET — measured 3.20 s, budget ≤ 2.50 s")
    }

    @Test("Home and warm playback budgets use their documented windows")
    func homeAndPlaybackBounds() {
        let within = PerformanceBudgetEvaluator.evaluate(
            PerformanceBudgetInput(
                launchToFirstActiveMilliseconds: 1000,
                homeFirstContentMilliseconds: 2400,
                playbackFirstFrameMilliseconds: 4000))
        #expect(budgetResult(within, .homeFirstContent)?.status == .withinBudget)
        #expect(budgetResult(within, .playbackFirstFrame)?.status == .withinBudget)
        #expect(budgetResult(within, .playbackFirstFrame)?.budgetText == "≤ 4.00 s")

        let over = PerformanceBudgetEvaluator.evaluate(
            PerformanceBudgetInput(
                launchToFirstActiveMilliseconds: 1000,
                homeFirstContentMilliseconds: 2501,
                playbackFirstFrameMilliseconds: 4001))
        #expect(budgetResult(over, .homeFirstContent)?.status == .overBudget)
        #expect(budgetResult(over, .playbackFirstFrame)?.status == .overBudget)
        #expect(
            budgetResult(over, .playbackFirstFrame)?.summaryLine
                == "Playback first frame (warm): OVER BUDGET — measured 4.00 s, budget ≤ 4.00 s")
    }

    @Test("Thumbnail hit ratio needs a minimum sample, then 50% decides")
    func thumbnailHitRatioEdges() {
        func evaluate(hits: Int, misses: Int) -> PerformanceBudgetResult? {
            budgetResult(
                PerformanceBudgetEvaluator.evaluate(
                    PerformanceBudgetInput(
                        launchToFirstActiveMilliseconds: nil,
                        homeFirstContentMilliseconds: nil,
                        playbackFirstFrameMilliseconds: nil,
                        thumbnailHits: hits,
                        thumbnailMisses: misses)),
                .thumbnailHitRatio)
        }

        // Zero lookups and undersized samples are no-data, never failures —
        // even at 100% (a fresh feed has not proven anything yet).
        #expect(evaluate(hits: 0, misses: 0)?.status == .noData)
        #expect(evaluate(hits: 7, misses: 0)?.status == .noData)
        #expect(evaluate(hits: 7, misses: 0)?.measuredText == "100% hit (7/7 lookups)")

        // Exactly at the target and minimum sample: within budget.
        #expect(evaluate(hits: 10, misses: 10)?.status == .withinBudget)
        #expect(evaluate(hits: 10, misses: 10)?.measuredText == "50% hit (10/20 lookups)")

        // Just below target with enough samples: over budget.
        #expect(evaluate(hits: 9, misses: 11)?.status == .overBudget)
        #expect(evaluate(hits: 9, misses: 11)?.measuredText == "45% hit (9/20 lookups)")

        #expect(evaluate(hits: 18, misses: 3)?.status == .withinBudget)
        #expect(evaluate(hits: 0, misses: 40)?.status == .overBudget)
        #expect(evaluate(hits: 0, misses: 40)?.measuredText == "0% hit (0/40 lookups)")

        // Negative counters are clamped rather than producing nonsense ratios.
        #expect(evaluate(hits: -5, misses: -1)?.status == .noData)
    }

    @Test("Formatting is deterministic across repeated evaluations")
    func formattingDeterminism() {
        let input = PerformanceBudgetInput(
            launchToFirstActiveMilliseconds: 1840,
            homeFirstContentMilliseconds: nil,
            playbackFirstFrameMilliseconds: 3950,
            thumbnailHits: 15,
            thumbnailMisses: 5)

        let first = PerformanceBudgetEvaluator.evaluate(input)
        let second = PerformanceBudgetEvaluator.evaluate(input)

        #expect(first == second)
        #expect(first.map(\.summaryLine) == second.map(\.summaryLine))
        #expect(
            first.map(\.summaryLine) == [
                "Cold start: WITHIN BUDGET — measured 1.84 s, budget ≤ 2.50 s",
                "Home first content: NO DATA — measured Not recorded, budget ≤ 2.50 s",
                "Playback first frame (warm): WITHIN BUDGET — measured 3.95 s, budget ≤ 4.00 s",
                "Thumbnail cache hit ratio: WITHIN BUDGET — measured 75% hit (15/20 lookups), budget ≥ 50% hit ratio",
            ])
    }

    @Test("Evaluator reads last samples and counters from recorded metrics")
    func evaluatesRecordedMetrics() {
        var metrics = PerformanceMetrics()
        metrics.recordTiming(.launchToFirstActive, milliseconds: 1800)
        metrics.recordTiming(.homeFirstContent, milliseconds: 2600)
        metrics.recordTiming(.playbackFirstFrame, milliseconds: 9000)
        // Last sample wins, so a transient spike does not fail the budget.
        metrics.recordTiming(.playbackFirstFrame, milliseconds: 800)
        metrics.increment(.thumbnailCacheHit, by: 30)
        metrics.increment(.thumbnailCacheMiss, by: 10)

        let results = PerformanceBudgetEvaluator.evaluate(metrics: metrics)
        #expect(budgetResult(results, .coldStart)?.status == .withinBudget)
        #expect(budgetResult(results, .homeFirstContent)?.status == .overBudget)
        #expect(budgetResult(results, .playbackFirstFrame)?.status == .withinBudget)
        #expect(budgetResult(results, .playbackFirstFrame)?.measuredText == "0.80 s")
        #expect(budgetResult(results, .thumbnailHitRatio)?.status == .withinBudget)
    }

    @Test("Cache snapshot supplies thumbnail counters only when metrics are empty")
    func cacheSnapshotFallback() {
        var metrics = PerformanceMetrics()
        metrics.recordTiming(.launchToFirstActive, milliseconds: 900)

        let snapshot = makeBudgetSnapshot(thumbnailHits: 15, thumbnailMisses: 5)
        let fromSnapshot = PerformanceBudgetEvaluator.evaluate(metrics: metrics, cacheSnapshot: snapshot)
        #expect(budgetResult(fromSnapshot, .thumbnailHitRatio)?.status == .withinBudget)
        #expect(budgetResult(fromSnapshot, .thumbnailHitRatio)?.measuredText == "75% hit (15/20 lookups)")

        // Recorded counters take precedence; sources are never summed.
        metrics.increment(.thumbnailCacheHit, by: 2)
        metrics.increment(.thumbnailCacheMiss, by: 18)
        let fromMetrics = PerformanceBudgetEvaluator.evaluate(metrics: metrics, cacheSnapshot: snapshot)
        #expect(budgetResult(fromMetrics, .thumbnailHitRatio)?.status == .overBudget)
        #expect(budgetResult(fromMetrics, .thumbnailHitRatio)?.measuredText == "10% hit (2/20 lookups)")
    }
}

// MARK: - Report integration

@Suite("Performance budgets in diagnostics report (ENG-04)")
@MainActor
struct PerformanceBudgetReportTests {

    @Test("Report contains budget lines and redaction markers never leak into them")
    func reportContainsBudgetLinesCleanly() {
        var metrics = PerformanceMetrics()
        metrics.recordTiming(.launchToFirstActive, milliseconds: 1250)
        metrics.recordTiming(.playbackFirstFrame, milliseconds: 4500)
        metrics.increment(.thumbnailCacheHit, by: 30)
        metrics.increment(.thumbnailCacheMiss, by: 10)
        let budgetLines = PerformanceBudgetEvaluator.evaluate(metrics: metrics).map(\.summaryLine)

        let snapshot = DiagnosticsReportSnapshot(
            generatedAt: Date(timeIntervalSince1970: 0),
            appVersion: "2.0.0 (7)",
            osVersion: "Test OS 1.0",
            logSubsystem: "test.subsystem",
            analyticsDisabled: true,
            themeName: "dark",
            appLockEnabled: false,
            logText: "Authorization: Bearer top.secret.token\nnormal log line",
            logError: nil,
            memoryFootprintBytes: 32 * 1024 * 1024,
            cacheSummary: nil,
            performanceLines: metrics.summaryLines(),
            performanceBudgetLines: budgetLines)

        let report = DiagnosticsReportBuilder.build(snapshot: snapshot)
        #expect(report.contains("Performance Budgets:"))
        for line in budgetLines {
            #expect(report.contains(line), "Missing budget line: \(line)")
        }
        #expect(report.contains("Cold start: WITHIN BUDGET — measured 1.25 s, budget ≤ 2.50 s"))
        #expect(!report.contains("top.secret.token"))

        // Budget lines carry only durations/counters, so the redactor must
        // leave them untouched: no [REDACTED] marker inside the budget block
        // (the block runs from the header to the Caches section).
        let afterHeader = report.components(separatedBy: "Performance Budgets:\n").last ?? ""
        let budgetBlock = afterHeader.components(separatedBy: "\n\nCaches:").first ?? ""
        #expect(!budgetBlock.isEmpty)
        #expect(budgetBlock.contains("Playback first frame (warm): OVER BUDGET"))
        #expect(!budgetBlock.contains("[REDACTED]"))
    }

    @Test("prepareReport caches evaluated budgets without device or account data")
    func prepareReportCachesBudgets() async {
        let summary = makeBudgetCacheSummary(thumbnailHits: 30, thumbnailMisses: 10)
        let gateway = DiagnosticsCacheGateway(
            summary: { summary },
            clear: {})

        let store = PerformanceMetricsStore()
        store.recordTiming(.launchToFirstActive, milliseconds: 1900)
        store.recordTiming(.playbackFirstFrame, milliseconds: 950)
        store.increment(.thumbnailCacheHit, by: 30)
        store.increment(.thumbnailCacheMiss, by: 10)
        let signposts = PerformanceSignposts(
            clock: MonotonicClock(nowNanoseconds: { 0 }),
            store: store,
            subsystem: "test.budgets")
        let service = DiagnosticsService(
            memoryFootprintProvider: { 64 * 1024 * 1024 },
            cacheGateway: gateway,
            performanceSignposts: signposts)

        var settings = AppSettings()
        settings.disableAnalytics = true
        await service.prepareReport(settings: settings, generatedAt: Date(timeIntervalSince1970: 0))

        #expect(service.performanceBudgets.count == PerformanceBudget.allCases.count)
        #expect(budgetResult(service.performanceBudgets, .coldStart)?.status == .withinBudget)
        #expect(budgetResult(service.performanceBudgets, .homeFirstContent)?.status == .noData)
        #expect(budgetResult(service.performanceBudgets, .playbackFirstFrame)?.status == .withinBudget)
        #expect(budgetResult(service.performanceBudgets, .thumbnailHitRatio)?.status == .withinBudget)

        #expect(service.reportText.contains("Performance Budgets:"))
        #expect(
            service.reportText.contains(
                "Thumbnail cache hit ratio: WITHIN BUDGET — measured 75% hit (30/40 lookups), budget ≥ 50% hit ratio"))
        #expect(!service.reportText.contains("[REDACTED]"))
    }
}
