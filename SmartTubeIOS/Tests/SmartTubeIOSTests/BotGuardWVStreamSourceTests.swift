#if canImport(WebKit)
import AVFoundation
import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - BotGuardWVStreamSourceTests (WS4 step 3 characterization)
//
// Pins the decisions formerly inline in `PlaybackViewModel+Fallback.swift`
// (`racePathA`), now in `BotGuardWVStreamSource`: the BotGuard ready/wait
// gating, SAPISID recovery, mint-identifier selection and token storage, the
// WEB rqh=1 CDN-probe gate, and the WEB → proxy HLS → iOS → Android attempt
// order. All BotGuard, API, probe and player effects are injected fakes;
// attempt failures stop at those seams without network contact. The proxy-HLS
// entry test cancels the attempt from the loader-store seam so the status
// loop exits at its cancellation guard before any ready/failure handling.

@Suite("BotGuardWV Stream Source")
@MainActor
struct BotGuardWVStreamSourceTests {

    // MARK: Fixtures

    private let video = Video(id: "vid1", title: "Title", channelTitle: "Channel")
    private let plainProbeURLString = "https://invalid.invalid/videoplayback?itag=137"
    private let rqhProbeURLString = "https://invalid.invalid/videoplayback?itag=137&rqh=1"
    private let hlsURLString = "https://invalid.invalid/hls/master.m3u8"

    private func makeFormat(urlString: String) -> VideoFormat {
        VideoFormat(
            label: "720p", width: 1280, height: 720, fps: 30,
            mimeType: "video/mp4; codecs=\"avc1.640028\"",
            url: URL(string: urlString), bitrate: 3_000_000)
    }

    private func makePlayerInfo(formats: [VideoFormat] = [], hlsURL: URL? = nil) -> PlayerInfo {
        PlayerInfo(
            video: video, formats: formats, hlsURL: hlsURL, dashURL: nil,
            captionTracks: [], trackingURLs: nil, endCards: [])
    }

    private func makeHTTPResponse(_ urlString: String, statusCode: Int) -> HTTPURLResponse? {
        guard let url = URL(string: urlString) else { return nil }
        return HTTPURLResponse(
            url: url, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: nil)
    }

    private func makeSUT() -> (source: BotGuardWVStreamSource, recorder: BotGuardRecorder) {
        let recorder = BotGuardRecorder()
        recorder.webInfo = makePlayerInfo()
        recorder.iosInfo = makePlayerInfo()
        recorder.androidInfo = makePlayerInfo()
        let source = BotGuardWVStreamSource(
            player: recorder.player,
            isBotGuardReadyProvider: { recorder.botGuardReady },
            waitForBotGuardPreparation: { videoId in await recorder.wait(videoId) },
            hasSAPISIDProvider: { recorder.hasSAPISIDValue() },
            webSAPISIDProvider: { recorder.webSAPISIDValue() },
            setSAPISID: { value in recorder.setSAPISIDValue(value) },
            webVisitorDataProvider: { recorder.webVisitorData },
            currentVisitorDataProvider: { recorder.apiVisitorData },
            mintToken: { identifier in recorder.mint(identifier) },
            storePoToken: { token, videoId in await recorder.storePoToken(token, videoId) },
            markMintedPoToken: { recorder.markMinted() },
            fetchWebPlayerInfo: { videoId, visitorData in
                try recorder.fetchWeb(videoId, visitorData)
            },
            probeCDNResponse: { url in recorder.probe(url) },
            tryAllStreamsAction: { video, _, label, skipMuxed in
                await recorder.tryAllStreams(video, label, skipMuxed)
            },
            fetchIOSPlayerInfo: { _ in try recorder.fetchIOS() },
            fetchAndroidPlayerInfo: { _ in try recorder.fetchAndroid() },
            setProxyLoader: { loader in recorder.recordProxyLoader(loader) },
            cancelItemObserver: { recorder.recordCancelItemObserver() },
            videoLoadStartedAtProvider: { recorder.videoLoadStartedAt },
            applyProxyReadyState: { video, timeToPlayMs in
                recorder.recordReadyState(video, timeToPlayMs)
            }
        )
        return (source, recorder)
    }

    // MARK: - StreamSource contract

    @Test("label matches the racePathA log label (W15 mapping)")
    func label_isBotGuardWV() {
        let (source, _) = makeSUT()
        #expect(source.label == "BotGuardWV")
    }

