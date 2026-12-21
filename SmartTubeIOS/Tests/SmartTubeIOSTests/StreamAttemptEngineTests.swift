import AVFoundation
import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - StreamAttemptEngineTests (WS4 step 5 characterization)
//
// Pins the decisions formerly inline in `PlaybackViewModel+Fallback.swift`
// (`tryAllStreams`, `attemptURL`, `attemptComposition`), now in
// `StreamAttemptEngine`: attempt ordering (HLS → composition → muxed), the
// SABR/rqh short-circuits, skipMuxed, label pass-through into the HLS policy,
// the availableFormats monotonic/muxed-reset policy, the rqh exemption matrix,
// the AndroidVR range probe ordering, the HLS-late cache branch and
// cancellation at the fix235 guards. All player/network effects are injected
// fakes; attempts stop before `replaceCurrentItem` (currentVideoID mismatch or
// cancellation) or at the probe seam, so no real player contact or network
// request occurs. The `.readyToPlay` tails cannot be driven without real
// AVFoundation media and are not unit-tested here.

@Suite("Stream Attempt Engine")
@MainActor
struct StreamAttemptEngineTests {

    // MARK: Fixtures

    private let video = Video(id: "vid1", title: "Title", channelTitle: "Channel")
    private let hlsURL = URL(string: "https://invalid.invalid/hls/master.m3u8")!
    private let lateHLSURL = URL(string: "https://invalid.invalid/hls/late.m3u8")!
    private let muxedURL = URL(string: "https://invalid.invalid/videoplayback?itag=18")!
    private let sabrMuxedURL = URL(string: "https://invalid.invalid/videoplayback?itag=18&c=TVHTML5")!
    private let vrVideoURL = URL(string: "https://invalid.invalid/videoplayback?itag=137&c=ANDROID_VR&rqh=1")!
    private let webRqhVideoURL = URL(string: "https://invalid.invalid/videoplayback?itag=137&c=WEB&rqh=1")!
    private let plainVideoURL = URL(string: "https://invalid.invalid/videoplayback?itag=137&c=ANDROID_VR")!
    private let missingFileVideoURL = URL(string: "file:///tmp/does-not-exist-video.mp4")!
    private let missingFileAudioURL = URL(string: "file:///tmp/does-not-exist-audio.mp4")!
    private let sabrVideoURL = URL(string: "https://invalid.invalid/videoplayback?itag=137&c=TVHTML5")!
    private let audioURL = URL(string: "https://invalid.invalid/videoplayback?itag=140&mime=audio%2Fmp4")!

    private func variantURL(_ height: Int) -> URL {
        // file:// so the detached D-14 diagnostic never touches the network.
        URL(string: "file:///tmp/stream-\(height).m3u8")!
    }

    private func makeVideoFormat(
        url: URL, height: Int = 720,
        mime: String = "video/mp4; codecs=\"avc1.640028\"",
        bitrate: Int? = 3_000_000
    ) -> VideoFormat {
        VideoFormat(
            label: "\(height)p", width: 1280, height: height, fps: 30,
            mimeType: mime, url: url, bitrate: bitrate)
    }

    private func makeAudioFormat(url: URL) -> VideoFormat {
        VideoFormat(
            label: "audio", width: 0, height: 0, fps: 0,
            mimeType: "audio/mp4; codecs=\"mp4a.40.2\"", url: url, bitrate: 128_000)
    }

    private func makeMuxedFormat(url: URL, height: Int = 360) -> VideoFormat {
        VideoFormat(
            label: "\(height)p", width: 640, height: height, fps: 30,
            mimeType: "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\"",
            url: url, bitrate: 600_000)
    }

    private func makePlayerInfo(
        formats: [VideoFormat] = [], hlsURL: URL? = nil
    ) -> PlayerInfo {
        PlayerInfo(
            video: video, formats: formats, hlsURL: hlsURL, dashURL: nil,
            captionTracks: [], trackingURLs: nil, endCards: [])
    }

