#if canImport(WebKit)
import AVFoundation
import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - WKWebViewHLSStreamSourceTests (WS4 step 2 characterization)
//
// Pins the decisions formerly inline in `PlaybackViewModel+Fallback.swift`
// (`racePathB` + `tryWebViewHLS`), now in `WKWebViewHLSStreamSource`:
// when Path B attempts, po-token capture/storage, the master-manifest fetch
// outcomes, the fix28 pfa/1 bail, cookie extraction timing/usage, the
// quality-picker population, and dubbed-language selection. All network and
// player effects are injected fakes; by default `currentVideoID` mismatches
// the video so attempts stop at the fix235 guard — after proxy construction,
// before `replaceCurrentItem` — which makes the reached-player-stage state
// observable without ever touching AVPlayer or the network.

@Suite("WKWebView HLS Stream Source")
@MainActor
struct WKWebViewHLSStreamSourceTests {

    // MARK: Fixtures

    private let video = Video(id: "vid1", title: "Title", channelTitle: "Channel")
    private let masterURL = URL(string: "https://invalid.invalid/hls/master.m3u8")!

    private let standardManifest = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
        https://invalid.invalid/hls/360.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1280x720
        https://invalid.invalid/hls/720.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=6000000,RESOLUTION=1920x1080
        https://invalid.invalid/hls/1080.m3u8
        """

    private let below720Manifest = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
        https://invalid.invalid/hls/360.m3u8
        """

    private let pfa1Manifest = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1280x720
        https://invalid.invalid/pfa/1/720.m3u8
        """

    private let dubbedManifest = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1280x720
        https://invalid.invalid/hls/original.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,YT-EXT-AUDIO-CONTENT-ID="fr-FR.1"
        https://invalid.invalid/hls/fr.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,YT-EXT-AUDIO-CONTENT-ID="ja-JP.1"
        https://invalid.invalid/hls/ja.m3u8
        """

    private let emptyManifest = """
        #EXTM3U
        #EXT-X-VERSION:3
        """

    private func makeCookies() -> [HTTPCookie] {
        let googlevideo: [HTTPCookiePropertyKey: Any] = [
            .name: "SID", .value: "abc", .domain: ".googlevideo.com", .path: "/",
            .expires: Date(timeIntervalSinceNow: 3600),
        ]
        let youtube: [HTTPCookiePropertyKey: Any] = [
            .name: "VISITOR_INFO1_LIVE", .value: "xyz", .domain: ".youtube.com", .path: "/",
            .expires: Date(timeIntervalSinceNow: 3600),
        ]
        return [googlevideo, youtube].compactMap { HTTPCookie(properties: $0) }
    }

    // MARK: - Recorder / SUT

    @MainActor
    final class Recorder {
        var settings = AppSettings()
        var manifestResult: (data: Data, manifestText: String)?
        var manifestCalls: [(url: URL, ua: String)] = []
        var storedManifestURLs: [(url: URL, videoId: String)] = []
        var cookieCallCount = 0
        var cookies: [HTTPCookie] = []
        var appliedSelections: [(variants: [Int: URL], masterURL: URL, formats: [VideoFormat])] = []
        var proxyLoaders: [YTHLSProxyLoader] = []
        var switchCalls:
            [(contentID: String?, masterURL: URL, cookies: [HTTPCookie], videoId: String, seekTo: Double)] = []
        var storedPoTokens: [(token: String, videoId: String)] = []
        var tokensCallCount = 0
        var nSolver: (unsolved: String, solved: String)?
        var poToken: String?
        var earlyTask: Task<URL?, Never>?
        var fallbackPoToken: String?
        /// Defaults to a mismatch so attempts stop at the fix235 guard.
        var currentVideoID: String? = "other-video"
        var lastAttemptedURLs: [URL] = []
        var cancelItemObserverCallCount = 0
        var readyStateCalls: [(videoId: String, timeToPlayMs: Int)] = []
        var rampCallCount = 0
        var loadAudioTracksCallCount = 0
        var durationObserverStartCount = 0
        var permissionDeniedMarkCount = 0
        var duration: TimeInterval = 0
        var videoLoadStartedAt = Date()
    }

