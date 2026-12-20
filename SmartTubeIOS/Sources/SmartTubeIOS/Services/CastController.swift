import Foundation
import Observation
import SmartTubeIOSCore
import os

#if os(iOS)
import GoogleCast
#endif

private let castLog = Logger(subsystem: appSubsystem, category: "Cast")

// MARK: - CastController (V3 cast-send)
//
// Google Chromecast sending via the official Google Cast iOS Sender SDK.
//
// SDK choice (verified 2026-12-20): Google publishes no SwiftPM git
// repository for the Cast SDK (there is no `google/GoogleCastSDKiOS`);
// the official distribution is the static xcframework zip vendored by
// the `google-cast-sdk` CocoaPod from dl.google.com. `Package.swift`
// therefore declares that exact zip as a remote `.binaryTarget`
// (GoogleCast 4.8.6, checksum-pinned). SwiftPM resolves the nested
// `GoogleCast.xcframework` inside the zip; the package and an
// iOS-simulator app build link it successfully (including the
// GTMSessionFetcher package its podspec depends on). The binary is static,
// so Personal-Team signing needs no extra step for the framework
// itself (no code-sign-on-copy of a dynamic framework is involved).
//
// Scope of this implementation:
// - Default Media Receiver only (`kGCKDefaultMediaReceiverApplicationID`,
//   CC1AD845). No custom receiver registration, no CastVideos sample
//   app id.
// - iOS only. The xcframework ships ios-arm64 + ios-simulator slices
//   and nothing for macOS/tvOS, so the SPM dependency is conditioned
//   `.when(platforms: [.iOS])` and this controller reports
//   `.unavailable` on other platforms (the cast button stays hidden).
// - Custom SwiftUI device picker + remote controls (play / pause /
//   seek / stop / disconnect) instead of the SDK's UIKit controllers
//   (`GCKUICastContainerViewController` and friends), which do not
//   fit this SwiftUI app. AirPlay is untouched and independent.
//
// Honest limitations (device smoke §11 still required):
// - The *receiver* fetches the media URL itself. Only real http(s)
//   URLs are castable: the phone-only `ytwebhls://` HLS proxy scheme
//   is converted back to https (`CastMediaURLPolicy`), and the
//   simulator-only `smarttubehls://` scheme is rejected. Streams
//   whose phone playback depends on proxy rewriting (n-challenge
//   solving, PoToken injection, googlevideo cookies, language
//   filtering — see `YTHLSProxyLoader`) may therefore fail on the
//   receiver even though they play on the phone.
// - Real discovery/playback cannot be proven in the Simulator; it
//   needs a physical Chromecast on the same LAN. SPM embeds the
//   SDK's resource bundles under `Frameworks/GoogleCast.framework`
//   in the built app (verified); that the SDK's bundle lookup in
//   static-link mode finds them at first picker open is part of
//   that same device smoke.
// - TOS (embed) player: deliberately no cast button. `TOSPlayerView`
//   plays a `blob:`/MSE stream inside WKWebView and
//   `TOSPlayerViewModel` stores no direct https stream URL a receiver
//   could fetch, and extracting one cheaply is not possible (see the
//   comment at the TOS airPlay row). No fake button is shown there.

// MARK: - Pure value types

/// One discovered Cast receiver, platform-independent. `id` is the
/// SDK device's `uniqueID` (category + device id).
public struct CastDeviceInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let modelName: String?

    public init(id: String, name: String, modelName: String? = nil) {
        self.id = id
        self.name = name
        self.modelName = modelName
    }

    /// Name shown in the picker; discovered devices always carry a
    /// friendly name in practice, this only guards the empty case.
    public var displayName: String {
        name.isEmpty ? String(localized: "Chromecast", bundle: .module) : name
    }
}

/// Session state derived from the backend's connecting/connected/
/// failed facts. `deviceId` matches `CastDeviceInfo.id`.
public enum CastSessionState: Equatable, Sendable {
    /// Cast is not available on this platform/build (no backend).
    case unavailable
    /// Backend present, no session.
    case idle
    case connecting(deviceId: String)
    case connected(deviceId: String)
    case failed(message: String)

    public var deviceId: String? {
        switch self {
        case .connecting(let id), .connected(let id): return id
        case .unavailable, .idle, .failed: return nil
        }
    }

    public var isConnecting: Bool {
        if case .connecting = self { return true }
        return false
    }

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    /// A session exists or is being established.
    public var isActiveSession: Bool { isConnecting || isConnected }
}

