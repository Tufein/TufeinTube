#if canImport(WebKit)
@preconcurrency import AVFoundation
import Foundation
import SmartTubeIOSCore
import os

#if canImport(WebKit)
import WebKit
#endif

private let playerLog = CrashlyticsLogger(category: "Player")

// MARK: - BotGuardWVStreamSource (WS4 step 3)
//
// Extraction of the BotGuardWV attempt from `PlaybackViewModel+Fallback.swift`
// (`racePathA`), zero behavior change: same attempt order (6 s BotGuard wait →
// SAPISID recovery → mint → WEB adaptive with rqh=1 CDN probe → pot= proxy HLS →
// iOS adaptive → Android adaptive), same log lines (same
// `CrashlyticsLogger(category: "Player")` destination and messages), same
// cancellation semantics, same success/failure results. This is the
// `racePathA` → `BotGuardWVStreamSource` mapping documented in
// `StreamSource.swift` (label `"BotGuardWV"`; `#if canImport(WebKit)`).
//
// `attempt(video:)` is the former `racePathA` body verbatim; each
// `PlaybackViewModel` touch is replaced by the injected dependency noted at
// that point. `racePathA` in Fallback now delegates here — its observable
// behavior is unchanged.
//
// Injected dependencies (production wiring in
// `PlaybackViewModel.makeBotGuardWVStreamSource()`; stateless singleton
// defaults are on this initializer):
// - `player`: the view model's own instance (property injection; the source is
//   a short-lived per-attempt value, matching the former stateless function
//   calls on `self`).
// - `isBotGuardReadyProvider` / `waitForBotGuardPreparation` /
//   `webVisitorDataProvider` / `mintToken`: the `BotGuardWebViewRunner.shared`
//   touches. The wait is the former prepare-vs-6 s task-group race, moved
//   verbatim into `defaultWaitForBotGuardPreparation` (the test seam for the
//   cold-start wait).
// - `hasSAPISIDProvider` / `setSAPISID`: `api.hasSAPISID` / `api.setSAPISID`
//   (fix9 WKWebView-cookie SAPISID recovery).
// - `webSAPISIDProvider`: SAPISID lookup in the propagated WKWebView cookies,
//   moved verbatim into `defaultWebSAPISID`.
// - `currentVisitorDataProvider`: `api.currentVisitorData()` (fix8 identifier
//   fallback when the WEB visitorData is empty).
// - `storePoToken` / `markMintedPoToken`: `api.storeExternalPoToken` and
//   `hasMintedPoToken = true` right after a successful mint.
// - `fetchWebPlayerInfo` / `fetchIOSPlayerInfo` / `fetchAndroidPlayerInfo`:
//   the three `InnerTubeAPI` player fetches in their original order.
// - `probeCDNResponse`: the rqh=1 CDN HEAD probe, moved verbatim into
//   `defaultProbeCDNResponse` (the test seam — production default unchanged);
//   the status assignment and log line stay in `attempt` exactly as before.
// - `tryAllStreamsAction`: `PlaybackViewModel.tryAllStreams`, which stays in
//   Fallback as a shared view-model operation; the label (`"BotGuardWV"`) and
//   `skipMuxed: true` are passed at each original call site.
// - `setProxyLoader`: stores the loader that keeps the pot= proxy alive
//   (`webHLSProxyLoader`).
// - `cancelItemObserver`: cancels `itemObserverTask` after `replaceCurrentItem`.
// - `videoLoadStartedAtProvider` / `applyProxyReadyState`: `timeToPlayMs`
//   input and the ready-state assignment (slow-load Crashlytics report) in
//   their original order, grouped as in WS4 step 2.
//
// No helpers moved: `racePathA` called only shared helpers (`tryAllStreams`,
// `YTHLSProxyLoader`, `URL.proxyURL`, `InnerTubeClients.WebSafari`), which stay
// where they are; its inline probe and proxy-HLS segments moved with it.
@MainActor
final class BotGuardWVStreamSource: StreamSource {

    let label = "BotGuardWV"