    private func makeHTTPResponse(_ url: URL, statusCode: Int) -> HTTPURLResponse? {
        HTTPURLResponse(
            url: url, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: nil)
    }

    // MARK: Recorder

    @MainActor
    final class Recorder {
        var events: [String] = []

        // State seam
        var playerInfo: PlayerInfo?
        var availableFormats: [VideoFormat] = []
        var availableCaptions: [CaptionTrack] = []
        var hlsVariantURLs: [Int: URL] = [:]
        var duration: TimeInterval = 0
        var savedPosition: TimeInterval?
        var needsQuickStartup = false
        var loadingFlags: [Bool] = []
        var timeToPlayMsValues: [Int] = []
        var lastSuccessfulStreamTypes: [String] = []
        var lastAttemptedURLs: [URL] = []
        var playingFlags: [Bool] = []
        var muxedFallbackFlags: [Bool] = []
        /// Defaults to a mismatch so attempts stop at the fix235 guard.
        var currentVideoID: String? = "other-video"
        var videoLoadStartedAt = Date(timeIntervalSinceReferenceDate: 0)
        var settings = AppSettings()
        var hasAuthToken = false
        var currentAuthToken: String?
        var hasMintedPoToken = false

        // Player IO seam
        let player = AVPlayer()
        var cancelItemObserverCount = 0
        var durationObserverStartCount = 0
        var loadAudioTracksCount = 0
        var seeks: [TimeInterval] = []
        var launchPhase2Calls: [(videoId: String, hlsURL: URL?)] = []

        // Quality seam
        var deduplicateCalls = 0
        var autoApplyCaptionCalls: [[CaptionTrack]] = []
        var displayMaxVideoHeight = 1080
        var peakBitRateHeights: [Int] = []
        var managerVariantFetches: [(url: URL, ua: String)] = []
        var managerVariantResult: [Int: URL] = [:]
        var variantFetches: [URL] = []
        var variantFetchResult: [Int: URL] = [:]
        var cachedVariantsByVideo: [String: [Int: URL]] = [:]
        var cachedVariantRequests: [String] = []
        var cachedVariantStores: [(variants: [Int: URL], videoId: String)] = []
        var configuredHLS: [(ua: String, maxH: Int?, codec: String?)] = []
        var selectedFormatCalls = 0
        var hlsAssetRequests: [(url: URL, options: [String: Any])] = []
        var effectiveQuality: AppSettings.VideoQuality = .auto

        // Sources seam
        var hasPoTokenCalls: [String] = []
        var hasPoTokenResult = false
        var consumedVideoIds: [String] = []
        var cachedPlayerInfo: PlayerInfo?
        var probeCalls: [(url: URL, ua: String)] = []
        var probeResponse: HTTPURLResponse?
        var youTubeCookies: [HTTPCookie] = []
        var tvEmbeddedEarlyTask: Task<PlayerInfo?, Never>?
        var setTVEmbeddedTaskCount = 0
        var madeTVEmbeddedTaskVideoIds: [String] = []
    }

