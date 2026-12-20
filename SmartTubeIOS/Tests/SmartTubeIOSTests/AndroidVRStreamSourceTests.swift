import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - AndroidVRStreamSourceTests (WS4 step 4 characterization)
//
// Pins the decisions formerly inline in `PlaybackViewModel+Fallback.swift`
// (`racePathC`), now in `AndroidVRStreamSource`: the entry cancellation
// guard, the AndroidVR fetch, and the single
// `tryAllStreams(..., label: "AndroidVR/race", skipMuxed: true)` attempt.
// All API and player effects are injected fakes; the success path stops at
// the fake `tryAllStreams` seam, so no real network or player contact
// occurs. Cancellation during the fetch/tryAll seams has no re-check in the
// former body (only the entry guard) — those tests pin that verbatim.
//
// Platform gating: the former `racePathC` had no guard of its own, and the
// source deliberately has none either. The tvOS gate stays at the
// `exhaustiveRetry` call site in Fallback (`#if os(tvOS)` adds `(false, 2)`
// instead of calling `racePathC`), unchanged by this step; it is a
// compile-time gate, so it is not runtime-testable on this host.

@Suite("AndroidVR Stream Source")
@MainActor
struct AndroidVRStreamSourceTests {

    // MARK: Fixtures

    private let video = Video(id: "vid1", title: "Title", channelTitle: "Channel")
    private let markerHLSURLString = "https://invalid.invalid/androidvr/master.m3u8"

    private func makePlayerInfo() -> PlayerInfo {
        PlayerInfo(
            video: video, formats: [], hlsURL: URL(string: markerHLSURLString), dashURL: nil,
            captionTracks: [], trackingURLs: nil, endCards: [])
    }

    private func makeSUT() -> (source: AndroidVRStreamSource, recorder: AndroidVRRecorder) {
        let recorder = AndroidVRRecorder()
        recorder.fetchInfo = makePlayerInfo()
        let source = AndroidVRStreamSource(
            fetchAndroidVRPlayerInfo: { videoId in try await recorder.fetch(videoId) },
            tryAllStreamsAction: { video, info, label, skipMuxed in
                await recorder.tryAllStreams(video, info, label, skipMuxed)
            }
        )
        return (source, recorder)
    }

    // MARK: - StreamSource contract

    @Test("label matches the racePathC log label (W15 mapping)")
    func label_isAndroidVRRace() {
        let (source, _) = makeSUT()
        #expect(source.label == "AndroidVR/race")
    }

    @Test("already cancelled: false at the entry guard, before the fetch")
    func attempt_alreadyCancelled_stopsBeforeFetch() async {
        let (source, recorder) = makeSUT()

        let attemptTask = Task.detached { await source.attempt(video: video) }
        attemptTask.cancel()
        let won = await attemptTask.value

        #expect(won == false)
        #expect(recorder.events.isEmpty)
        #expect(recorder.fetchVideoIds.isEmpty)
        #expect(recorder.tryAllCalls.isEmpty)
    }

    // MARK: - Fetch outcomes

    @Test("fetch throws: false, and tryAllStreams is never reached")
    func attempt_fetchThrows_noTryAllStreams() async {
        let (source, recorder) = makeSUT()
        recorder.fetchError = APIError.unavailable("vr boom")

        let won = await source.attempt(video: video)

        #expect(won == false)
        #expect(recorder.fetchVideoIds == [video.id])
        #expect(recorder.tryAllCalls.isEmpty)
    }

    @Test("fetch succeeds and tryAllStreams wins: true, with the fetched info, AndroidVR/race label and skipMuxed")
    func attempt_tryAllWins_trueWithFetchedInfoAndLabel() async {
        let (source, recorder) = makeSUT()
        recorder.tryAllResult = true

        let won = await source.attempt(video: video)

        #expect(won == true)
        #expect(recorder.events == ["fetch", "tryAllStreams"])
        #expect(recorder.tryAllCalls.map(\.videoId) == [video.id])
        #expect(recorder.tryAllCalls.map(\.label) == ["AndroidVR/race"])
        #expect(recorder.tryAllCalls.map(\.skipMuxed) == [true])
        // The exact PlayerInfo returned by the fetch seam reaches tryAllStreams.
        #expect(recorder.tryAllCalls.first?.hlsURL?.absoluteString == markerHLSURLString)
    }