    /// The view model's player (`player.replaceCurrentItem` in the proxy-HLS branch).
    private let player: AVPlayer
    /// `BotGuardWebViewRunner.shared.isReady`, read at each original read site.
    private let isBotGuardReadyProvider: @MainActor () -> Bool
    /// Waits for BotGuard preparation, bounded by the former 6 s race.
    private let waitForBotGuardPreparation: @MainActor (String) async -> Void
    /// `api.hasSAPISID`, evaluated only after the ready guards pass.
    private let hasSAPISIDProvider: @MainActor () async -> Bool
    /// SAPISID value from the propagated WKWebView cookies, if present.
    private let webSAPISIDProvider: @MainActor () -> String?
    /// Persists a recovered SAPISID (`api.setSAPISID`).
    private let setSAPISID: @MainActor (String) async -> Void
    /// `BotGuardWebViewRunner.shared.webVisitorData` (WEB-session visitorData).
    private let webVisitorDataProvider: @MainActor () -> String
    /// `api.currentVisitorData()` (iOS/TV session visitorData), `nil` when unset.
    private let currentVisitorDataProvider: @MainActor () async -> String?
    /// Mints a po token for `identifier` (`BotGuardWebViewRunner.mintToken`).
    private let mintToken: @MainActor (String) async -> String?
    /// Persists a minted po token (`api.storeExternalPoToken`).
    private let storePoToken: @MainActor (String, String) async -> Void
    /// Sets `hasMintedPoToken` after a successful mint/store.
    private let markMintedPoToken: @MainActor () -> Void
    /// WEB player fetch with the minted token (`fetchPlayerInfoWebWithPoToken`).
    private let fetchWebPlayerInfo: @MainActor (String, String?) async throws -> PlayerInfo
    /// CDN HEAD probe for the WEB adaptive URL; `nil` mirrors any probe failure
    /// (transport error, non-HTTP response) exactly as the inline guard did.
    private let probeCDNResponse: @MainActor (URL) async -> HTTPURLResponse?
    /// Tries HLS/adaptive/muxed from one `PlayerInfo` (`tryAllStreams` in Fallback).
    private let tryAllStreamsAction: @MainActor (Video, PlayerInfo, String, Bool) async -> Bool
    /// iOS-client player fetch (`api.fetchPlayerInfo`).
    private let fetchIOSPlayerInfo: @MainActor (String) async throws -> PlayerInfo
    /// Android-client player fetch (`api.fetchPlayerInfoAndroid`).
    private let fetchAndroidPlayerInfo: @MainActor (String) async throws -> PlayerInfo
    /// Stores the proxy loader so ARC keeps it alive for the asset's lifetime.
    private let setProxyLoader: @MainActor (YTHLSProxyLoader) -> Void
    /// Cancels `itemObserverTask` right after `replaceCurrentItem`.
    private let cancelItemObserver: @MainActor () -> Void
    /// `videoLoadStartedAt` input for the `timeToPlayMs` computation.
    private let videoLoadStartedAtProvider: @MainActor () -> Date
    /// Ready-state assignment: `timeToPlayMs` plus the slow-load Crashlytics report.
    private let applyProxyReadyState: @MainActor (Video, Int) -> Void