    private func makeEngine(_ r: Recorder) -> StreamAttemptEngine {
        StreamAttemptEngine(
            state: .init(
                setPlayerInfo: {
                    r.events.append("playerInfo")
                    r.playerInfo = $0
                },
                availableFormats: { r.availableFormats },
                setAvailableFormats: {
                    r.events.append("formats")
                    r.availableFormats = $0
                },
                setAvailableCaptions: {
                    r.events.append("captions")
                    r.availableCaptions = $0
                },
                setHLSVariantURLs: {
                    r.events.append("hlsVariants")
                    r.hlsVariantURLs = $0
                },
                duration: { r.duration },
                setDuration: { r.duration = $0 },
                savedPosition: { r.savedPosition },
                setSavedPosition: { r.savedPosition = $0 },
                needsQuickStartup: { r.needsQuickStartup },
                setNeedsQuickStartup: { r.needsQuickStartup = $0 },
                setLoading: { r.loadingFlags.append($0) },
                setTimeToPlayMs: { r.timeToPlayMsValues.append($0) },
                setLastSuccessfulStreamType: { r.lastSuccessfulStreamTypes.append($0) },
                setLastAttemptedStreamURL: { url in
                    r.events.append("lastAttempted:\(url.absoluteString)")
                    r.lastAttemptedURLs.append(url)
                },
                setPlaying: { r.playingFlags.append($0) },
                setMuxedFallback: { r.muxedFallbackFlags.append($0) },
                currentVideoID: { r.currentVideoID },
                videoLoadStartedAt: { r.videoLoadStartedAt },
                settings: { r.settings },
                hasAuthToken: {
                    r.events.append("hasAuthToken")
                    return r.hasAuthToken
                },
                currentAuthToken: {
                    r.events.append("currentAuthToken")
                    return r.currentAuthToken
                },
                hasMintedPoToken: {
                    r.events.append("hasMintedPoToken")
                    return r.hasMintedPoToken
                }
            ),
            playerIO: .init(
                player: r.player,
                cancelItemObserver: { r.cancelItemObserverCount += 1 },
                startDurationObserver: { _ in r.durationObserverStartCount += 1 },
                loadAudioTracks: { _ in r.loadAudioTracksCount += 1 },
                seek: { r.seeks.append($0) },
                launchPhase2: { video, info in
                    r.launchPhase2Calls.append((video.id, info.hlsURL))
                }
            ),
            quality: .init(
                deduplicateFormats: { formats in
                    r.deduplicateCalls += 1
                    return PlaybackQualityManager.deduplicatedVideoFormats(formats)
                },
                autoApplyCaptionPreference: { tracks in r.autoApplyCaptionCalls.append(tracks) },
                displayMaxVideoHeight: { r.displayMaxVideoHeight },
                peakBitRate: { height in
                    r.peakBitRateHeights.append(height)
                    return Double(height) * 1_000
                },
                fetchHLSVariantURLs: { url in
                    r.variantFetches.append(url)
                    return r.variantFetchResult
                },
                fetchHLSVariantURLsFromManager: { url, userAgent in
                    r.managerVariantFetches.append((url, userAgent))
                    return r.managerVariantResult
                },
                cachedHLSVariants: { videoId in
                    r.cachedVariantRequests.append(videoId)
                    return r.cachedVariantsByVideo[videoId]
                },
                cacheHLSVariants: { variants, videoId in
                    r.cachedVariantStores.append((variants, videoId))
                },
                configureHLSPlayback: { userAgent, maximumHeight, requiredVideoCodec in
                    r.configuredHLS.append((userAgent, maximumHeight, requiredVideoCodec))
                },
                setSelectedFormatForCurrentPreference: { r.selectedFormatCalls += 1 },
                makeHLSAsset: { url, options in
                    r.hlsAssetRequests.append((url, options))
                    return AVURLAsset(url: url)
                },
                effectiveQuality: { r.effectiveQuality }
            ),
            sources: .init(
                hasPoToken: { videoId in
                    r.hasPoTokenCalls.append(videoId)
                    return r.hasPoTokenResult
                },
                consumeCachedPlayerInfo: { videoId in
                    r.consumedVideoIds.append(videoId)
                    return r.cachedPlayerInfo
                },
                probeAndroidVRRange: { url, userAgent in
                    r.events.append("probe")
                    r.probeCalls.append((url, userAgent))
                    return r.probeResponse
                },
                youTubeCookies: {
                    r.events.append("cookies")
                    return r.youTubeCookies
                },
                tvEmbeddedEarlyTask: { r.tvEmbeddedEarlyTask },
                setTVEmbeddedEarlyTask: { task in
                    r.tvEmbeddedEarlyTask = task
                    r.setTVEmbeddedTaskCount += 1
                },
                makeTVEmbeddedEarlyTask: { videoId in
                    r.madeTVEmbeddedTaskVideoIds.append(videoId)
                    return Task { r.cachedPlayerInfo }
                }
            )
        )
    }

