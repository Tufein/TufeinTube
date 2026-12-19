#if !os(tvOS)
import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Helpers

private final class EmbedPerfClockBox: @unchecked Sendable {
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

private func tickFingerprint(
    stateRaw: Int = 2,
    position: Double = 12.5,
    duration: Double? = 180,
    isLive: Bool? = false,
    seekableStart: Double? = 0,
    seekableEnd: Double? = 180
) -> TOSTickFingerprint {
    TOSTickFingerprint(
        stateRaw: stateRaw,
        position: position,
        duration: duration,
        isLive: isLive,
        seekableStart: seekableStart,
        seekableEnd: seekableEnd)
}

// MARK: - Idle tick dedupe

@Suite("TOS tick dedupe (ENG-04)")
struct TOSTickDedupeTests {

    @Test("Identical paused/ended/buffering ticks are skipped")
    func identicalIdleTicksSkip() {
        // Paused (2) is the idle case: the JS poll keeps posting the same
        // frozen position at 250 ms cadence.
        #expect(TOSTickFingerprint.shouldSkip(previous: tickFingerprint(), current: tickFingerprint()))
        #expect(
            TOSTickFingerprint.shouldSkip(
                previous: tickFingerprint(stateRaw: 0), current: tickFingerprint(stateRaw: 0)))
        #expect(
            TOSTickFingerprint.shouldSkip(
                previous: tickFingerprint(stateRaw: 3, position: 0), current: tickFingerprint(stateRaw: 3, position: 0))
        )
        #expect(
            TOSTickFingerprint.shouldSkip(
                previous: tickFingerprint(stateRaw: -1), current: tickFingerprint(stateRaw: -1)))
    }

    @Test("Playing ticks are never skipped, even with identical payloads")
    func playingTicksNeverSkip() {
        #expect(
            !TOSTickFingerprint.shouldSkip(
                previous: tickFingerprint(stateRaw: 1), current: tickFingerprint(stateRaw: 1)))
    }

    @Test("Any payload difference re-processes: state, position, duration, live window")
    func differencesReprocess() {
        let base = tickFingerprint()
        #expect(!TOSTickFingerprint.shouldSkip(previous: base, current: tickFingerprint(stateRaw: 1)))
        #expect(!TOSTickFingerprint.shouldSkip(previous: base, current: tickFingerprint(position: 12.75)))
        // Even a sub-frame seek while paused must reach the UI.
        #expect(!TOSTickFingerprint.shouldSkip(previous: base, current: tickFingerprint(position: 12.5 + 0.001)))
        #expect(!TOSTickFingerprint.shouldSkip(previous: base, current: tickFingerprint(duration: 181)))
        #expect(!TOSTickFingerprint.shouldSkip(previous: base, current: tickFingerprint(duration: nil)))
        #expect(!TOSTickFingerprint.shouldSkip(previous: base, current: tickFingerprint(isLive: true)))
        #expect(!TOSTickFingerprint.shouldSkip(previous: base, current: tickFingerprint(seekableStart: 1)))
        // A live DVR window slides while paused: always re-process.
        #expect(!TOSTickFingerprint.shouldSkip(previous: base, current: tickFingerprint(seekableEnd: 181)))
    }

    @Test("First tick, unknown state and NaN position are never skipped")
    func neverSkipEdges() {
        #expect(!TOSTickFingerprint.shouldSkip(previous: nil, current: tickFingerprint()))
        #expect(
            !TOSTickFingerprint.shouldSkip(
                previous: tickFingerprint(stateRaw: 999), current: tickFingerprint(stateRaw: 999)))
        let nanTick = tickFingerprint(position: .nan)
        #expect(!TOSTickFingerprint.shouldSkip(previous: nanTick, current: nanTick))
        #expect(!TOSTickFingerprint.shouldSkip(previous: tickFingerprint(), current: nanTick))
    }

    @Test("JS poll cadence behind the dedupe is the documented 250 ms")
    @MainActor
    func jsCadencePinned() {
        // Pins the analysis the dedupe header documents: if the JS cadence
        // changes, the idle-cost follow-up in TOSPlayerViewModel+WebBridge
        // needs revisiting. String check only — no JS is executed.
        #expect(TOSPlayerStateDetectionJS.stateDetectionJS.contains("setInterval(pollVideo, 250)"))
        #expect(TOSPlayerStateDetectionJS.stateDetectionJS.contains("postMsg({type: 'tick'"))
    }
}

// MARK: - Embed load timing guard

@Suite("TOS embed load timing generation guard (ENG-04)")
struct TOSEmbedLoadTimingTests {