    init(
        player: AVPlayer,
        isBotGuardReadyProvider: @escaping @MainActor () -> Bool = {
            BotGuardWebViewRunner.shared.isReady
        },
        waitForBotGuardPreparation: @escaping @MainActor (String) async -> Void = { videoId in
            await BotGuardWVStreamSource.defaultWaitForBotGuardPreparation(for: videoId)
        },
        hasSAPISIDProvider: @escaping @MainActor () async -> Bool,
        webSAPISIDProvider: @escaping @MainActor () -> String? = {
            BotGuardWVStreamSource.defaultWebSAPISID()
        },
        setSAPISID: @escaping @MainActor (String) async -> Void,
        webVisitorDataProvider: @escaping @MainActor () -> String = {
            BotGuardWebViewRunner.shared.webVisitorData
        },
        currentVisitorDataProvider: @escaping @MainActor () async -> String?,
        mintToken: @escaping @MainActor (String) async -> String? = { identifier in
            await BotGuardWebViewRunner.shared.mintToken(identifier: identifier)
        },
        storePoToken: @escaping @MainActor (String, String) async -> Void,
        markMintedPoToken: @escaping @MainActor () -> Void,
        fetchWebPlayerInfo: @escaping @MainActor (String, String?) async throws -> PlayerInfo,
        probeCDNResponse: @escaping @MainActor (URL) async -> HTTPURLResponse? = { url in
            await BotGuardWVStreamSource.defaultProbeCDNResponse(url)
        },
        tryAllStreamsAction: @escaping @MainActor (Video, PlayerInfo, String, Bool) async -> Bool,
        fetchIOSPlayerInfo: @escaping @MainActor (String) async throws -> PlayerInfo,
        fetchAndroidPlayerInfo: @escaping @MainActor (String) async throws -> PlayerInfo,
        setProxyLoader: @escaping @MainActor (YTHLSProxyLoader) -> Void,
        cancelItemObserver: @escaping @MainActor () -> Void,
        videoLoadStartedAtProvider: @escaping @MainActor () -> Date,
        applyProxyReadyState: @escaping @MainActor (Video, Int) -> Void
    ) {
        self.player = player
        self.isBotGuardReadyProvider = isBotGuardReadyProvider
        self.waitForBotGuardPreparation = waitForBotGuardPreparation
        self.hasSAPISIDProvider = hasSAPISIDProvider
        self.webSAPISIDProvider = webSAPISIDProvider
        self.setSAPISID = setSAPISID
        self.webVisitorDataProvider = webVisitorDataProvider
        self.currentVisitorDataProvider = currentVisitorDataProvider
        self.mintToken = mintToken
        self.storePoToken = storePoToken
        self.markMintedPoToken = markMintedPoToken
        self.fetchWebPlayerInfo = fetchWebPlayerInfo
        self.probeCDNResponse = probeCDNResponse
        self.tryAllStreamsAction = tryAllStreamsAction
        self.fetchIOSPlayerInfo = fetchIOSPlayerInfo
        self.fetchAndroidPlayerInfo = fetchAndroidPlayerInfo
        self.setProxyLoader = setProxyLoader
        self.cancelItemObserver = cancelItemObserver
        self.videoLoadStartedAtProvider = videoLoadStartedAtProvider
        self.applyProxyReadyState = applyProxyReadyState
    }