/// Pure precedence for turning backend facts into a session state:
/// unavailable > connected > connecting > failed > idle.
public enum CastStatePolicy {
    public static func derive(
        isAvailable: Bool,
        connectingDeviceId: String?,
        connectedDeviceId: String?,
        failureMessage: String?
    ) -> CastSessionState {
        guard isAvailable else { return .unavailable }
        if let connectedDeviceId { return .connected(deviceId: connectedDeviceId) }
        if let connectingDeviceId { return .connecting(deviceId: connectingDeviceId) }
        if let failureMessage, !failureMessage.isEmpty {
            return .failed(message: failureMessage)
        }
        return .idle
    }
}

/// Media queued for the receiver once a session connects (or loaded
/// immediately when already connected).
public struct CastPendingMedia: Equatable, Sendable {
    public let url: URL
    public let title: String
    public let subtitle: String?
    public let thumbnailURL: URL?
    /// Playhead position to start at (the phone's current position
    /// when the user picked the device).
    public let startPosition: TimeInterval

    init(
        url: URL,
        title: String,
        subtitle: String? = nil,
        thumbnailURL: URL? = nil,
        startPosition: TimeInterval = 0
    ) {
        self.url = url
        self.title = title
        self.subtitle = subtitle
        self.thumbnailURL = thumbnailURL
        self.startPosition = startPosition
    }
}

// MARK: - Castable-URL policy (pure)

/// Decides which of the player's current URLs a Cast receiver can
/// actually fetch. The receiver runs on the TV, so phone-local
/// schemes (`ytwebhls://` HLS proxy, `smarttubehls://` simulator
/// proxy, loopback hosts) can never work as-is.
public enum CastMediaURLPolicy {

    /// First castable URL among the current AVPlayer asset URL, the
    /// WKWebView-HLS master URL and the InnerTube HLS URL, in that
    /// order. The asset URL is preferred because it is exactly what
    /// is playing (quality variant included); the hand-off URLs are
    /// fallbacks for proxy-scheme assets.
    public static func castableURL(
        assetURL: URL?,
        webHLSURL: URL?,
        hlsURL: URL?
    ) -> URL? {
        for candidate in [assetURL, webHLSURL, hlsURL] {
            if let resolved = castableURL(from: candidate) {
                return resolved
            }
        }
        return nil
    }

    /// Resolves one URL to a receiver-fetchable http(s) URL, or nil.
    /// `ytwebhls://` (the `YTHLSProxyLoader` scheme) converts back to
    /// its https origin via `URL.realURL`; every other non-http(s)
    /// scheme and loopback hosts are rejected.
    public static func castableURL(from url: URL?) -> URL? {
        guard let url else { return nil }
        var candidate = url
        if candidate.scheme == "ytwebhls" {
            guard let real = candidate.realURL else { return nil }
            candidate = real
        }
        guard let scheme = candidate.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            let host = candidate.host, !host.isEmpty,
            !isLoopbackHost(host)
        else { return nil }
        return candidate
    }

    static func isLoopbackHost(_ host: String) -> Bool {
        let lowered = host.lowercased()
        return lowered == "localhost"
            || lowered == "::1"
            || lowered.hasPrefix("127.")
    }

    /// MIME type handed to the receiver, derived from the URL path.
    /// Nil means "unknown" — the builder then sends no content type
    /// and the receiver sniffs (progressive mp4/HLS both work).
    public static func contentType(for url: URL) -> String? {
        let path = url.path.lowercased()
        if path.hasSuffix(".m3u8") || path.contains(".m3u8")
            || path.contains("/manifest/") || path.contains("hls")
        {
            return "application/x-mpegURL"
        }
        switch url.pathExtension.lowercased() {
        case "mp4", "m4v": return "video/mp4"
        case "mov": return "video/quicktime"
        case "webm": return "video/webm"
        case "mp3": return "audio/mpeg"
        case "m4a": return "audio/mp4"
        default: return nil
        }
    }
}

// MARK: - Backend seam

/// Events a backend (real SDK or test fake) reports to the
/// controller. All callbacks land on the main actor.
@MainActor
protocol CastBackendDelegate: AnyObject {
    func castBackendDidUpdateDevices(_ devices: [CastDeviceInfo])
    func castBackendDidConnect(deviceId: String)
    func castBackendDidEndSession()
    func castBackendDidFail(message: String)
    func castBackendDidUpdateMediaState(isPlaying: Bool, position: TimeInterval, duration: TimeInterval)
}

