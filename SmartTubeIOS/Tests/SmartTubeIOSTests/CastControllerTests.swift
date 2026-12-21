import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - CastControllerTests (V3 cast-send)
//
// Pure seams only: the castable-URL policy, content-type derivation,
// the session-state precedence table, and controller behaviour
// against a synchronous fake backend. No live discovery, no network,
// no sleeps, and the shared `CastController` is never touched.
//
// The fake mimics the SDK's callback shapes (session start →
// didConnect, end → didEnd) synchronously on the main actor, which
// is exactly how the real GCK backend reports them.

@MainActor
private final class FakeCastBackend: CastBackend {
    weak var delegate: CastBackendDelegate?

    var discoveredDevices: [CastDeviceInfo] = []
    /// When false, `startSession` fails like the SDK would for an
    /// undiscovered device (returns false, no callbacks).
    var startSessionSucceeds = true
    /// When true, a successful start reports failure asynchronously
    /// shaped like `didFailToStartCastSession` instead of didConnect.
    var failAfterStart = false

    private(set) var discoveryStartCount = 0
    private(set) var startedDeviceIds: [String] = []
    private(set) var loadedMedia: [CastPendingMedia] = []
    private(set) var endSessionCount = 0
    private(set) var playCount = 0
    private(set) var pauseCount = 0
    private(set) var stopPlaybackCount = 0
    private(set) var seekPositions: [TimeInterval] = []

    func startDiscovery() {
        discoveryStartCount += 1
        emitDevices()
    }

    func refreshDevices() {
        emitDevices()
    }

    func emitDevices() {
        delegate?.castBackendDidUpdateDevices(discoveredDevices)
    }

    func emitMediaState(isPlaying: Bool, position: TimeInterval, duration: TimeInterval) {
        delegate?.castBackendDidUpdateMediaState(
            isPlaying: isPlaying, position: position, duration: duration)
    }

    @discardableResult
    func startSession(deviceId: String) -> Bool {
        startedDeviceIds.append(deviceId)
        guard startSessionSucceeds else { return false }
        if failAfterStart {
            delegate?.castBackendDidFail(message: "timed out")
        } else {
            delegate?.castBackendDidConnect(deviceId: deviceId)
        }
        return true
    }

    func endSession() {
        endSessionCount += 1
        delegate?.castBackendDidEndSession()
    }

    @discardableResult
    func loadMedia(_ media: CastPendingMedia) -> Bool {
        loadedMedia.append(media)
        return true
    }

    func play() { playCount += 1 }
    func pause() { pauseCount += 1 }
    func stopPlayback() { stopPlaybackCount += 1 }
    func seek(to position: TimeInterval) { seekPositions.append(position) }
}

// MARK: - URL policy

@Suite("CastMediaURLPolicy (V3)")
struct CastMediaURLPolicyTests {

    @Test("https asset URL passes through unchanged")
    func httpsPassthrough() {
        let url = URL(string: "https://manifest.googlevideo.com/api/manifest/hls_variant/x/index.m3u8")!
        #expect(CastMediaURLPolicy.castableURL(from: url) == url)
    }