    /// Production cold-start wait, moved verbatim from `racePathA`: races
    /// `BotGuardWebViewRunner.prepare` against a 6 s sleep and takes whichever
    /// finishes first.
    private static func defaultWaitForBotGuardPreparation(for videoId: String) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await BotGuardWebViewRunner.shared.prepare(for: videoId) }
            group.addTask { try? await Task.sleep(nanoseconds: 6_000_000_000) }
            _ = await group.next()
            group.cancelAll()
        }
    }

    /// Production SAPISID lookup, moved verbatim from `racePathA` (fix9): the
    /// SAPISID value among the youtube.com cookies propagated from the WKWebView.
    private static func defaultWebSAPISID() -> String? {
        HTTPCookieStorage.shared
            .cookies(for: URL(string: "https://www.youtube.com")!)?.first(where: { $0.name == "SAPISID" })?.value
    }

    /// Production CDN HEAD probe, moved verbatim from `racePathA`: 1 s timeout,
    /// cache-bypassing HEAD request; returns the HTTP response or `nil` on any
    /// transport failure or non-HTTP response.
    private static func defaultProbeCDNResponse(_ probeURL: URL) async -> HTTPURLResponse? {
        var req = URLRequest(
            url: probeURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 1)
        req.httpMethod = "HEAD"
        if let (_, resp) = try? await URLSession.shared.data(for: req),
            let http = resp as? HTTPURLResponse
        {
            return http
        }
        return nil
    }

    // MARK: - StreamSource (former racePathA)

    /// Path A of the exhaustiveRetry race: BotGuardWV adaptive / proxy HLS path.
    /// Waits up to 6 s for BotGuard to mint a token, then tries WEB/iOS/Android adaptive.
    /// Returns `true` if a stream reached `readyToPlay`.
    func attempt(video: Video) async -> Bool {
        if !isBotGuardReadyProvider() {
            playerLog.notice("[BotGuardWV] waiting up to 6 s for minted token (race Path A)…")
            await waitForBotGuardPreparation(video.id)
        }
        guard !Task.isCancelled else { return false }
        guard isBotGuardReadyProvider() else {
            playerLog.notice("[BotGuardWV] not ready after 6 s wait — Path A done")
            return false
        }
        // fix9: SAPISID recovery from WKWebView propagated cookies.
        // BotGuardWebViewRunner.prepare() calls propagateWebViewCookies() which copies
        // youtube.com cookies (including SAPISID) from the WKWebView session into
        // HTTPCookieStorage.shared. On real device, the WKWebView is signed into YouTube
        // (default WKWebsiteDataStore shares cookies with the signed-in browser session)
        // so SAPISID is now in HTTPCookieStorage.shared even when AuthService couldn't get
        // it via OAuthLogin/Multilogin (openid scope missing / old token).
        // Recovering SAPISID here lets postWebSafari use SAPISIDHASH auth → YouTube returns
        // rqh=0 adaptive URLs → CDN probe passes → Path A wins instead of waiting for Path B.
        if await !hasSAPISIDProvider(),
            let webSAPISID = webSAPISIDProvider()
        {
            await setSAPISID(webSAPISID)
            playerLog.notice(
                "[BotGuardWV] fix9: recovered SAPISID from WKWebView propagated cookies (len=\(webSAPISID.count))")
        }
        let webVD = webVisitorDataProvider()
        // fix8: use webVD as the mintToken identifier so the minted pot= token is bound
        // to the WEB session visitorData — the same VD that will be sent in
        // fetchPlayerInfoWebWithPoToken's context.client.visitorData and X-Goog-Visitor-Id.
        // Previously, api.currentVisitorData() (iOS/TV session VD) was used as identifier,
        // causing apiVD ≠ webVD — the CDN tied the streaming URLs to the iOS session but
        // our pot= token was minted for the WEB session, causing HTTP 403 on every segment.
        // If webVD is empty (BotGuard warm-up hasn't fetched guide yet), fall back to apiVD.
        let apiVD = await currentVisitorDataProvider() ?? ""
        let identifier = webVD.isEmpty ? apiVD : webVD
        guard let mintedToken = await mintToken(identifier) else {
            playerLog.notice("[BotGuardWV] ⚠️ mintToken returned nil — Path A done")
            return false
        }
        await storePoToken(mintedToken, video.id)
        markMintedPoToken()
        playerLog.notice(
            "[BotGuardWV] ✅ minted token (len=\(mintedToken.count) webVD.len=\(webVD.count) apiVD.len=\(apiVD.count) match=\(apiVD == webVD)) — Path A racing WKWebView HLS"
        )
        guard !Task.isCancelled else { return false }
        do {
            let webInfo = try await fetchWebPlayerInfo(
                video.id, webVD.isEmpty ? nil : webVD
            )
            let probeURL = webInfo.formats.first(where: {
                $0.mimeType.hasPrefix("video/mp4") && $0.url != nil
            })?.url
            var webProbeStatus: Int?
            if let probeURL {
                let hasRqh = probeURL.absoluteString.contains("rqh=1")
                // Only run the CDN HEAD probe when the URL has rqh=1. The probe is only
                // used to skip tryAllStreams on 403. For non-rqh=1 URLs the CDN serves
                // the stream directly — skipping the probe removes one network round-trip
                // (~0.5–1s) from Path A, helping it win the race against Path B.
                if hasRqh {
                    // Production HEAD request is `defaultProbeCDNResponse`
                    // (moved verbatim); the status/log handling is unchanged.
                    let hasPot = probeURL.absoluteString.contains("pot=")
                    if let http = await probeCDNResponse(probeURL) {
                        webProbeStatus = http.statusCode
                        playerLog.notice(
                            "[BotGuardWV/WEB probe] CDN HEAD: HTTP \(http.statusCode) — pot=\(hasPot ? "YES" : "NO") rqh=1"
                        )
                    }
                } else {
                    playerLog.notice("[BotGuardWV/WEB probe] skipping CDN probe — no rqh=1, proceeding directly")
                }
            }
            guard !Task.isCancelled else { return false }
            if webProbeStatus != 403,
                await tryAllStreamsAction(video, webInfo, "BotGuardWV", true)
            {
                playerLog.notice("[BotGuardWV] ✅ Path A won — WEB adaptive")
                return true
            } else if webProbeStatus == 403 {
                playerLog.notice("[BotGuardWV] WEB probe 403 — skipping tryAllStreams + proxy HLS in Path A")
            }
            if webProbeStatus != 403, let hlsURL = webInfo.hlsURL, let proxyURL = hlsURL.proxyURL {
                guard !Task.isCancelled else { return false }
                playerLog.notice("[BotGuardWV] trying HLS via pot= proxy (Path A)")
                let safariUA = InnerTubeClients.WebSafari.userAgent
                let potProxyLoader = YTHLSProxyLoader(ua: safariUA, poToken: mintedToken)
                let asset = AVURLAsset(url: proxyURL)
                asset.resourceLoader.setDelegate(potProxyLoader, queue: DispatchQueue.global(qos: .userInitiated))
                setProxyLoader(potProxyLoader)
                let proxyItem = AVPlayerItem(asset: asset)
                proxyItem.audioTimePitchAlgorithm = .spectral
                proxyItem.preferredForwardBufferDuration = 0.5
                player.replaceCurrentItem(with: proxyItem)
                cancelItemObserver()
                for await st in proxyItem.statusStream {
                    guard !Task.isCancelled else { return false }
                    switch st {
                    case .readyToPlay:
                        playerLog.notice("[benchmark] readyToPlay — BotGuardWV/proxy-HLS — videoId=\(video.id)")
                        let timeToPlayMs = Int(Date().timeIntervalSince(videoLoadStartedAtProvider()) * 1000)
                        applyProxyReadyState(video, timeToPlayMs)
                        playerLog.notice("[BotGuardWV] ✅ Path A won — proxy HLS")
                        return true
                    case .failed:
                        playerLog.notice(
                            "[BotGuardWV] ⚠️ proxy HLS failed: \(proxyItem.error?.localizedDescription ?? "unknown")")
                    default:
                        continue
                    }
                    break
                }
            }
            guard !Task.isCancelled, webProbeStatus != 403 else { return false }
            playerLog.notice("[BotGuardWV] trying iOS adaptive with WAA minted token (Path A)")
            do {
                let iosInfo = try await fetchIOSPlayerInfo(video.id)
                if await tryAllStreamsAction(video, iosInfo, "BotGuardWV", true) {
                    playerLog.notice("[BotGuardWV] ✅ Path A won — iOS adaptive")
                    return true
                }
            } catch {
                playerLog.notice("[BotGuardWV] ⚠️ iOS adaptive fetch failed: \(error)")
            }
            guard !Task.isCancelled else { return false }
            playerLog.notice("[BotGuardWV] trying Android adaptive with WAA minted token (Path A)")
            do {
                let androidInfo = try await fetchAndroidPlayerInfo(video.id)
                if await tryAllStreamsAction(video, androidInfo, "BotGuardWV", true) {
                    playerLog.notice("[BotGuardWV] ✅ Path A won — Android adaptive")
                    return true
                }
            } catch {
                playerLog.notice("[BotGuardWV] ⚠️ Android adaptive fetch failed: \(error)")
            }
        } catch {
            playerLog.notice("[BotGuardWV] ⚠️ WEB client fetch failed: \(error)")
        }
        playerLog.notice("[BotGuardWV] Path A exhausted — all BotGuardWV attempts failed")
        return false
    }
}
#endif