/// The Cast operations the controller needs. The real implementation
/// (`GCKCastBackend`, iOS only) wraps GCKCastContext's discovery and
/// session managers; tests substitute a synchronous fake. No live
/// discovery or network happens in unit tests.
@MainActor
protocol CastBackend: AnyObject {
    var delegate: CastBackendDelegate? { get set }
    func startDiscovery()
    func refreshDevices()
    @discardableResult func startSession(deviceId: String) -> Bool
    func endSession()
    @discardableResult func loadMedia(_ media: CastPendingMedia) -> Bool
    func play()
    func pause()
    func stopPlayback()
    func seek(to position: TimeInterval)
}

// MARK: - CastController

/// Observable owner of Cast discovery + session state, held by the
/// player top bar. There is exactly one Cast session per app (the
/// SDK's `GCKCastContext` is itself a singleton), so the shared
/// instance mirrors `PlayerButtonLayoutStore.shared` /
/// `PopupHomeNavigator.shared`; tests never touch it and instead
/// inject a fake backend through `init(backend:)`.
@MainActor
@Observable
public final class CastController {

    /// Shared controller used by the player UI. Creating it does not
    /// touch the SDK: `GCKCastContext` is initialized lazily on the
    /// first discovery/session request.
    public static let shared = CastController()

    public private(set) var devices: [CastDeviceInfo] = []
    public private(set) var state: CastSessionState = .unavailable
    /// Device of the active (connecting/connected) session, kept as a
    /// snapshot so the UI can name it even if discovery rotates.
    public private(set) var activeDevice: CastDeviceInfo?
    /// Last remote playback state reported by the receiver.
    public private(set) var isRemotePlaying: Bool = false
    public private(set) var remotePosition: TimeInterval = 0
    public private(set) var remoteDuration: TimeInterval = 0

    @ObservationIgnored private let backend: (any CastBackend)?
    @ObservationIgnored private var pendingMedia: CastPendingMedia?
    @ObservationIgnored private var connectingDeviceId: String?
    @ObservationIgnored private var connectedDeviceId: String?
    @ObservationIgnored private var failureMessage: String?

    public init() {
        self.backend = Self.makeDefaultBackend()
        self.state = CastStatePolicy.derive(
            isAvailable: backend != nil,
            connectingDeviceId: nil,
            connectedDeviceId: nil,
            failureMessage: nil
        )
        backend?.delegate = self
    }

    /// Test seam: synchronous fake in, no SDK, no shared state.
    init(backend: any CastBackend) {
        self.backend = backend
        self.state = .idle
        backend.delegate = self
    }

    private static func makeDefaultBackend() -> (any CastBackend)? {
        #if os(iOS)
        GCKCastBackend()
        #else
        nil
        #endif
    }

    // MARK: Derived state

    /// False on platforms without a Cast backend (macOS/tvOS): the
    /// cast button hides itself instead of offering a dead action.
    public var isAvailable: Bool { backend != nil }

    public var isCasting: Bool { state.isActiveSession }

    private func syncState() {
        state = CastStatePolicy.derive(
            isAvailable: backend != nil,
            connectingDeviceId: connectingDeviceId,
            connectedDeviceId: connectedDeviceId,
            failureMessage: failureMessage
        )
    }

    // MARK: Discovery

    public func startDiscovery() {
        backend?.startDiscovery()
    }

    public func refreshDevices() {
        backend?.refreshDevices()
    }

    // MARK: Casting

    /// Casts `mediaURL` (converted through `CastMediaURLPolicy`
    /// first). Loads immediately when a session is connected,
    /// otherwise queues the media for `connect(to:)` to load once
    /// the session is up. Returns false when Cast is unavailable or
    /// the URL is not receiver-fetchable.
    @discardableResult
    public func castCurrent(
        mediaURL: URL,
        title: String,
        subtitle: String? = nil,
        thumbnailURL: URL? = nil,
        startPosition: TimeInterval = 0
    ) -> Bool {
        guard let url = CastMediaURLPolicy.castableURL(from: mediaURL) else {
            castLog.notice(
                "[cast] castCurrent rejected non-castable URL scheme=\(mediaURL.scheme ?? "nil")")
            if !state.isActiveSession {
                failureMessage = String(
                    localized: "This video can't be cast — no playable stream URL is available.",
                    bundle: .module)
                syncState()
            }
            return false
        }
        return castCurrent(
            CastPendingMedia(
                url: url,
                title: title,
                subtitle: subtitle,
                thumbnailURL: thumbnailURL,
                startPosition: startPosition
            ))
    }