    @Test("ytwebhls proxy asset converts back to https")
    func proxySchemeConverts() {
        let proxy = URL(string: "ytwebhls://manifest.googlevideo.com/api/manifest/hls_variant/x/index.m3u8")!
        #expect(
            CastMediaURLPolicy.castableURL(from: proxy)?.absoluteString
                == "https://manifest.googlevideo.com/api/manifest/hls_variant/x/index.m3u8")
    }

    @Test("simulator proxy scheme and loopback hosts are rejected")
    func localSchemesRejected() {
        #expect(CastMediaURLPolicy.castableURL(from: URL(string: "smarttubehls://variant/1.m3u8")!) == nil)
        #expect(CastMediaURLPolicy.castableURL(from: URL(string: "http://127.0.0.1:8080/master.m3u8")!) == nil)
        #expect(CastMediaURLPolicy.castableURL(from: URL(string: "http://localhost:8080/master.m3u8")!) == nil)
        #expect(CastMediaURLPolicy.castableURL(from: nil) == nil)
    }

    @Test("candidate order: asset first, then WK master, then HLS URL")
    func candidateOrder() {
        let asset = URL(string: "https://cdn.example.com/asset.m3u8")!
        let webHLS = URL(string: "https://cdn.example.com/wk.m3u8")!
        let hls = URL(string: "https://cdn.example.com/hls.m3u8")!

        #expect(CastMediaURLPolicy.castableURL(assetURL: asset, webHLSURL: webHLS, hlsURL: hls) == asset)
        // Unusable asset (simulator proxy) falls through to WK master.
        let simProxy = URL(string: "smarttubehls://variant/1.m3u8")!
        #expect(CastMediaURLPolicy.castableURL(assetURL: simProxy, webHLSURL: webHLS, hlsURL: hls) == webHLS)
        // ytwebhls asset converts and still wins over the fallbacks.
        let proxyAsset = URL(string: "ytwebhls://cdn.example.com/asset.m3u8")!
        #expect(
            CastMediaURLPolicy.castableURL(assetURL: proxyAsset, webHLSURL: webHLS, hlsURL: hls)
                == URL(string: "https://cdn.example.com/asset.m3u8"))
        #expect(CastMediaURLPolicy.castableURL(assetURL: nil, webHLSURL: nil, hlsURL: hls) == hls)
        #expect(CastMediaURLPolicy.castableURL(assetURL: nil, webHLSURL: nil, hlsURL: nil) == nil)
    }

    @Test("content type derivation from the URL path")
    func contentTypes() {
        #expect(
            CastMediaURLPolicy.contentType(for: URL(string: "https://x.example.com/master.m3u8")!)
                == "application/x-mpegURL")
        #expect(
            CastMediaURLPolicy.contentType(
                for: URL(string: "https://manifest.googlevideo.com/api/manifest/hls_variant/a/index.m3u8")!)
                == "application/x-mpegURL")
        #expect(CastMediaURLPolicy.contentType(for: URL(string: "https://x.example.com/video.mp4")!) == "video/mp4")
        #expect(
            CastMediaURLPolicy.contentType(for: URL(string: "https://x.example.com/videoplayback?expire=1")!) == nil)
    }
}

// MARK: - State derivation

@Suite("CastStatePolicy (V3)")
struct CastStatePolicyTests {

    @Test("precedence: unavailable > connected > connecting > failed > idle")
    func precedence() {
        #expect(
            CastStatePolicy.derive(
                isAvailable: false, connectingDeviceId: "a", connectedDeviceId: "b", failureMessage: "x")
                == .unavailable)
        #expect(
            CastStatePolicy.derive(
                isAvailable: true, connectingDeviceId: "a", connectedDeviceId: "b", failureMessage: "x")
                == .connected(deviceId: "b"))
        #expect(
            CastStatePolicy.derive(
                isAvailable: true, connectingDeviceId: "a", connectedDeviceId: nil, failureMessage: "x")
                == .connecting(deviceId: "a"))
        #expect(
            CastStatePolicy.derive(
                isAvailable: true, connectingDeviceId: nil, connectedDeviceId: nil, failureMessage: "x")
                == .failed(message: "x"))
        #expect(
            CastStatePolicy.derive(
                isAvailable: true, connectingDeviceId: nil, connectedDeviceId: nil, failureMessage: nil)
                == .idle)
        // Empty failure message is no failure.
        #expect(
            CastStatePolicy.derive(
                isAvailable: true, connectingDeviceId: nil, connectedDeviceId: nil, failureMessage: "")
                == .idle)
    }

    @Test("state flags")
    func flags() {
        #expect(CastSessionState.unavailable.isActiveSession == false)
        #expect(CastSessionState.idle.isActiveSession == false)
        #expect(CastSessionState.connecting(deviceId: "d").isActiveSession == true)
        #expect(CastSessionState.connected(deviceId: "d").isActiveSession == true)
        #expect(CastSessionState.connected(deviceId: "d").deviceId == "d")
        #expect(CastSessionState.failed(message: "x").deviceId == nil)
    }
}

// MARK: - Controller with fake backend