    @MainActor
    final class Gate {
        var continuation: CheckedContinuation<URL?, Never>?
        var entered = false
    }

    private func makeSUT(
        manifest: String?,
        settings: AppSettings = AppSettings(),
        cookies: [HTTPCookie] = [],
        fallbackPoToken: String? = nil
    ) -> (source: WKWebViewHLSStreamSource, recorder: Recorder, player: AVPlayer, audioManager: AudioTrackManager) {
        let recorder = Recorder()
        recorder.settings = settings
        recorder.cookies = cookies
        recorder.fallbackPoToken = fallbackPoToken
        if let manifest {
            recorder.manifestResult = (Data(manifest.utf8), manifest)
        }
        let player = AVPlayer()
        let audioManager = AudioTrackManager(player: player)
        let source = WKWebViewHLSStreamSource(
            player: player,
            audioManager: audioManager,
            settingsProvider: { recorder.settings },
            earlyTaskProvider: { recorder.earlyTask },
            extractorTokensProvider: {
                recorder.tokensCallCount += 1
                return (recorder.nSolver, recorder.poToken)
            },
            storePoToken: { token, videoId in recorder.storedPoTokens.append((token, videoId)) },
            loadManifest: { url, ua in
                recorder.manifestCalls.append((url, ua))
                return recorder.manifestResult
            },
            storeManifestURL: { url, videoId in recorder.storedManifestURLs.append((url, videoId)) },
            extractCookies: {
                recorder.cookieCallCount += 1
                return recorder.cookies
            },
            applyVariantSelection: { variants, masterURL, formats in
                recorder.appliedSelections.append((variants, masterURL, formats))
            },
            switchHLSLanguageAction: { contentID, masterURL, _, _, cookies, video, seekTo in
                recorder.switchCalls.append((contentID, masterURL, cookies, video.id, seekTo))
            },
            fallbackPoTokenProvider: { recorder.fallbackPoToken },
            setProxyLoader: { recorder.proxyLoaders.append($0) },
            currentVideoIDProvider: { recorder.currentVideoID },
            setLastAttemptedStreamURL: { recorder.lastAttemptedURLs.append($0) },
            cancelItemObserver: { recorder.cancelItemObserverCallCount += 1 },
            currentDurationProvider: { recorder.duration },
            setDuration: { recorder.duration = $0 },
            startDurationObserver: { _ in recorder.durationObserverStartCount += 1 },
            loadAudioTracksAction: { _ in recorder.loadAudioTracksCallCount += 1 },
            videoLoadStartedAtProvider: { recorder.videoLoadStartedAt },
            applyReadyState: { video, timeToPlayMs in
                recorder.readyStateCalls.append((video.id, timeToPlayMs))
            },
            scheduleQualityRamp: { _, _ in recorder.rampCallCount += 1 },
            markPermissionDenied: { recorder.permissionDeniedMarkCount += 1 }
        )
        return (source, recorder, player, audioManager)
    }

    // MARK: - StreamSource contract

    @Test("label matches the racePathB log label (W15 mapping)")
    func label_isWebView() {
        let (source, _, _, _) = makeSUT(manifest: nil)
        #expect(source.label == "webView")
    }

    // MARK: - attempt(video:) — former racePathB gating

    @Test("no early task: Path B returns false without fetching anything")
    func attempt_noEarlyTask_neverFetches() async {
        let (source, recorder, _, _) = makeSUT(manifest: standardManifest)
        recorder.earlyTask = nil

        let won = await source.attempt(video: video)

        #expect(won == false)
        #expect(recorder.manifestCalls.isEmpty)
        #expect(recorder.tokensCallCount == 0)
        #expect(recorder.storedPoTokens.isEmpty)
    }

    @Test("early task returns nil: Path B returns false before capturing tokens")
    func attempt_earlyTaskNil_returnsFalseBeforeTokens() async {
        let (source, recorder, _, _) = makeSUT(manifest: standardManifest)
        recorder.earlyTask = Task { nil as URL? }

        let won = await source.attempt(video: video)

        #expect(won == false)
        #expect(recorder.tokensCallCount == 0)
        #expect(recorder.manifestCalls.isEmpty)
    }