    @Test("First anchor wins and a ready transition returns it exactly once")
    func anchorAndFinishOnce() {
        var timing = TOSEmbedLoadTiming()
        let first = MonotonicInstant(nanoseconds: 1_000_000_000)
        timing.begin(at: first)
        timing.begin(at: MonotonicInstant(nanoseconds: 2_000_000_000))

        #expect(timing.finish(isNewReadyTransition: true) == first)
        // Consumed: neither a repeat finish nor a repeat ready records again.
        #expect(timing.finish(isNewReadyTransition: true) == nil)
        #expect(timing.pendingStart == nil)
    }

    @Test("A repeat-ready finish discards the anchor without recording")
    func repeatReadyDiscards() {
        var timing = TOSEmbedLoadTiming()
        timing.begin(at: MonotonicInstant(nanoseconds: 500))
        // Stuck-buffering reload: new document, but isReady never reset.
        #expect(timing.finish(isNewReadyTransition: false) == nil)
        #expect(timing.pendingStart == nil)
    }

    @Test("A later generation re-anchors after a reconnect-style reset")
    func nextGenerationReanchors() {
        var timing = TOSEmbedLoadTiming()
        timing.begin(at: MonotonicInstant(nanoseconds: 100))
        #expect(timing.finish(isNewReadyTransition: true) == MonotonicInstant(nanoseconds: 100))

        let second = MonotonicInstant(nanoseconds: 9_000)
        timing.begin(at: second)
        #expect(timing.finish(isNewReadyTransition: true) == second)
    }

    @Test("Ready without a preceding anchor records nothing")
    func finishWithoutBegin() {
        var timing = TOSEmbedLoadTiming()
        #expect(timing.finish(isNewReadyTransition: true) == nil)
    }
}

// MARK: - Metric recording with injected clock/store

@Suite("TOS embed ready metric recording (ENG-04)")
@MainActor
struct TOSEmbedReadyMetricTests {

    @Test("recordTOSEmbedReady stores elapsed into the injected store")
    func recordsIntoStore() {
        let box = EmbedPerfClockBox()
        let clock = MonotonicClock(nowNanoseconds: { box.now })
        let store = PerformanceMetricsStore()
        let signposts = PerformanceSignposts(clock: clock, store: store, subsystem: "test.embedperf")

        let start = signposts.now()
        box.advance(by: 1_234_000_000)
        let elapsed = signposts.recordTOSEmbedReady(since: start)

        #expect(elapsed.millisecondsRounded == 1234)
        let stats = store.metrics.stats(for: .tosEmbedReady)
        #expect(stats?.lastMilliseconds == 1234)
        #expect(stats?.count == 1)
        #expect(store.metrics.summaryLines().contains { $0.contains("TOS embed ready: 1234 ms") })
    }

    @Test("Tracker + signposts record one sample per generation, no double-record")
    func oneSamplePerGeneration() {
        let box = EmbedPerfClockBox()
        let clock = MonotonicClock(nowNanoseconds: { box.now })
        let store = PerformanceMetricsStore()
        let signposts = PerformanceSignposts(clock: clock, store: store, subsystem: "test.embedperf")
        var timing = TOSEmbedLoadTiming()

        // Generation 1: ping anchors, ready records.
        timing.begin(at: clock.now())
        box.advance(by: 800_000_000)
        if let start = timing.finish(isNewReadyTransition: true) {
            signposts.recordTOSEmbedReady(since: start)
        }
        // Repeat ready (stuck-buffering reload) must not add a sample.
        timing.begin(at: clock.now())
        box.advance(by: 300_000_000)
        if let start = timing.finish(isNewReadyTransition: false) {
            signposts.recordTOSEmbedReady(since: start)
        }
        #expect(store.metrics.stats(for: .tosEmbedReady)?.count == 1)
        #expect(store.metrics.stats(for: .tosEmbedReady)?.lastMilliseconds == 800)

        // Generation 2 (reconnect reload reset isReady): records again.
        timing.begin(at: clock.now())
        box.advance(by: 500_000_000)
        if let start = timing.finish(isNewReadyTransition: true) {
            signposts.recordTOSEmbedReady(since: start)
        }
        #expect(store.metrics.stats(for: .tosEmbedReady)?.count == 2)
        #expect(store.metrics.stats(for: .tosEmbedReady)?.lastMilliseconds == 500)
        #expect(store.metrics.stats(for: .tosEmbedReady)?.maxMilliseconds == 800)
    }
}
#endif  // !os(tvOS)