@Suite("CastController (V3)")
@MainActor
struct CastControllerTests {

    private func makeController() -> (CastController, FakeCastBackend) {
        let fake = FakeCastBackend()
        return (CastController(backend: fake), fake)
    }

    @Test("starts idle when a backend exists; devices are deduped and sorted")
    func discoverySorting() {
        let (controller, fake) = makeController()
        #expect(controller.state == .idle)
        #expect(controller.isAvailable)
        #expect(controller.isCasting == false)

        fake.discoveredDevices = [
            CastDeviceInfo(id: "2", name: "Living Room"),
            CastDeviceInfo(id: "1", name: "Bedroom TV"),
            CastDeviceInfo(id: "2", name: "Living Room duplicate"),
        ]
        controller.startDiscovery()
        #expect(fake.discoveryStartCount == 1)
        #expect(controller.devices.map(\.id) == ["1", "2"])
        #expect(controller.devices.first?.name == "Bedroom TV")
    }

    @Test("castCurrent before connect queues media; connect loads it exactly once")
    func pendingMediaLoadsOnConnect() {
        let (controller, fake) = makeController()
        let device = CastDeviceInfo(id: "dev1", name: "Living Room")
        fake.discoveredDevices = [device]
        controller.startDiscovery()

        let url = URL(string: "https://cdn.example.com/master.m3u8")!
        #expect(controller.castCurrent(mediaURL: url, title: "Some video", startPosition: 42) == true)
        #expect(fake.loadedMedia.isEmpty)

        #expect(controller.connect(to: device) == true)
        #expect(fake.startedDeviceIds == ["dev1"])
        #expect(controller.state == .connected(deviceId: "dev1"))
        #expect(controller.isCasting)
        #expect(controller.activeDevice == device)
        #expect(fake.loadedMedia.count == 1)
        #expect(fake.loadedMedia.first?.url == url)
        #expect(fake.loadedMedia.first?.title == "Some video")
        #expect(fake.loadedMedia.first?.startPosition == 42)
    }

    @Test("castCurrent while connected loads immediately")
    func castWhileConnected() {
        let (controller, fake) = makeController()
        let device = CastDeviceInfo(id: "dev1", name: "Living Room")
        #expect(controller.connect(to: device) == true)
        #expect(fake.loadedMedia.isEmpty)

        let url = URL(string: "https://cdn.example.com/other.mp4")!
        #expect(controller.castCurrent(mediaURL: url, title: "Other") == true)
        #expect(fake.loadedMedia.count == 1)
        #expect(fake.loadedMedia.first?.url == url)
        #expect(controller.state == .connected(deviceId: "dev1"))
    }

    @Test("ytwebhls asset URL is converted before it reaches the backend")
    func proxyURLConversionEndToEnd() {
        let (controller, fake) = makeController()
        let device = CastDeviceInfo(id: "dev1", name: "Living Room")
        controller.connect(to: device)
        let proxy = URL(string: "ytwebhls://cdn.example.com/master.m3u8")!
        #expect(controller.castCurrent(mediaURL: proxy, title: "Proxied") == true)
        #expect(fake.loadedMedia.first?.url.absoluteString == "https://cdn.example.com/master.m3u8")
    }

    @Test("non-castable URL is rejected and surfaces a failed state")
    func nonCastableRejected() {
        let (controller, fake) = makeController()
        let simProxy = URL(string: "smarttubehls://variant/1.m3u8")!
        #expect(controller.castCurrent(mediaURL: simProxy, title: "Nope") == false)
        #expect(fake.loadedMedia.isEmpty)
        if case .failed = controller.state {
            // expected
        } else {
            #expect(Bool(false), "expected .failed, got \(controller.state)")
        }
    }