    // MARK: - BotGuard ready/wait gating

    @Test("already ready: the 6 s wait is skipped and the attempt proceeds to mint")
    func attempt_alreadyReady_skipsWait() async {
        let (source, recorder) = makeSUT()
        recorder.botGuardReady = true
        recorder.mintedToken = nil

        let won = await source.attempt(video: video)

        #expect(won == false)
        #expect(recorder.waitVideoIds.isEmpty)
        #expect(recorder.mintCalls.count == 1)
    }

    @Test("not ready after the wait: false before SAPISID or mint")
    func attempt_notReadyAfterWait_stopsBeforeMint() async {
        let (source, recorder) = makeSUT()
        recorder.botGuardReady = false

        let won = await source.attempt(video: video)

        #expect(won == false)
        #expect(recorder.waitVideoIds == [video.id])
        #expect(recorder.hasSAPISIDCallCount == 0)
        #expect(recorder.mintCalls.isEmpty)
        #expect(recorder.webFetchCalls.isEmpty)
    }

    @Test("not ready initially, ready after the wait: proceeds to mint and WEB")
    func attempt_readyAfterWait_proceeds() async {
        let (source, recorder) = makeSUT()
        recorder.botGuardReady = false
        recorder.becomesReadyAfterWait = true
        recorder.tryAllResults = [true]

        let won = await source.attempt(video: video)

        #expect(won == true)
        #expect(recorder.waitVideoIds == [video.id])
        #expect(recorder.mintCalls.count == 1)
        #expect(recorder.webFetchCalls.map(\.videoId) == [video.id])
    }

    @Test("cancelled while awaiting the BotGuard wait: false without minting")
    func attempt_cancelledWhileAwaitingWait_noMint() async {
        let (source, recorder) = makeSUT()
        recorder.botGuardReady = false
        let gate = Gate()
        recorder.waitGate = gate

        let attemptTask = Task.detached { await source.attempt(video: video) }
        for _ in 0..<1000 where !gate.entered {
            await Task.yield()
        }
        #expect(gate.entered)

        attemptTask.cancel()
        gate.continuation?.resume(returning: ())
        let won = await attemptTask.value

        #expect(won == false)
        #expect(recorder.mintCalls.isEmpty)
        #expect(recorder.webFetchCalls.isEmpty)
    }

    @Test("already cancelled: false right after the ready check, before SAPISID")
    func attempt_alreadyCancelled_stopsBeforeSAPISID() async {
        let (source, recorder) = makeSUT()
        recorder.botGuardReady = true

        let attemptTask = Task.detached { await source.attempt(video: video) }
        attemptTask.cancel()
        let won = await attemptTask.value

        #expect(won == false)
        #expect(recorder.waitVideoIds.isEmpty)
        #expect(recorder.hasSAPISIDCallCount == 0)
        #expect(recorder.mintCalls.isEmpty)
    }

    // MARK: - SAPISID recovery (fix9)

    @Test("SAPISID already present: cookie lookup is short-circuited, nothing set")
    func attempt_hasSAPISID_skipsCookieLookup() async {
        let (source, recorder) = makeSUT()
        recorder.hasSAPISID = true
        recorder.webSAPISID = "cookie-sapisid"
        recorder.tryAllResults = [true]

        _ = await source.attempt(video: video)

        #expect(recorder.hasSAPISIDCallCount == 1)
        #expect(recorder.webSAPISIDCallCount == 0)
        #expect(recorder.setSAPISIDCalls.isEmpty)
    }

    @Test("SAPISID missing but in propagated cookies: recovered and set before mint")
    func attempt_recoversSAPISID_beforeMint() async {
        let (source, recorder) = makeSUT()
        recorder.hasSAPISID = false
        recorder.webSAPISID = "cookie-sapisid"
        recorder.tryAllResults = [true]

        _ = await source.attempt(video: video)

        #expect(recorder.setSAPISIDCalls == ["cookie-sapisid"])
        #expect(Array(recorder.events.prefix(3)) == ["hasSAPISID", "setSAPISID", "mint"])
    }

    @Test("SAPISID missing and no cookie: nothing set, attempt proceeds")
    func attempt_noSAPISIDanywhere_proceedsWithoutSet() async {
        let (source, recorder) = makeSUT()
        recorder.hasSAPISID = false
        recorder.webSAPISID = nil
        recorder.tryAllResults = [true]

        let won = await source.attempt(video: video)

        #expect(won == true)
        #expect(recorder.webSAPISIDCallCount == 1)
        #expect(recorder.setSAPISIDCalls.isEmpty)
        #expect(recorder.mintCalls.count == 1)
    }