    @Test("fetch succeeds but tryAllStreams fails: false after the single attempt")
    func attempt_tryAllFails_falseAfterOneAttempt() async {
        let (source, recorder) = makeSUT()
        recorder.tryAllResult = false

        let won = await source.attempt(video: video)

        #expect(won == false)
        #expect(recorder.fetchVideoIds == [video.id])
        #expect(recorder.tryAllCalls.count == 1)
        #expect(recorder.tryAllCalls.map(\.label) == ["AndroidVR/race"])
        #expect(recorder.tryAllCalls.map(\.skipMuxed) == [true])
    }

    // MARK: - Cancellation at the seams (verbatim: only the entry guard checks)

    @Test("cancelled during the fetch, fetch returns info: no re-check — tryAllStreams still runs")
    func attempt_cancelledDuringFetch_stillTriesAllStreams() async {
        let (source, recorder) = makeSUT()
        recorder.tryAllResult = true
        let gate = FetchGate()
        recorder.fetchGate = gate

        let attemptTask = Task.detached { await source.attempt(video: video) }
        for _ in 0..<1000 where !gate.entered {
            await Task.yield()
        }
        #expect(gate.entered)

        attemptTask.cancel()
        gate.continuation?.resume(returning: recorder.fetchInfo)
        let won = await attemptTask.value

        #expect(won == true)
        #expect(recorder.tryAllCalls.count == 1)
    }

    @Test("cancelled during the fetch, fetch throws CancellationError: false, no tryAllStreams")
    func attempt_cancelledDuringFetchThrows_noTryAllStreams() async {
        let (source, recorder) = makeSUT()
        let gate = FetchGate()
        recorder.fetchGate = gate

        let attemptTask = Task.detached { await source.attempt(video: video) }
        for _ in 0..<1000 where !gate.entered {
            await Task.yield()
        }
        #expect(gate.entered)

        attemptTask.cancel()
        gate.continuation?.resume(returning: nil)
        let won = await attemptTask.value

        #expect(won == false)
        #expect(recorder.fetchVideoIds == [video.id])
        #expect(recorder.tryAllCalls.isEmpty)
    }

    @Test("cancelled during tryAllStreams: no re-check afterwards, the tryAllStreams result stands")
    func attempt_cancelledDuringTryAll_resultStands() async {
        let (source, recorder) = makeSUT()
        let gate = BoolGate()
        recorder.tryAllGate = gate

        let attemptTask = Task.detached { await source.attempt(video: video) }
        for _ in 0..<1000 where !gate.entered {
            await Task.yield()
        }
        #expect(gate.entered)

        attemptTask.cancel()
        gate.continuation?.resume(returning: true)
        let won = await attemptTask.value

        #expect(won == true)
        #expect(recorder.tryAllCalls.count == 1)
    }
}

// MARK: - Fakes (file scope so the suite body stays within lint limits)

private struct AndroidVRTryAllCall {
    let videoId: String
    let label: String
    let skipMuxed: Bool
    let hlsURL: URL?
}

@MainActor
private final class FetchGate {
    var continuation: CheckedContinuation<PlayerInfo?, Never>?
    var entered = false
}

@MainActor
private final class BoolGate {
    var continuation: CheckedContinuation<Bool, Never>?
    var entered = false
}

@MainActor
private final class AndroidVRRecorder {
    var events: [String] = []
    var fetchInfo: PlayerInfo?
    var fetchError: Error?
    var fetchGate: FetchGate?
    var fetchVideoIds: [String] = []
    var tryAllResult = false
    var tryAllGate: BoolGate?
    var tryAllCalls: [AndroidVRTryAllCall] = []

    func fetch(_ videoId: String) async throws -> PlayerInfo {
        events.append("fetch")
        fetchVideoIds.append(videoId)
        if let gate = fetchGate {
            let gated = await withCheckedContinuation { (cont: CheckedContinuation<PlayerInfo?, Never>) in
                gate.continuation = cont
                gate.entered = true
            }
            // A nil gate resume mirrors the fetch throwing (e.g. cancellation).
            guard let gated else { throw CancellationError() }
            return gated
        }
        if let error = fetchError { throw error }
        guard let info = fetchInfo else {
            throw APIError.unavailable("no fetchInfo fixture")
        }
        return info
    }

    func tryAllStreams(_ video: Video, _ info: PlayerInfo, _ label: String, _ skipMuxed: Bool) async -> Bool {
        events.append("tryAllStreams")
        tryAllCalls.append(
            AndroidVRTryAllCall(
                videoId: video.id, label: label, skipMuxed: skipMuxed, hlsURL: info.hlsURL))
        if let gate = tryAllGate {
            return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                gate.continuation = cont
                gate.entered = true
            }
        }
        return tryAllResult
    }
}