    @Test("failed session start clears connecting state and queued media")
    func startFailure() {
        let (controller, fake) = makeController()
        fake.startSessionSucceeds = false
        let device = CastDeviceInfo(id: "dev1", name: "Living Room")
        #expect(controller.castCurrent(mediaURL: URL(string: "https://cdn.example.com/a.m3u8")!, title: "A") == true)
        #expect(controller.connect(to: device) == false)
        #expect(controller.isCasting == false)
        if case .failed = controller.state {
            // expected
        } else {
            #expect(Bool(false), "expected .failed, got \(controller.state)")
        }

        // A later successful connect must not resurrect the stale
        // queued media from the failed attempt.
        fake.startSessionSucceeds = true
        #expect(controller.connect(to: device) == true)
        #expect(fake.loadedMedia.isEmpty)
        #expect(controller.state == .connected(deviceId: "dev1"))
    }

    @Test("backend-reported failure after start lands in failed state")
    func backendFailure() {
        let (controller, fake) = makeController()
        fake.failAfterStart = true
        let device = CastDeviceInfo(id: "dev1", name: "Living Room")
        #expect(controller.connect(to: device) == true)
        #expect(controller.state == .failed(message: "timed out"))
        #expect(controller.activeDevice == nil)
    }

    @Test("remote controls forward only while connected; disconnect resets everything")
    func remoteControls() {
        let (controller, fake) = makeController()
        // Not connected: everything is a no-op.
        controller.play()
        controller.pause()
        controller.seek(to: 10)
        controller.stopPlayback()
        #expect(fake.playCount == 0)
        #expect(fake.pauseCount == 0)
        #expect(fake.seekPositions.isEmpty)
        #expect(fake.stopPlaybackCount == 0)

        let device = CastDeviceInfo(id: "dev1", name: "Living Room")
        controller.connect(to: device)
        controller.play()
        controller.pause()
        controller.seek(to: 30)
        controller.seek(to: -5)
        controller.stopPlayback()
        #expect(fake.playCount == 1)
        #expect(fake.pauseCount == 1)
        #expect(fake.seekPositions == [30, 0])
        #expect(fake.stopPlaybackCount == 1)

        fake.emitMediaState(isPlaying: true, position: 12, duration: 600)
        #expect(controller.isRemotePlaying)
        #expect(controller.remotePosition == 12)
        #expect(controller.remoteDuration == 600)

        controller.disconnect()
        #expect(fake.endSessionCount == 1)
        #expect(controller.state == .idle)
        #expect(controller.activeDevice == nil)
        #expect(controller.isRemotePlaying == false)
        #expect(controller.remotePosition == 0)
        #expect(controller.remoteDuration == 0)
    }

    @Test("second connect while a session is active is ignored")
    func connectWhileActiveIgnored() {
        let (controller, fake) = makeController()
        let device = CastDeviceInfo(id: "dev1", name: "Living Room")
        let other = CastDeviceInfo(id: "dev2", name: "Bedroom TV")
        #expect(controller.connect(to: device) == true)
        #expect(controller.connect(to: other) == true)
        #expect(fake.startedDeviceIds == ["dev1"])
        #expect(controller.state == .connected(deviceId: "dev1"))
    }

    @Test("empty device name falls back to a display name")
    func displayNameFallback() {
        #expect(CastDeviceInfo(id: "x", name: "").displayName.isEmpty == false)
        #expect(CastDeviceInfo(id: "x", name: "TV").displayName == "TV")
    }
}

// MARK: - TOS on-demand cast resolution (V5-tos-cast-resolve)
//
// Pure selection only: TOS stores no stream URL, so the tap-time
// resolver picks muxed > HLS > none over the Web/Android download
// player infos, with every candidate through CastMediaURLPolicy.
// No network, no VM instance, no sleeps.

@Suite("TOSCastURLSelection (V5)")
struct TOSCastURLSelectionTests {

    private func makeInfo(formats: [VideoFormat] = [], hlsURL: URL? = nil) -> PlayerInfo {
        PlayerInfo(
            video: Video(id: "abc", title: "T", channelTitle: "C", thumbnailURL: nil),
            formats: formats,
            hlsURL: hlsURL,
            dashURL: nil,
            captionTracks: [],
            trackingURLs: nil,
            endCards: [])
    }

    private func muxed(bitrate: Int, url: String) -> VideoFormat {
        VideoFormat(
            label: "720p", width: 1280, height: 720, fps: 30,
            mimeType: "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\"",
            url: URL(string: url), bitrate: bitrate)
    }