    // MARK: - Mint identifier + token storage (fix8)

    @Test("non-empty WEB visitorData is the mint identifier and the WEB fetch visitorData")
    func attempt_webVD_winsAsIdentifierAndFetchVD() async {
        let (source, recorder) = makeSUT()
        recorder.webVisitorData = "web-visitor"
        recorder.apiVisitorData = "api-visitor"
        recorder.tryAllResults = [true]

        _ = await source.attempt(video: video)

        #expect(recorder.mintCalls == ["web-visitor"])
        #expect(recorder.webFetchCalls.first?.visitorData == "web-visitor")
    }

    @Test("empty WEB visitorData falls back to the API visitorData as identifier; fetch VD is nil")
    func attempt_emptyWebVD_fallsBackToApiVD() async {
        let (source, recorder) = makeSUT()
        recorder.webVisitorData = ""
        recorder.apiVisitorData = "api-visitor"
        recorder.tryAllResults = [true]

        _ = await source.attempt(video: video)

        #expect(recorder.mintCalls == ["api-visitor"])
        #expect(recorder.webFetchCalls.first?.visitorData == nil)
    }

    @Test("both visitorData empty/nil: mint identifier is the empty string, fetch VD nil")
    func attempt_bothVDempty_emptyIdentifier() async {
        let (source, recorder) = makeSUT()
        recorder.webVisitorData = ""
        recorder.apiVisitorData = nil
        recorder.tryAllResults = [true]

        _ = await source.attempt(video: video)

        #expect(recorder.mintCalls == [""])
        #expect(recorder.webFetchCalls.first?.visitorData == nil)
    }

    @Test("mint returns nil: false, no token stored, no minted flag, no fetches")
    func attempt_mintNil_stopsBeforeStoreAndFetch() async {
        let (source, recorder) = makeSUT()
        recorder.mintedToken = nil

        let won = await source.attempt(video: video)

        #expect(won == false)
        #expect(recorder.storedPoTokens.isEmpty)
        #expect(recorder.mintedFlagCount == 0)
        #expect(recorder.webFetchCalls.isEmpty)
        #expect(recorder.iosFetchCallCount == 0)
        #expect(recorder.androidFetchCallCount == 0)
    }