    @Test("early task URL: po token is stored and the manifest is fetched with the Safari UA")
    func attempt_earlyURL_storesPoTokenAndFetches() async {
        let (source, recorder, _, _) = makeSUT(manifest: emptyManifest)
        recorder.earlyTask = Task { self.masterURL }
        recorder.nSolver = ("unsolvedN", "solvedN")
        recorder.poToken = "pot-token-123"

        let won = await source.attempt(video: video)

        // Empty manifest stops the attempt after the fetch, before cookies.
        #expect(won == false)
        #expect(recorder.storedPoTokens.count == 1)
        #expect(recorder.storedPoTokens.first?.token == "pot-token-123")
        #expect(recorder.storedPoTokens.first?.videoId == video.id)
        #expect(recorder.manifestCalls.count == 1)
        #expect(recorder.manifestCalls.first?.url == masterURL)
        #expect(
            recorder.manifestCalls.first?.ua
                == "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"
        )
        #expect(recorder.cookieCallCount == 0)
    }

    @Test("early task URL with no po token: nothing is stored, fetch still happens")
    func attempt_earlyURL_noPoToken_noStore() async {
        let (source, recorder, _, _) = makeSUT(manifest: emptyManifest)
        recorder.earlyTask = Task { self.masterURL }
        recorder.poToken = nil

        _ = await source.attempt(video: video)

        #expect(recorder.storedPoTokens.isEmpty)
        #expect(recorder.manifestCalls.count == 1)
    }

    @Test("cancelled while awaiting the early task: returns false without fetching")
    func attempt_cancelledWhileAwaitingEarlyTask_noFetch() async {
        let (source, recorder, _, _) = makeSUT(manifest: standardManifest)
        let gate = Gate()
        recorder.earlyTask = Task {
            await withCheckedContinuation { (cont: CheckedContinuation<URL?, Never>) in
                gate.continuation = cont
                gate.entered = true
            }
        }

        let attemptTask = Task.detached { await source.attempt(video: video) }
        for _ in 0..<1000 where !gate.entered {
            await Task.yield()
        }
        #expect(gate.entered)

        attemptTask.cancel()
        gate.continuation?.resume(returning: masterURL)
        let won = await attemptTask.value

        #expect(won == false)
        #expect(recorder.tokensCallCount == 0)
        #expect(recorder.manifestCalls.isEmpty)
    }

    // MARK: - attemptHLS — former tryWebViewHLS fetch/variant decisions

    @Test("manifest fetch failure: false, no cache store, no cookies, no proxy")
    func attemptHLS_fetchFailure_noSideEffects() async {
        let (source, recorder, _, _) = makeSUT(manifest: nil, cookies: makeCookies())

        let won = await source.attemptHLS(masterURL, nSolver: nil, for: video)

        #expect(won == false)
        #expect(recorder.cookieCallCount == 0)
        #expect(recorder.storedManifestURLs.isEmpty)
        #expect(recorder.proxyLoaders.isEmpty)
        #expect(recorder.appliedSelections.isEmpty)
    }

    @Test("manifest with no variants: false before cookies or cache")
    func attemptHLS_noVariant_noCookiesNoCache() async {
        let (source, recorder, _, _) = makeSUT(manifest: emptyManifest, cookies: makeCookies())

        let won = await source.attemptHLS(masterURL, nSolver: nil, for: video)

        #expect(won == false)
        #expect(recorder.cookieCallCount == 0)
        #expect(recorder.storedManifestURLs.isEmpty)
        #expect(recorder.proxyLoaders.isEmpty)
    }

    @Test("fix28: pfa/1 + skipIfPfa1 + no poToken bails before cookies and cache")
    func attemptHLS_pfa1Skip_bailsBeforeCookiesAndCache() async {
        let (source, recorder, _, _) = makeSUT(manifest: pfa1Manifest, cookies: makeCookies())

        let won = await source.attemptHLS(masterURL, nSolver: nil, poToken: nil, skipIfPfa1: true, for: video)

        #expect(won == false)
        #expect(recorder.cookieCallCount == 0)
        #expect(recorder.storedManifestURLs.isEmpty)
        #expect(recorder.proxyLoaders.isEmpty)
    }

    @Test("fix28 does not bail with a poToken, nor when skipIfPfa1 is false (race/serial paths)")
    func attemptHLS_pfa1_noBailWithPoTokenOrSkipFalse() async {
        // With an explicit poToken the stale-xpc= guard must not fire.
        let withToken = makeSUT(manifest: pfa1Manifest, cookies: makeCookies())
        _ = await withToken.source.attemptHLS(
            masterURL, nSolver: nil, poToken: "potx", skipIfPfa1: true, for: video)
        #expect(withToken.recorder.cookieCallCount == 1)
        #expect(withToken.recorder.storedManifestURLs.count == 1)
        #expect(withToken.recorder.proxyLoaders.first?.poToken == "potx")

        // Race/serial entry points pass skipIfPfa1=false with a fresh URL.
        let fresh = makeSUT(manifest: pfa1Manifest, cookies: makeCookies())
        _ = await fresh.source.attemptHLS(
            masterURL, nSolver: nil, poToken: nil, skipIfPfa1: false, for: video)
        #expect(fresh.recorder.cookieCallCount == 1)
        #expect(fresh.recorder.proxyLoaders.count == 1)
    }

    @Test("only sub-720p variants: proceeds via the ≥0p fallback best variant")
    func attemptHLS_below720_proceedsViaZeroFallback() async {
        let (source, recorder, _, _) = makeSUT(manifest: below720Manifest, cookies: makeCookies())

        _ = await source.attemptHLS(masterURL, nSolver: nil, for: video)

        #expect(recorder.cookieCallCount == 1)
        #expect(recorder.proxyLoaders.count == 1)
    }

    @Test("valid manifest: cache store, cookies into proxy, picker populated, then fix235 guard stops replace")
    func attemptHLS_validManifest_populatesThenStopsAtGuard() async {
        let cookies = makeCookies()
        let (source, recorder, player, _) = makeSUT(manifest: standardManifest, cookies: cookies)
        #expect(cookies.count == 2)  // fixture sanity: loader assertion below is meaningful

        let won = await source.attemptHLS(masterURL, nSolver: nil, for: video)

        // Recorder's currentVideoID mismatches -> stops at the fix235 guard.
        #expect(won == false)
        #expect(recorder.storedManifestURLs.count == 1)
        #expect(recorder.storedManifestURLs.first?.url == masterURL)
        #expect(recorder.storedManifestURLs.first?.videoId == video.id)
        #expect(recorder.cookieCallCount == 1)
        // Cookie extraction usage: the extracted cookies reach the proxy loader.
        #expect(recorder.proxyLoaders.count == 1)
        #expect(recorder.proxyLoaders.first?.webViewCookies.map(\.name) == cookies.map(\.name))
        #expect(recorder.proxyLoaders.first?.webViewCookies.map(\.value) == cookies.map(\.value))
        // Quality picker: all variant heights, descending synthetic formats.
        #expect(recorder.appliedSelections.count == 1)
        #expect(Set((recorder.appliedSelections.first?.variants ?? [:]).keys) == [360, 720, 1080])
        #expect(recorder.appliedSelections.first?.masterURL == masterURL)
        #expect(recorder.appliedSelections.first?.formats.map(\.height) == [1080, 720, 360])
        #expect(recorder.appliedSelections.first?.formats.map(\.label) == ["1080p", "720p", "360p"])
        // The guard fired before any player mutation.
        #expect(recorder.lastAttemptedURLs.isEmpty)
        #expect(recorder.cancelItemObserverCallCount == 0)
        #expect(recorder.readyStateCalls.isEmpty)
        #expect(player.currentItem == nil)
    }

    // MARK: - attemptHLS — language/track selection

    @Test("saved audio language preference selects that dubbed contentID for the proxy")
    func attemptHLS_preferredLanguage_selectsContentID() async {
        var settings = AppSettings()
        settings.preferredAudioLanguage = "fr-FR"
        let (source, recorder, _, audioManager) = makeSUT(
            manifest: dubbedManifest, settings: settings, cookies: makeCookies())

        _ = await source.attemptHLS(masterURL, nSolver: nil, for: video)

        #expect(recorder.proxyLoaders.first?.selectedLanguageContentID == "fr-FR.1")
        // Dubbed tracks are loaded into the manager (synthetic Original first).
        #expect(audioManager.availableAudioTracks.first?.contentID == nil)
        #expect(audioManager.availableAudioTracks.map(\.contentID).contains("fr-FR.1"))
        #expect(audioManager.availableAudioTracks.map(\.contentID).contains("ja-JP.1"))
        #expect(audioManager.onHLSLanguageChange != nil)
    }

    @Test("no or unknown audio language preference starts with original audio (nil contentID)")
    func attemptHLS_noOrUnknownPreference_originalContentID() async {
        var noPref = AppSettings()
        noPref.preferredAudioLanguage = nil
        let first = makeSUT(manifest: dubbedManifest, settings: noPref, cookies: makeCookies())
        _ = await first.source.attemptHLS(masterURL, nSolver: nil, for: video)
        #expect(first.recorder.proxyLoaders.first?.selectedLanguageContentID == nil)

        var unknownPref = AppSettings()
        unknownPref.preferredAudioLanguage = "de-DE"
        let second = makeSUT(manifest: dubbedManifest, settings: unknownPref, cookies: makeCookies())
        _ = await second.source.attemptHLS(masterURL, nSolver: nil, for: video)
        #expect(second.recorder.proxyLoaders.first?.selectedLanguageContentID == nil)
    }

    @Test("effective poToken: caller token wins over the extractor fallback; fallback used when caller is nil")
    func attemptHLS_effectivePoToken_callerWinsThenFallback() async {
        let caller = makeSUT(
            manifest: standardManifest, cookies: makeCookies(), fallbackPoToken: "fallback-pot")
        _ = await caller.source.attemptHLS(masterURL, nSolver: nil, poToken: "caller-pot", for: video)
        #expect(caller.recorder.proxyLoaders.first?.poToken == "caller-pot")

        let fallback = makeSUT(
            manifest: standardManifest, cookies: makeCookies(), fallbackPoToken: "fallback-pot")
        _ = await fallback.source.attemptHLS(masterURL, nSolver: nil, poToken: nil, for: video)
        #expect(fallback.recorder.proxyLoaders.first?.poToken == "fallback-pot")
    }

    @Test("language callback maps the picked track's contentID to the switch (nil track = original)")
    func attemptHLS_languageCallback_mapsContentID() async {
        let cookies = makeCookies()
        let (source, recorder, player, audioManager) = makeSUT(manifest: dubbedManifest, cookies: cookies)
        _ = await source.attemptHLS(masterURL, nSolver: nil, for: video)

        let dubbed = audioManager.availableAudioTracks.first { $0.languageCode == "fr-FR" }
        #expect(dubbed != nil)
        let posBefore = player.currentTime().seconds
        audioManager.onHLSLanguageChange?(dubbed)
        for _ in 0..<1000 where recorder.switchCalls.isEmpty {
            await Task.yield()
        }

        #expect(recorder.switchCalls.count == 1)
        #expect(recorder.switchCalls.first?.contentID == "fr-FR.1")
        #expect(recorder.switchCalls.first?.masterURL == masterURL)
        #expect(recorder.switchCalls.first?.cookies.map(\.name) == cookies.map(\.name))
        #expect(recorder.switchCalls.first?.videoId == video.id)
        // savedPos is player.currentTime().seconds at callback time (NaN with no item).
        let seekTo = recorder.switchCalls.first?.seekTo ?? -1
        #expect(seekTo == posBefore || (seekTo.isNaN && posBefore.isNaN))

        audioManager.onHLSLanguageChange?(nil)
        for _ in 0..<1000 where recorder.switchCalls.count < 2 {
            await Task.yield()
        }
        #expect(recorder.switchCalls.count == 2)
        #expect(recorder.switchCalls.last?.contentID == nil)
    }
}
#endif