    private func adaptiveVideo(bitrate: Int, url: String) -> VideoFormat {
        VideoFormat(
            label: "720p", width: 1280, height: 720, fps: 30,
            mimeType: "video/mp4; codecs=\"avc1.640028\"",
            url: URL(string: url), bitrate: bitrate)
    }

    @Test("muxed MP4 wins over the HLS master, highest bitrate muxed first")
    func muxedPreferredOverHLS() {
        let hls = URL(string: "https://cdn.example.com/master.m3u8")!
        let web = makeInfo(
            formats: [
                muxed(bitrate: 1_000_000, url: "https://cdn.example.com/m-low.mp4"),
                muxed(bitrate: 2_500_000, url: "https://cdn.example.com/m-high.mp4"),
                adaptiveVideo(bitrate: 9_000_000, url: "https://cdn.example.com/v-high.mp4"),
            ],
            hlsURL: hls)
        let selection = TOSPlayerViewModel.castSelection(webInfo: web, androidInfo: nil)
        #expect(selection == .muxed(URL(string: "https://cdn.example.com/m-high.mp4")!))
        #expect(selection.url == URL(string: "https://cdn.example.com/m-high.mp4"))
    }

    @Test("HLS master is the fallback when no muxed MP4 resolves")
    func hlsFallbackWhenNoMuxed() {
        let hls = URL(string: "https://cdn.example.com/master.m3u8")!
        let web = makeInfo(
            formats: [adaptiveVideo(bitrate: 4_000_000, url: "https://cdn.example.com/v720.mp4")])
        let android = makeInfo(hlsURL: hls)
        #expect(
            TOSPlayerViewModel.castSelection(webInfo: web, androidInfo: android) == .hls(hls))
    }

    @Test("Android muxed is used when the Web info contributes none")
    func androidMuxedFallback() {
        let android = makeInfo(
            formats: [muxed(bitrate: 800_000, url: "https://cdn.example.com/android.mp4")])
        #expect(
            TOSPlayerViewModel.castSelection(webInfo: nil, androidInfo: android)
                == .muxed(URL(string: "https://cdn.example.com/android.mp4")!))
    }

    @Test("policy-rejected muxed URLs fall through to the HLS master")
    func rejectedMuxedFallsThroughToHLS() {
        // Loopback muxed URL: bestMuxedDownloadURL returns it, the cast
        // policy rejects it, so resolution must not fail outright.
        let loopback = makeInfo(
            formats: [muxed(bitrate: 1_000_000, url: "http://127.0.0.1:8080/m.mp4")])
        let hls = URL(string: "https://cdn.example.com/master.m3u8")!
        let android = makeInfo(hlsURL: hls)
        #expect(
            TOSPlayerViewModel.castSelection(webInfo: loopback, androidInfo: android) == .hls(hls))
    }

    @Test("proxy-scheme and loopback candidates are rejected end to end")
    func policyRejectionCases() {
        // Simulator proxy scheme on both the muxed format and the HLS URL.
        let proxied = makeInfo(
            formats: [muxed(bitrate: 1_000_000, url: "smarttubehls://cdn.example.com/m.mp4")],
            hlsURL: URL(string: "smarttubehls://cdn.example.com/master.m3u8"))
        #expect(TOSPlayerViewModel.castSelection(webInfo: proxied, androidInfo: nil) == .none)

        // ytwebhls converts back to https through the same policy.
        let ytProxy = makeInfo(hlsURL: URL(string: "ytwebhls://cdn.example.com/master.m3u8"))
        #expect(
            TOSPlayerViewModel.castSelection(webInfo: ytProxy, androidInfo: nil)
                == .hls(URL(string: "https://cdn.example.com/master.m3u8")!))
    }

    @Test("nothing resolves to .none")
    func noneWhenNothingCastable() {
        #expect(TOSPlayerViewModel.castSelection(webInfo: nil, androidInfo: nil) == .none)
        #expect(
            TOSPlayerViewModel.castSelection(
                webInfo: makeInfo(), androidInfo: makeInfo()) == .none)
        #expect(TOSCastURLSelection.none.url == nil)
    }
}