    @Test("mint success: token stored for the video and flagged before the WEB fetch")
    func attempt_mintSuccess_storesTokenThenFetchesWeb() async {
        let (source, recorder) = makeSUT()
        recorder.tryAllResults = [true]

        _ = await source.attempt(video: video)

        #expect(recorder.storedPoTokens.count == 1)
        #expect(recorder.storedPoTokens.first?.token == "minted-token-abc")
        #expect(recorder.storedPoTokens.first?.videoId == video.id)
        #expect(recorder.mintedFlagCount == 1)
        #expect(
            recorder.events.filter { ["storePoToken", "markMinted", "fetchWeb"].contains($0) }
                == ["storePoToken", "markMinted", "fetchWeb"])
    }

    @Test("cancelled while storing the token: minted flag set, then false before the WEB fetch")
    func attempt_cancelledDuringStore_stopsBeforeFetch() async {
        let (source, recorder) = makeSUT()
        let gate = Gate()
        recorder.storeGate = gate

        let attemptTask = Task.detached { await source.attempt(video: video) }
        for _ in 0..<1000 where !gate.entered {
            await Task.yield()
        }
        #expect(gate.entered)

        attemptTask.cancel()
        gate.continuation?.resume(returning: ())
        let won = await attemptTask.value

        #expect(won == false)
        #expect(recorder.storedPoTokens.count == 1)
        #expect(recorder.mintedFlagCount == 1)
        #expect(recorder.webFetchCalls.isEmpty)
    }

    // MARK: - WEB fetch + CDN probe

    @Test("WEB fetch throws: false, and iOS/Android stages are never reached (outer catch)")
    func attempt_webFetchThrows_skipsIOSAndAndroid() async {
        let (source, recorder) = makeSUT()
        recorder.webError = APIError.unavailable("web boom")

        let won = await source.attempt(video: video)

        #expect(won == false)
        #expect(recorder.tryAllCalls.isEmpty)
        #expect(recorder.iosFetchCallCount == 0)
        #expect(recorder.androidFetchCallCount == 0)
        #expect(recorder.proxyLoaders.isEmpty)
    }

    @Test("WEB wins: no rqh=1 in probe URL skips the probe; iOS/Android not attempted")
    func attempt_webWins_nonRqhSkipsProbe() async {
        let (source, recorder) = makeSUT()
        recorder.webInfo = makePlayerInfo(formats: [makeFormat(urlString: plainProbeURLString)])
        recorder.tryAllResults = [true]

        let won = await source.attempt(video: video)

        #expect(won == true)
        #expect(recorder.probeCalls.isEmpty)
        #expect(recorder.tryAllCalls.map(\.label) == ["BotGuardWV"])
        #expect(recorder.tryAllCalls.map(\.skipMuxed) == [true])
        #expect(recorder.iosFetchCallCount == 0)
        #expect(recorder.androidFetchCallCount == 0)
        #expect(recorder.proxyLoaders.isEmpty)
    }

    @Test("rqh=1 probe 403: WEB tryAllStreams, proxy HLS and iOS/Android are all skipped")
    func attempt_probe403_skipsEverythingAfter() async {
        let (source, recorder) = makeSUT()
        recorder.webInfo = makePlayerInfo(
            formats: [makeFormat(urlString: rqhProbeURLString)],
            hlsURL: URL(string: hlsURLString))
        recorder.probeResponse = makeHTTPResponse(rqhProbeURLString, statusCode: 403)

        let won = await source.attempt(video: video)

        #expect(won == false)
        #expect(recorder.probeCalls.map(\.absoluteString) == [rqhProbeURLString])
        #expect(recorder.tryAllCalls.isEmpty)
        #expect(recorder.proxyLoaders.isEmpty)
        #expect(recorder.iosFetchCallCount == 0)
        #expect(recorder.androidFetchCallCount == 0)
    }

    @Test("rqh=1 probe 200 then WEB fails: iOS stage runs and can win")
    func attempt_probe200_webFails_iosWins() async {
        let (source, recorder) = makeSUT()
        recorder.webInfo = makePlayerInfo(formats: [makeFormat(urlString: rqhProbeURLString)])
        recorder.probeResponse = makeHTTPResponse(rqhProbeURLString, statusCode: 200)
        recorder.tryAllResults = [false, true]

        let won = await source.attempt(video: video)

        #expect(won == true)
        #expect(recorder.probeCalls.count == 1)
        #expect(recorder.tryAllCalls.count == 2)
        #expect(recorder.iosFetchCallCount == 1)
        #expect(recorder.androidFetchCallCount == 0)
    }

    @Test("rqh=1 probe produces no HTTP response (nil): treated as proceed, WEB is tried")
    func attempt_probeNil_proceedsToTryAllStreams() async {
        let (source, recorder) = makeSUT()
        recorder.webInfo = makePlayerInfo(formats: [makeFormat(urlString: rqhProbeURLString)])
        recorder.probeResponse = nil
        recorder.tryAllResults = [true]

        let won = await source.attempt(video: video)

        #expect(won == true)
        #expect(recorder.probeCalls.count == 1)
        #expect(recorder.tryAllCalls.count == 1)
    }

    @Test("cancelled during WEB tryAllStreams: false at the proxy-entry guard, player untouched")
    func attempt_cancelledDuringWebTryAll_noPlayerContact() async {
        let (source, recorder) = makeSUT()
        recorder.webInfo = makePlayerInfo(
            formats: [makeFormat(urlString: plainProbeURLString)],
            hlsURL: URL(string: hlsURLString))
        let gate = BoolGate()
        recorder.tryAllGate = gate

        let attemptTask = Task.detached { await source.attempt(video: video) }
        for _ in 0..<1000 where !gate.entered {
            await Task.yield()
        }
        #expect(gate.entered)

        attemptTask.cancel()
        gate.continuation?.resume(returning: false)
        let won = await attemptTask.value

        #expect(won == false)
        #expect(recorder.proxyLoaders.isEmpty)
        #expect(recorder.player.currentItem == nil)
        #expect(recorder.iosFetchCallCount == 0)
        #expect(recorder.androidFetchCallCount == 0)
    }

    // MARK: - Proxy HLS branch

    @Test("proxy HLS entry: loader stored with Safari UA + minted token, item installed, then cancellation exits false")
    func attempt_proxyHLS_installsItemWithMintedLoader() async {
        let (source, recorder) = makeSUT()
        recorder.webInfo = makePlayerInfo(
            formats: [makeFormat(urlString: plainProbeURLString)],
            hlsURL: URL(string: hlsURLString))
        recorder.tryAllResults = [false]

        let attemptTask = Task.detached { await source.attempt(video: video) }
        recorder.onSetProxyLoader = { attemptTask.cancel() }
        let won = await attemptTask.value

        #expect(won == false)
        #expect(recorder.proxyLoaders.count == 1)
        #expect(
            recorder.proxyLoaders.first?.ua
                == "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15,gzip(gfe)"
        )
        #expect(recorder.proxyLoaders.first?.poToken == "minted-token-abc")
        #expect(recorder.cancelItemObserverCallCount == 1)
        #expect(recorder.player.currentItem != nil)
        #expect(recorder.readyStateCalls.isEmpty)
        #expect(recorder.iosFetchCallCount == 0)
        #expect(recorder.androidFetchCallCount == 0)

        recorder.player.replaceCurrentItem(with: nil)
    }

    // MARK: - iOS / Android stages + ordering

    @Test("iOS fetch throws: Android stage still runs and can win")
    func attempt_iosThrows_androidWins() async {
        let (source, recorder) = makeSUT()
        recorder.webInfo = makePlayerInfo(formats: [])
        recorder.iosError = APIError.unavailable("ios boom")
        recorder.tryAllResults = [false, true]

        let won = await source.attempt(video: video)

        #expect(won == true)
        #expect(recorder.iosFetchCallCount == 1)
        #expect(recorder.androidFetchCallCount == 1)
        #expect(recorder.tryAllCalls.count == 2)
        #expect(
            recorder.events.filter { $0.hasPrefix("fetch") }
                == ["fetchWeb", "fetchIOS", "fetchAndroid"])
    }

    @Test("full exhaustion: WEB → iOS → Android fetches in order, each tryAllStreams labelled BotGuardWV/skipMuxed")
    func attempt_allStagesFail_orderAndLabels() async {
        let (source, recorder) = makeSUT()
        recorder.webInfo = makePlayerInfo(formats: [makeFormat(urlString: plainProbeURLString)])
        recorder.tryAllResults = [false, false, false]

        let won = await source.attempt(video: video)

        #expect(won == false)
        #expect(recorder.webFetchCalls.map(\.videoId) == [video.id])
        #expect(recorder.iosFetchCallCount == 1)
        #expect(recorder.androidFetchCallCount == 1)
        #expect(recorder.tryAllCalls.map(\.label) == ["BotGuardWV", "BotGuardWV", "BotGuardWV"])
        #expect(recorder.tryAllCalls.map(\.skipMuxed) == [true, true, true])
        #expect(
            recorder.events.filter { $0.hasPrefix("fetch") }
                == ["fetchWeb", "fetchIOS", "fetchAndroid"])
        #expect(recorder.proxyLoaders.isEmpty)
    }

    @Test("Android fetch throws after iOS fails: false, no Android tryAllStreams")
    func attempt_androidThrows_falseAfterIOS() async {
        let (source, recorder) = makeSUT()
        recorder.webInfo = makePlayerInfo(formats: [])
        recorder.androidError = APIError.unavailable("android boom")
        recorder.tryAllResults = [false, false]

        let won = await source.attempt(video: video)

        #expect(won == false)
        #expect(recorder.tryAllCalls.count == 2)
        #expect(recorder.androidFetchCallCount == 1)
    }
}