    // MARK: - Attempt ordering

    @Test("HLS → composition → muxed in order; every attempt stops before the player")
    func tryAllStreams_attemptOrder_hlsCompositionMuxed() async {
        let r = Recorder()
        r.hasPoTokenResult = true
        r.probeResponse = makeHTTPResponse(vrVideoURL, statusCode: 403)
        let info = makePlayerInfo(
            formats: [
                makeVideoFormat(url: vrVideoURL),
                makeAudioFormat(url: audioURL),
                makeMuxedFormat(url: muxedURL),
            ],
            hlsURL: hlsURL)
        let engine = makeEngine(r)

        let won = await engine.tryAllStreams(video: video, info: info, label: "L")

        #expect(won == false)
        // The muxed probe precedes the HLS attempt, the adaptive probe sits
        // between HLS and muxed, and the muxed attempt comes last.
        #expect(
            r.events.filter({ $0.hasPrefix("lastAttempted") || $0 == "probe" })
                == ["lastAttempted:\(hlsURL.absoluteString)", "probe", "lastAttempted:\(muxedURL.absoluteString)"]
        )
        #expect(r.probeCalls.map(\.url) == [vrVideoURL])
        #expect(r.probeCalls.map(\.ua) == [InnerTubeClients.AndroidVR.userAgent])
        #expect(r.hasPoTokenCalls == [video.id])
        // No AVPlayerItem was ever handed to the player.
        #expect(r.player.currentItem == nil)
        #expect(r.cancelItemObserverCount == 0)
    }

    @Test("skipMuxed: the muxed attempt is not made")
    func tryAllStreams_skipMuxed_skipsMuxedAttempt() async {
        let r = Recorder()
        r.hasPoTokenResult = true
        r.probeResponse = makeHTTPResponse(vrVideoURL, statusCode: 403)
        let info = makePlayerInfo(
            formats: [
                makeVideoFormat(url: vrVideoURL),
                makeAudioFormat(url: audioURL),
                makeMuxedFormat(url: muxedURL),
            ],
            hlsURL: hlsURL)
        let engine = makeEngine(r)

        let won = await engine.tryAllStreams(video: video, info: info, label: "L", skipMuxed: true)

        #expect(won == false)
        #expect(r.lastAttemptedURLs == [hlsURL])
        #expect(r.probeCalls.count == 1)
    }

    @Test("muxed attempt resets availableFormats; skipMuxed leaves the richer set")
    func tryAllStreams_muxedLabelResetsFormats() async {
        let muxedInfo = makePlayerInfo(formats: [makeMuxedFormat(url: muxedURL, height: 360)])

        let reset = Recorder()
        reset.availableFormats = [makeVideoFormat(url: plainVideoURL, height: 1080)]
        _ = await makeEngine(reset).tryAllStreams(video: video, info: muxedInfo, label: "L")
        #expect(reset.availableFormats.map(\.height) == [360])

        let skipped = Recorder()
        skipped.availableFormats = [makeVideoFormat(url: plainVideoURL, height: 1080)]
        _ = await makeEngine(skipped).tryAllStreams(
            video: video, info: muxedInfo, label: "L", skipMuxed: true)
        #expect(skipped.availableFormats.map(\.height) == [1080])
    }

    @Test("SABR muxed URL is never handed to attemptURL")
    func tryAllStreams_sabrMuxed_shortCircuits() async {
        let r = Recorder()
        r.availableFormats = [makeVideoFormat(url: plainVideoURL, height: 1080)]
        let info = makePlayerInfo(formats: [makeMuxedFormat(url: sabrMuxedURL)])
        let engine = makeEngine(r)

        let won = await engine.tryAllStreams(video: video, info: info, label: "L")

        #expect(won == false)
        #expect(r.lastAttemptedURLs.isEmpty)
        #expect(r.availableFormats.map(\.height) == [1080])
    }

    @Test("SABR adaptive formats skip composition entirely")
    func tryAllStreams_sabrAdaptive_skipsComposition() async {
        let r = Recorder()
        let info = makePlayerInfo(
            formats: [makeVideoFormat(url: sabrVideoURL), makeAudioFormat(url: audioURL)])
        let engine = makeEngine(r)

        let won = await engine.tryAllStreams(video: video, info: info, label: "L")

        #expect(won == false)
        #expect(r.events.isEmpty)
        #expect(r.probeCalls.isEmpty)
    }

    @Test("rqh=1 adaptive without pot= and a non-VR label skips composition")
    func tryAllStreams_rqhWithoutPot_skipsComposition() async {
        let r = Recorder()
        r.hasPoTokenResult = false
        let info = makePlayerInfo(
            formats: [makeVideoFormat(url: vrVideoURL), makeAudioFormat(url: audioURL)])
        let engine = makeEngine(r)

        let won = await engine.tryAllStreams(video: video, info: info, label: "iOS")

        #expect(won == false)
        #expect(r.hasPoTokenCalls == [video.id])
        #expect(r.probeCalls.isEmpty)
        #expect(r.events.isEmpty)
    }

    @Test("rqh=1 adaptive with pot= attempts composition")
    func tryAllStreams_rqhWithPot_attemptsComposition() async {
        let r = Recorder()
        r.hasPoTokenResult = true
        r.probeResponse = makeHTTPResponse(vrVideoURL, statusCode: 403)
        let info = makePlayerInfo(
            formats: [makeVideoFormat(url: vrVideoURL), makeAudioFormat(url: audioURL)])
        let engine = makeEngine(r)

        _ = await engine.tryAllStreams(video: video, info: info, label: "iOS")

        #expect(r.hasPoTokenCalls == [video.id])
        #expect(r.probeCalls.map(\.url) == [vrVideoURL])
    }

    @Test("AndroidVR label attempts composition without a pot= token")
    func tryAllStreams_androidVRLabel_attemptsComposition() async {
        let r = Recorder()
        r.hasPoTokenResult = false
        r.probeResponse = makeHTTPResponse(vrVideoURL, statusCode: 403)
        let info = makePlayerInfo(
            formats: [makeVideoFormat(url: vrVideoURL), makeAudioFormat(url: audioURL)])
        let engine = makeEngine(r)

        _ = await engine.tryAllStreams(video: video, info: info, label: "AndroidVR/race")

        #expect(r.probeCalls.map(\.url) == [vrVideoURL])
    }

    @Test("cached HLS URL appearing after adaptive failure is attempted with its own info")
    func tryAllStreams_hlsLateCacheBranch() async {
        let r = Recorder()
        r.cachedPlayerInfo = makePlayerInfo(hlsURL: lateHLSURL)
        // Missing-file assets make loadTracks fail fast (no network, no timeout wait),
        // so the non-rqh composition returns false and the cache branch is reached.
        let info = makePlayerInfo(
            formats: [
                makeVideoFormat(url: missingFileVideoURL),
                makeAudioFormat(url: missingFileAudioURL),
            ])
        let engine = makeEngine(r)

        let won = await engine.tryAllStreams(video: video, info: info, label: "L")

        #expect(won == false)
        #expect(r.consumedVideoIds == [video.id])
        #expect(r.lastAttemptedURLs == [lateHLSURL])
    }

    // MARK: - Label pass-through

    @Test("VisionOS label reaches the HLS policy: manager fetch, capped + H.264 master")
    func tryAllStreams_visionOSLabel_usesVisionOSPolicy() async {
        let r = Recorder()
        let info = makePlayerInfo(hlsURL: hlsURL)
        let engine = makeEngine(r)

        _ = await engine.tryAllStreams(video: video, info: info, label: "VisionOS")

        #expect(r.managerVariantFetches.map(\.url) == [hlsURL])
        #expect(r.managerVariantFetches.map(\.ua) == [InnerTubeClients.VisionOS.userAgent])
        #expect(r.variantFetches.isEmpty)
        #expect(r.configuredHLS.map(\.maxH) == [InnerTubeClients.VisionOS.maximumHLSHeight])
        #expect(r.configuredHLS.map(\.codec) == ["avc1"])
    }

    @Test("WebSafari label reaches the HLS policy: view-model fetch, uncapped, no H.264 filter")
    func tryAllStreams_webSafariLabel_usesWebSafariPolicy() async {
        let r = Recorder()
        let info = makePlayerInfo(hlsURL: hlsURL)
        let engine = makeEngine(r)

        _ = await engine.tryAllStreams(video: video, info: info, label: "WebSafari")

        #expect(r.variantFetches == [hlsURL])
        #expect(r.managerVariantFetches.isEmpty)
        #expect(r.configuredHLS.map(\.ua) == [InnerTubeClients.WebSafari.userAgent])
        #expect(r.configuredHLS.map(\.maxH) == [nil])
        #expect(r.configuredHLS.map(\.codec) == [nil])
    }

    // MARK: - attemptURL policy

    @Test("HLS variant selection honours the effective quality cap and fills the picker")
    func attemptURL_hlsVariantSelection() async {
        let r = Recorder()
        r.effectiveQuality = .q720
        r.availableFormats = [
            makeVideoFormat(url: variantURL(360), height: 360),
            makeVideoFormat(url: variantURL(720), height: 720),
            makeVideoFormat(url: variantURL(1080), height: 1080),
        ]
        let variants = [
            360: variantURL(360), 720: variantURL(720), 1080: variantURL(1080),
        ]
        r.cachedVariantsByVideo[video.id] = variants
        let engine = makeEngine(r)

        let won = await engine.attemptURL(
            hlsURL, for: video, info: makePlayerInfo(hlsURL: hlsURL), label: "L/HLS")

        #expect(won == false)
        #expect(r.hlsVariantURLs == variants)
        #expect(r.lastAttemptedURLs == [variantURL(720)])
        #expect(r.hlsAssetRequests.map(\.url) == [variantURL(720)])
        #expect(r.selectedFormatCalls == 1)
    }

    @Test("filtersMasterManifest keeps the master URL even with variants")
    func attemptURL_visionOSKeepsMasterURL() async {
        let r = Recorder()
        r.availableFormats = [makeVideoFormat(url: variantURL(720), height: 720)]
        r.cachedVariantsByVideo[video.id] = [720: variantURL(720)]
        let engine = makeEngine(r)

        _ = await engine.attemptURL(
            hlsURL, for: video, info: makePlayerInfo(hlsURL: hlsURL), label: "VisionOS/HLS")

        #expect(r.lastAttemptedURLs == [hlsURL])
    }

    @Test("HLS attempt never reduces availableFormats; muxed attempt always resets")
    func attemptURL_formatPolicy() async {
        let r = Recorder()
        r.availableFormats = [makeVideoFormat(url: plainVideoURL, height: 1080)]
        let engine = makeEngine(r)
        let info = makePlayerInfo(formats: [makeVideoFormat(url: plainVideoURL, height: 360)])

        _ = await engine.attemptURL(
            plainVideoURL, for: video, info: info, label: "L")
        #expect(r.availableFormats.map(\.height) == [1080])

        _ = await engine.attemptURL(
            muxedURL, for: video, info: info, label: "L/muxed")
        #expect(r.availableFormats.map(\.height) == [360])
    }

    @Test("attemptURL stops at the fix235 guard when cancelled")
    func attemptURL_cancelled_stopsBeforePlayer() async {
        let r = Recorder()
        r.currentVideoID = video.id
        let engine = makeEngine(r)
        let task = Task {
            await engine.attemptURL(
                muxedURL, for: video, info: makePlayerInfo(formats: [makeMuxedFormat(url: muxedURL)]),
                label: "L/muxed")
        }
        task.cancel()

        let won = await task.value

        #expect(won == false)
        #expect(r.player.currentItem == nil)
        #expect(r.cancelItemObserverCount == 0)
    }

    // MARK: - attemptComposition guards

    @Test("rqh=1 non-exempt composition returns before any state touch")
    func attemptComposition_rqhNonExempt_bailsEarly() async {
        let r = Recorder()
        let engine = makeEngine(r)

        let won = await engine.attemptComposition(
            videoURL: webRqhVideoURL, audioURL: audioURL,
            for: video, info: makePlayerInfo(), label: "L")

        #expect(won == false)
        #expect(r.playerInfo == nil)
        #expect(r.availableFormats.isEmpty)
        #expect(r.events.isEmpty)
        #expect(r.probeCalls.isEmpty)
    }

    @Test("AndroidVR rqh=1 probe runs after format/caption updates and 403 bails")
    func attemptComposition_probeOrderAnd403() async {
        let r = Recorder()
        r.probeResponse = makeHTTPResponse(vrVideoURL, statusCode: 403)
        let engine = makeEngine(r)
        let info = makePlayerInfo(
            formats: [makeVideoFormat(url: vrVideoURL), makeAudioFormat(url: audioURL)])

        let won = await engine.attemptComposition(
            videoURL: vrVideoURL, audioURL: audioURL, for: video, info: info, label: "L")

        #expect(won == false)
        #expect(r.events == ["playerInfo", "formats", "captions", "probe"])
        #expect(r.probeCalls.map(\.url) == [vrVideoURL])
        #expect(r.player.currentItem == nil)
    }

    @Test("AndroidVR rqh=1 probe timeout bails before loadTracks")
    func attemptComposition_probeTimeout() async {
        let r = Recorder()
        r.probeResponse = nil
        let engine = makeEngine(r)

        let won = await engine.attemptComposition(
            videoURL: vrVideoURL, audioURL: audioURL, for: video,
            info: makePlayerInfo(), label: "L")

        #expect(won == false)
        #expect(r.probeCalls.count == 1)
    }

    @Test("BotGuard-minted rqh=1 injects cookies before the AndroidVR probe")
    func attemptComposition_botGuardCookiesBeforeProbe() async {
        let r = Recorder()
        r.hasMintedPoToken = true
        r.probeResponse = makeHTTPResponse(vrVideoURL, statusCode: 403)
        let engine = makeEngine(r)

        _ = await engine.attemptComposition(
            videoURL: vrVideoURL, audioURL: audioURL, for: video,
            info: makePlayerInfo(), label: "BotGuardWV")

        #expect(r.events == ["hasMintedPoToken", "playerInfo", "formats", "captions", "cookies", "probe"])
    }

    @Test("TVAuth rqh=1 with Bearer passes the exemption guard")
    func attemptComposition_tvAuthBearer() async {
        let r = Recorder()
        r.hasAuthToken = true
        r.currentAuthToken = "bearer-token"
        r.probeResponse = makeHTTPResponse(vrVideoURL, statusCode: 403)
        let engine = makeEngine(r)

        _ = await engine.attemptComposition(
            videoURL: vrVideoURL, audioURL: audioURL, for: video,
            info: makePlayerInfo(), label: "TVAuth")

        #expect(r.events.contains("hasAuthToken"))
        // The guard reads the token once, the Bearer header injection once more.
        #expect(r.events.filter { $0 == "currentAuthToken" }.count == 2)
        #expect(r.events.suffix(1) == ["probe"])
    }

    // MARK: - Shared-helper injection

    @Test("format dedup and caption preference go through the injected helpers")
    func injectedSharedHelpersAreUsed() async {
        let r = Recorder()
        let engine = makeEngine(r)

        _ = await engine.attemptURL(
            muxedURL, for: video, info: makePlayerInfo(formats: [makeMuxedFormat(url: muxedURL)]),
            label: "L/muxed")

        #expect(r.deduplicateCalls == 1)
        #expect(r.autoApplyCaptionCalls.count == 1)
    }
}