    @discardableResult
    public func castCurrent(_ media: CastPendingMedia) -> Bool {
        guard backend != nil else { return false }
        pendingMedia = media
        failureMessage = nil
        if state.isConnected {
            let loaded = backend?.loadMedia(media) ?? false
            pendingMedia = nil
            if !loaded {
                // Local failure only (no media client / unbuildable
                // media info); the session itself stays connected so
                // the user can retry or stop casting from the picker.
                castLog.error("[cast] loadMedia failed while connected")
                failureMessage = String(
                    localized: "The receiver rejected this video.", bundle: .module)
            }
            syncState()
            return loaded
        }
        syncState()
        return true
    }

    /// Starts a session with `device`. Any queued media (see
    /// `castCurrent`) is loaded by the connect callback.
    @discardableResult
    public func connect(to device: CastDeviceInfo) -> Bool {
        guard let backend else { return false }
        guard !state.isActiveSession else { return true }
        connectingDeviceId = device.id
        activeDevice = device
        failureMessage = nil
        syncState()
        let started = backend.startSession(deviceId: device.id)
        if !started {
            castLog.notice("[cast] startSession returned false device=\(device.id)")
            connectingDeviceId = nil
            activeDevice = nil
            pendingMedia = nil
            failureMessage = String(
                localized: "Couldn't connect to that device.", bundle: .module)
            syncState()
        }
        return started
    }

    /// Ends the Cast session (playback stops on the receiver).
    public func disconnect() {
        pendingMedia = nil
        connectedDeviceId = nil
        connectingDeviceId = nil
        activeDevice = nil
        isRemotePlaying = false
        backend?.endSession()
        syncState()
    }

    // MARK: Remote playback controls

    public func play() {
        guard state.isConnected else { return }
        backend?.play()
    }

    public func pause() {
        guard state.isConnected else { return }
        backend?.pause()
    }

    /// Stops the remote media item; the session itself stays up.
    public func stopPlayback() {
        guard state.isConnected else { return }
        backend?.stopPlayback()
        isRemotePlaying = false
    }

    public func seek(to position: TimeInterval) {
        guard state.isConnected else { return }
        backend?.seek(to: max(0, position))
        remotePosition = max(0, position)
    }
}

// MARK: - Backend delegate (controller side)

extension CastController: CastBackendDelegate {

    func castBackendDidUpdateDevices(_ devices: [CastDeviceInfo]) {
        // Dedupe by id, then sort for a stable picker order (the SDK
        // already sorts by friendly name; doing it here too keeps the
        // fake-backend tests deterministic).
        var seen = Set<String>()
        let unique = devices.filter { seen.insert($0.id).inserted }
        self.devices = unique.sorted {
            $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
    }

    func castBackendDidConnect(deviceId: String) {
        connectedDeviceId = deviceId
        connectingDeviceId = nil
        failureMessage = nil
        if activeDevice?.id != deviceId {
            activeDevice =
                devices.first(where: { $0.id == deviceId })
                ?? CastDeviceInfo(id: deviceId, name: deviceId)
        }
        syncState()
        // Load whatever castCurrent queued while connecting. Done
        // after the state flip so a synchronous fake/real callback
        // ordering cannot re-enter with stale state.
        guard let media = pendingMedia else { return }
        pendingMedia = nil
        if backend?.loadMedia(media) != true {
            // Session is up but the local load could not be issued;
            // keep the connected state (picker shows Stop Casting)
            // rather than tearing the session down under the SDK.
            castLog.error("[cast] loadMedia failed after connect device=\(deviceId)")
        }
    }

    func castBackendDidEndSession() {
        connectedDeviceId = nil
        connectingDeviceId = nil
        activeDevice = nil
        pendingMedia = nil
        isRemotePlaying = false
        remotePosition = 0
        remoteDuration = 0
        syncState()
    }

    func castBackendDidFail(message: String) {
        castLog.error("[cast] session failed: \(message, privacy: .public)")
        connectedDeviceId = nil
        connectingDeviceId = nil
        activeDevice = nil
        pendingMedia = nil
        isRemotePlaying = false
        failureMessage = message
        syncState()
    }

    func castBackendDidUpdateMediaState(
        isPlaying: Bool, position: TimeInterval, duration: TimeInterval
    ) {
        self.isRemotePlaying = isPlaying
        self.remotePosition = position
        if duration > 0 { self.remoteDuration = duration }
    }
}

// MARK: - Real SDK backend (iOS only)

#if os(iOS)
/// Wraps `GCKCastContext` discovery/session/media control for the
/// Default Media Receiver. All SDK calls happen on the main thread
/// (the SDK requires it); ObjC listener callbacks arrive there too
/// and hop through `MainActor.assumeIsolated`.
@MainActor
final class GCKCastBackend: NSObject, CastBackend {