// MARK: - Fakes (file scope so the suite body stays within lint limits)

private struct BotGuardTryAllCall {
    let label: String
    let skipMuxed: Bool
}

@MainActor
private final class Gate {
    var continuation: CheckedContinuation<Void, Never>?
    var entered = false
}

@MainActor
private final class BoolGate {
    var continuation: CheckedContinuation<Bool, Never>?
    var entered = false
}

@MainActor
private final class BotGuardRecorder {
    let player = AVPlayer()
    var events: [String] = []
    var botGuardReady = true
    var becomesReadyAfterWait = false
    var waitGate: Gate?
    var waitVideoIds: [String] = []
    var hasSAPISID = true
    var hasSAPISIDCallCount = 0
    var webSAPISID: String?
    var webSAPISIDCallCount = 0
    var setSAPISIDCalls: [String] = []
    var webVisitorData = "webVD"
    var apiVisitorData: String? = "apiVD"
    var mintCalls: [String] = []
    var mintedToken: String? = "minted-token-abc"
    var storedPoTokens: [(token: String, videoId: String)] = []
    var storeGate: Gate?
    var mintedFlagCount = 0
    var webInfo: PlayerInfo?
    var webError: Error?
    var webFetchCalls: [(videoId: String, visitorData: String?)] = []
    var probeResponse: HTTPURLResponse?
    var probeCalls: [URL] = []
    var iosInfo: PlayerInfo?
    var iosError: Error?
    var iosFetchCallCount = 0
    var androidInfo: PlayerInfo?
    var androidError: Error?
    var androidFetchCallCount = 0
    var tryAllResults: [Bool] = []
    var tryAllGate: BoolGate?
    var tryAllCalls: [BotGuardTryAllCall] = []
    var proxyLoaders: [YTHLSProxyLoader] = []
    var onSetProxyLoader: (() -> Void)?
    var cancelItemObserverCallCount = 0
    var readyStateCalls: [(videoId: String, timeToPlayMs: Int)] = []
    var videoLoadStartedAt = Date()

    func wait(_ videoId: String) async {
        events.append("wait")
        waitVideoIds.append(videoId)
        if let gate = waitGate {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                gate.continuation = cont
                gate.entered = true
            }
        }
        if becomesReadyAfterWait {
            botGuardReady = true
        }
    }

    func hasSAPISIDValue() -> Bool {
        events.append("hasSAPISID")
        hasSAPISIDCallCount += 1
        return hasSAPISID
    }

    func webSAPISIDValue() -> String? {
        webSAPISIDCallCount += 1
        return webSAPISID
    }

    func setSAPISIDValue(_ value: String) {
        events.append("setSAPISID")
        setSAPISIDCalls.append(value)
    }

    func mint(_ identifier: String) -> String? {
        events.append("mint")
        mintCalls.append(identifier)
        return mintedToken
    }

    func storePoToken(_ token: String, _ videoId: String) async {
        events.append("storePoToken")
        storedPoTokens.append((token, videoId))
        if let gate = storeGate {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                gate.continuation = cont
                gate.entered = true
            }
        }
    }

    func markMinted() {
        events.append("markMinted")
        mintedFlagCount += 1
    }

    func fetchWeb(_ videoId: String, _ visitorData: String?) throws -> PlayerInfo {
        events.append("fetchWeb")
        webFetchCalls.append((videoId, visitorData))
        if let error = webError { throw error }
        guard let info = webInfo else {
            throw APIError.unavailable("no webInfo fixture")
        }
        return info
    }

    func probe(_ url: URL) -> HTTPURLResponse? {
        events.append("probe")
        probeCalls.append(url)
        return probeResponse
    }

    func tryAllStreams(_: Video, _ label: String, _ skipMuxed: Bool) async -> Bool {
        let index = tryAllCalls.count
        events.append("tryAllStreams")
        tryAllCalls.append(BotGuardTryAllCall(label: label, skipMuxed: skipMuxed))
        if index == 0, let gate = tryAllGate {
            return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                gate.continuation = cont
                gate.entered = true
            }
        }
        return index < tryAllResults.count ? tryAllResults[index] : false
    }

    func fetchIOS() throws -> PlayerInfo {
        events.append("fetchIOS")
        iosFetchCallCount += 1
        if let error = iosError { throw error }
        guard let info = iosInfo else {
            throw APIError.unavailable("no iosInfo fixture")
        }
        return info
    }

    func fetchAndroid() throws -> PlayerInfo {
        events.append("fetchAndroid")
        androidFetchCallCount += 1
        if let error = androidError { throw error }
        guard let info = androidInfo else {
            throw APIError.unavailable("no androidInfo fixture")
        }
        return info
    }

    func recordProxyLoader(_ loader: YTHLSProxyLoader) {
        events.append("setProxyLoader")
        proxyLoaders.append(loader)
        onSetProxyLoader?()
    }

    func recordCancelItemObserver() {
        events.append("cancelItemObserver")
        cancelItemObserverCallCount += 1
    }

    func recordReadyState(_ video: Video, _ timeToPlayMs: Int) {
        events.append("applyProxyReadyState")
        readyStateCalls.append((video.id, timeToPlayMs))
    }
}
#endif