    weak var delegate: CastBackendDelegate?
    private var isContextStarted = false
    private weak var remoteMediaClient: GCKRemoteMediaClient?

    // MARK: Context

    /// Lazily initializes the SDK singleton with the Default Media
    /// Receiver criteria and registers our listeners exactly once.
    /// Discovery autostart is disabled: scanning only runs while
    /// the picker asks for it (`startDiscovery()`), and the SDK's
    /// own first-tap interstitial (tied to `GCKUICastButton`, which
    /// we do not use) is switched off.
    private func ensureContext() -> GCKCastContext {
        if GCKCastContext.isSharedInstanceInitialized() {
            let context = GCKCastContext.sharedInstance()
            registerListenersOnce(with: context)
            return context
        }
        let criteria = GCKDiscoveryCriteria(
            applicationID: kGCKDefaultMediaReceiverApplicationID)
        let options = GCKCastOptions(discoveryCriteria: criteria)
        options.disableDiscoveryAutostart = true
        options.startDiscoveryAfterFirstTapOnCastButton = false
        GCKCastContext.setSharedInstanceWith(options)
        let context = GCKCastContext.sharedInstance()
        registerListenersOnce(with: context)
        castLog.notice("[cast] GCKCastContext initialized (Default Media Receiver)")
        return context
    }

    private func registerListenersOnce(with context: GCKCastContext) {
        guard !isContextStarted else { return }
        isContextStarted = true
        context.discoveryManager.add(self)
        context.sessionManager.add(self)
    }

    // MARK: CastBackend

    func startDiscovery() {
        let manager = ensureContext().discoveryManager
        manager.startDiscovery()
        refreshDevices()
    }

    func refreshDevices() {
        guard isContextStarted, GCKCastContext.isSharedInstanceInitialized() else { return }
        let manager = GCKCastContext.sharedInstance().discoveryManager
        var discovered: [CastDeviceInfo] = []
        discovered.reserveCapacity(Int(manager.deviceCount))
        for index in 0..<Int(manager.deviceCount) {
            let device = manager.device(at: UInt(index))
            discovered.append(
                CastDeviceInfo(
                    id: device.uniqueID,
                    name: device.friendlyName ?? device.modelName ?? "",
                    modelName: device.modelName
                ))
        }
        delegate?.castBackendDidUpdateDevices(discovered)
    }

    @discardableResult
    func startSession(deviceId: String) -> Bool {
        let context = ensureContext()
        guard let device = context.discoveryManager.device(withUniqueID: deviceId) else {
            castLog.notice("[cast] device no longer discovered id=\(deviceId, privacy: .public)")
            refreshDevices()
            return false
        }
        return context.sessionManager.startSession(with: device)
    }

    func endSession() {
        guard isContextStarted, GCKCastContext.isSharedInstanceInitialized() else { return }
        _ = GCKCastContext.sharedInstance().sessionManager.endSession()
    }

    @discardableResult
    func loadMedia(_ media: CastPendingMedia) -> Bool {
        guard isContextStarted, GCKCastContext.isSharedInstanceInitialized(),
            let client = GCKCastContext.sharedInstance().sessionManager.currentCastSession?
                .remoteMediaClient
        else { return false }

        let metadata = GCKMediaMetadata(metadataType: .movie)
        metadata.setString(media.title, forKey: kGCKMetadataKeyTitle)
        if let subtitle = media.subtitle, !subtitle.isEmpty {
            metadata.setString(subtitle, forKey: kGCKMetadataKeySubtitle)
        }
        if let thumbnailURL = media.thumbnailURL {
            metadata.addImage(GCKImage(url: thumbnailURL, width: 640, height: 360))
        }

        let builder = GCKMediaInformationBuilder(contentURL: media.url)
        builder.streamType = .buffered
        if let contentType = CastMediaURLPolicy.contentType(for: media.url) {
            builder.contentType = contentType
        }
        builder.metadata = metadata
        let mediaInformation = builder.build()

        let loadDataBuilder = GCKMediaLoadRequestDataBuilder()
        loadDataBuilder.mediaInformation = mediaInformation
        loadDataBuilder.autoplay = true
        if media.startPosition > 0 {
            loadDataBuilder.startTime = media.startPosition
        }
        let request = client.loadMedia(with: loadDataBuilder.build())
        castLog.notice(
            "[cast] loadMedia issued requestID=\(request.requestID) host=\(media.url.host ?? "nil", privacy: .public)")
        return true
    }

    func play() {
        _ = remoteMediaClient?.play()
    }

    func pause() {
        _ = remoteMediaClient?.pause()
    }

    func stopPlayback() {
        _ = remoteMediaClient?.stop()
    }

    func seek(to position: TimeInterval) {
        let options = GCKMediaSeekOptions()
        options.interval = position
        options.relative = false
        options.resumeState = .unchanged
        _ = remoteMediaClient?.seek(with: options)
    }
}

// MARK: - SDK listeners (ObjC callbacks; SDK invokes on main thread)

extension GCKCastBackend: GCKDiscoveryManagerListener {

    nonisolated func didUpdateDeviceList() {
        MainActor.assumeIsolated { refreshDevices() }
    }
}

extension GCKCastBackend: GCKSessionManagerListener {

    // Only Sendable values are captured into the isolated closures
    // below (Swift 6 region checking rejects sending the SDK's
    // session/client objects across); the media client is re-fetched
    // from the shared context inside, where it is main-actor local.
    nonisolated func sessionManager(
        _ manager: GCKSessionManager, didStart session: GCKCastSession
    ) {
        let deviceId = session.device.uniqueID
        MainActor.assumeIsolated {
            let client =
                GCKCastContext.sharedInstance().sessionManager.currentCastSession?
                .remoteMediaClient
            remoteMediaClient = client
            client?.add(self)
            delegate?.castBackendDidConnect(deviceId: deviceId)
        }
    }

    nonisolated func sessionManager(
        _ manager: GCKSessionManager, didResume session: GCKCastSession
    ) {
        let deviceId = session.device.uniqueID
        MainActor.assumeIsolated {
            let client =
                GCKCastContext.sharedInstance().sessionManager.currentCastSession?
                .remoteMediaClient
            remoteMediaClient = client
            client?.add(self)
            delegate?.castBackendDidConnect(deviceId: deviceId)
        }
    }

    nonisolated func sessionManager(
        _ manager: GCKSessionManager,
        didEnd session: GCKCastSession,
        withError error: Error?
    ) {
        MainActor.assumeIsolated {
            remoteMediaClient = nil
            if let error {
                delegate?.castBackendDidFail(message: error.localizedDescription)
            } else {
                delegate?.castBackendDidEndSession()
            }
        }
    }

    nonisolated func sessionManager(
        _ manager: GCKSessionManager,
        didFailToStart session: GCKCastSession,
        withError error: Error
    ) {
        MainActor.assumeIsolated {
            remoteMediaClient = nil
            delegate?.castBackendDidFail(message: error.localizedDescription)
        }
    }

    nonisolated func sessionManager(
        _ manager: GCKSessionManager,
        didSuspend session: GCKCastSession,
        with reason: GCKConnectionSuspendReason
    ) {
        // The SDK auto-resumes suspended sessions on foreground
        // (`didResume` re-connects above); until then the
        // session is not usable, so surface it as ended.
        MainActor.assumeIsolated {
            castLog.notice("[cast] session suspended; awaiting SDK resume")
            delegate?.castBackendDidEndSession()
        }
    }
}

extension GCKCastBackend: GCKRemoteMediaClientListener {

    nonisolated func remoteMediaClient(
        _ client: GCKRemoteMediaClient, didUpdate mediaStatus: GCKMediaStatus?
    ) {
        let isPlaying = mediaStatus?.playerState == .playing
        let position = mediaStatus?.streamPosition ?? 0
        let duration = mediaStatus?.mediaInformation?.streamDuration ?? 0
        MainActor.assumeIsolated {
            delegate?.castBackendDidUpdateMediaState(
                isPlaying: isPlaying,
                position: position,
                duration: duration
            )
        }
    }
}
#endif
