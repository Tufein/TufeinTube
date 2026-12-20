#if canImport(WebKit)
@preconcurrency import AVFoundation
import Foundation
import SmartTubeIOSCore
import os

#if canImport(WebKit)
import WebKit
#endif

private let playerLog = CrashlyticsLogger(category: "Player")

// MARK: - WKWebViewHLSStreamSource (WS4 step 2)
//
// Extraction of the WKWebView-HLS attempt from `PlaybackViewModel+Fallback.swift`
// (`racePathB` + `tryWebViewHLS`), zero behavior change: same attempt order,
// same log lines (same `CrashlyticsLogger(category: "Player")` destination and
// messages), same cancellation semantics, same success/failure results. This is
// the `racePathB` → `WKWebViewHLSStreamSource` mapping documented as step 2 in
// `StreamSource.swift` (label `"webView"`; `#if canImport(WebKit)`).
//
// `attempt(video:)` is the former `racePathB` body verbatim; `attemptHLS(...)`
// is the former `tryWebViewHLS` body with each `PlaybackViewModel` touch
// replaced by the injected dependency noted at that point. The three non-race
// call sites (Phase -1a cached URL, serial extraction, stream-method probe)
// still enter through the thin `tryWebViewHLS` wrapper in Fallback, which now
// delegates here — their observable behavior is unchanged.
//
// Injected dependencies (production wiring in
// `PlaybackViewModel.makeWKWebViewHLSStreamSource()`; stateless singleton
// defaults are on this initializer):
// - `player`, `audioManager`: the view model's own instances (property
//   injection; the source is a short-lived per-attempt value, matching the
//   former stateless function calls on `self`).
// - `settingsProvider`: reads `settings` live at each original read site.
// - `earlyTaskProvider` / `extractorTokensProvider` / `storePoToken`: the
//   `wkHLSEarlyTask` handle, the extractor's captured nSolver/poToken after
//   the early task completes, and `InnerTubeAPI.storeExternalPoToken`.
// - `loadManifest`: the master-playlist fetch (URLSession in
//   production; this is the test seam — production default unchanged).
// - `storeManifestURL`: `VideoPreloadCache.store(wkHLSManifestURL:for:)`.
// - `extractCookies`: `extractWKWebViewCookies()` below (moved verbatim from
//   Fallback; its only call site was `tryWebViewHLS`).
// - `applyVariantSelection`: sets `hlsVariantURLs` / `wkHLSMasterURL` /
//   `availableFormats` when the picker is populated.
// - `switchHLSLanguageAction`: `PlaybackViewModel.switchHLSLanguage`, which
//   stays in Fallback as a view-model operation (like `loadAudioTracks`).
//   The language callback below captures it — and `player` — directly, never
//   `self`: the source is released when the attempt returns, while the
//   callback lives on `audioManager` until the view model resets it.
// - `fallbackPoTokenProvider`: `YouTubeWebViewHLSExtractor.shared.extractedPoToken`.
// - `setProxyLoader`: stores the loader that keeps the proxy alive (`webHLSProxyLoader`).
// - `currentVideoIDProvider` / `setLastAttemptedStreamURL` / `cancelItemObserver`:
//   the fix235 guard read and the two state touches around `replaceCurrentItem`.
// - `currentDurationProvider` / `setDuration` /
//   `startDurationObserver` / `loadAudioTracks`: the `.readyToPlay` duration
//   handling. The deferred-duration task is created by the injected closure
//   capturing the view model weakly, exactly as the original inline task did.
// - `videoLoadStartedAtProvider` / `applyReadyState`: `timeToPlayMs` input and
//   the ready-state assignments in their original order (`needsQuickStartup`,
//   `isLoading`, `timeToPlayMs`, `lastSuccessfulStreamType`, slow-load
//   Crashlytics report, `player.rate`, `isPlaying`, `isMuxedFallback`).
// - `scheduleQualityRamp`: the 800 ms fast-start ABR ramp task, created by
//   the injected closure capturing the view model weakly as before.
// - `markPermissionDenied`: sets `wkHLSPermissionDenied` on CDN permission failure.
//
// `switchHLSLanguage` and `isWKHLSURLValid` deliberately stay in Fallback:
// the former is the view model's language-reload operation reached through
// the injected action above, the latter is shared with the Phase -1a probe.
@MainActor
final class WKWebViewHLSStreamSource: StreamSource {

    let label = "webView"

    /// The view model's player (`player.replaceCurrentItem`, language-callback position).
    private let player: AVPlayer
    /// The view model's audio manager (HLS variant tracks + language callback slot).
    private let audioManager: AudioTrackManager
    /// Live `settings` read, evaluated at each original read site.
    private let settingsProvider: @MainActor () -> AppSettings
    /// `wkHLSEarlyTask` handle for the current load, or `nil` when none was started.
    private let earlyTaskProvider: @MainActor () -> Task<URL?, Never>?
    /// Extractor nSolver/poToken captured after the early task completes.
    private let extractorTokensProvider:
        @MainActor () -> (
            nSolver: (unsolved: String, solved: String)?, poToken: String?
        )
    /// Persists a WKWebView-minted po token (`api.storeExternalPoToken`).
    private let storePoToken: @MainActor (String, String) async -> Void
    /// Fetches and decodes the master manifest; `nil` mirrors any fetch failure
    /// (transport error, non-200, non-UTF8) exactly as the inline guard did.
    private let loadManifest: @MainActor (URL, String) async -> (data: Data, manifestText: String)?
    /// Caches the master manifest URL (`VideoPreloadCache.store(wkHLSManifestURL:for:)`).
    private let storeManifestURL: @MainActor (URL, String) async -> Void
    /// Extracts WKWebView cookies for the proxy loader (`extractWKWebViewCookies()`).
    private let extractCookies: @MainActor () async -> [HTTPCookie]
    /// Sets `hlsVariantURLs` / `wkHLSMasterURL` / `availableFormats` for the picker.
    private let applyVariantSelection: @MainActor ([Int: URL], URL, [VideoFormat]) -> Void
    /// Reloads the player item for a dubbed-language switch (`switchHLSLanguage` in Fallback).
    private let switchHLSLanguageAction:
        @MainActor (
            String?, URL, String, (unsolved: String, solved: String)?, [HTTPCookie], Video, Double
        ) async -> Void
    /// Extractor poToken fallback when the caller supplied none.
    private let fallbackPoTokenProvider: @MainActor () -> String?
    /// Stores the proxy loader so ARC keeps it alive for the asset's lifetime.
    private let setProxyLoader: @MainActor (YTHLSProxyLoader) -> Void
    /// Currently loaded video ID, for the fix235 guard before touching the player.
    private let currentVideoIDProvider: @MainActor () -> String?
    /// Stamps `lastAttemptedStreamURL` right before `replaceCurrentItem`.
    private let setLastAttemptedStreamURL: @MainActor (URL) -> Void
    /// Cancels `itemObserverTask` right after `replaceCurrentItem`.
    private let cancelItemObserver: @MainActor () -> Void
    /// Current `duration` value (readyToPlay duration handling).
    private let currentDurationProvider: @MainActor () -> TimeInterval
    /// Sets `duration` from the ready item.
    private let setDuration: @MainActor (TimeInterval) -> Void
    /// Cancels any prior duration observer task and starts the deferred one for `item`.
    private let startDurationObserver: @MainActor (AVPlayerItem) -> Void
    /// Loads standard audio tracks from the ready item (`loadAudioTracks(from:)`).
    private let loadAudioTracksAction: @MainActor (AVPlayerItem) -> Void
    /// `videoLoadStartedAt` input for the `timeToPlayMs` computation.
    private let videoLoadStartedAtProvider: @MainActor () -> Date
    /// Ready-state assignments in original order (see header note).
    private let applyReadyState: @MainActor (Video, Int) -> Void
    /// Schedules the 800 ms fast-start ABR ramp for the ready item.
    private let scheduleQualityRamp: @MainActor (AVPlayerItem, Int) -> Void
    /// Sets `wkHLSPermissionDenied` after a CDN permission failure.
    private let markPermissionDenied: @MainActor () -> Void

    init(
        player: AVPlayer,
        audioManager: AudioTrackManager,
        settingsProvider: @escaping @MainActor () -> AppSettings,
        earlyTaskProvider: @escaping @MainActor () -> Task<URL?, Never>?,
        extractorTokensProvider:
            @escaping @MainActor () -> (
                nSolver: (unsolved: String, solved: String)?, poToken: String?
            ) = {
                (
                    YouTubeWebViewHLSExtractor.shared.extractedNSolver,
                    YouTubeWebViewHLSExtractor.shared.extractedPoToken
                )
            },
        storePoToken: @escaping @MainActor (String, String) async -> Void,
        loadManifest:
            @escaping @MainActor (URL, String) async -> (
                data: Data, manifestText: String
            )? = { url, ua in await WKWebViewHLSStreamSource.defaultLoadManifest(url, ua) },
        storeManifestURL: @escaping @MainActor (URL, String) async -> Void = { url, videoId in
            await VideoPreloadCache.shared.store(wkHLSManifestURL: url, for: videoId)
        },
        extractCookies: @escaping @MainActor () async -> [HTTPCookie] = {
            await WKWebViewHLSStreamSource.extractWKWebViewCookies()
        },
        applyVariantSelection: @escaping @MainActor ([Int: URL], URL, [VideoFormat]) -> Void,
        switchHLSLanguageAction:
            @escaping @MainActor (
                String?, URL, String, (unsolved: String, solved: String)?, [HTTPCookie], Video, Double
            ) async -> Void,
        fallbackPoTokenProvider: @escaping @MainActor () -> String? = {
            YouTubeWebViewHLSExtractor.shared.extractedPoToken
        },
        setProxyLoader: @escaping @MainActor (YTHLSProxyLoader) -> Void,
        currentVideoIDProvider: @escaping @MainActor () -> String?,
        setLastAttemptedStreamURL: @escaping @MainActor (URL) -> Void,
        cancelItemObserver: @escaping @MainActor () -> Void,
        currentDurationProvider: @escaping @MainActor () -> TimeInterval,
        setDuration: @escaping @MainActor (TimeInterval) -> Void,
        startDurationObserver: @escaping @MainActor (AVPlayerItem) -> Void,
        loadAudioTracksAction: @escaping @MainActor (AVPlayerItem) -> Void,
        videoLoadStartedAtProvider: @escaping @MainActor () -> Date,
        applyReadyState: @escaping @MainActor (Video, Int) -> Void,
        scheduleQualityRamp: @escaping @MainActor (AVPlayerItem, Int) -> Void,
        markPermissionDenied: @escaping @MainActor () -> Void
    ) {
        self.player = player
        self.audioManager = audioManager
        self.settingsProvider = settingsProvider
        self.earlyTaskProvider = earlyTaskProvider
        self.extractorTokensProvider = extractorTokensProvider
        self.storePoToken = storePoToken
        self.loadManifest = loadManifest
        self.storeManifestURL = storeManifestURL
        self.extractCookies = extractCookies
        self.applyVariantSelection = applyVariantSelection
        self.switchHLSLanguageAction = switchHLSLanguageAction
        self.fallbackPoTokenProvider = fallbackPoTokenProvider
        self.setProxyLoader = setProxyLoader
        self.currentVideoIDProvider = currentVideoIDProvider
        self.setLastAttemptedStreamURL = setLastAttemptedStreamURL
        self.cancelItemObserver = cancelItemObserver
        self.currentDurationProvider = currentDurationProvider
        self.setDuration = setDuration
        self.startDurationObserver = startDurationObserver
        self.loadAudioTracksAction = loadAudioTracksAction
        self.videoLoadStartedAtProvider = videoLoadStartedAtProvider
        self.applyReadyState = applyReadyState
        self.scheduleQualityRamp = scheduleQualityRamp
        self.markPermissionDenied = markPermissionDenied
    }

    /// Production master-manifest fetch, moved verbatim from `tryWebViewHLS`:
    /// desktop-Safari UA, 20 s timeout, success requires HTTP 200 and UTF-8.
    private static func defaultLoadManifest(
        _ url: URL, _ ua: String
    ) async -> (data: Data, manifestText: String)? {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(ua, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
            let http = response as? HTTPURLResponse,
            http.statusCode == 200,
            let manifestText = String(data: data, encoding: .utf8)
        else {
            return nil
        }
        return (data, manifestText)
    }

    /// Extracts all cookies from the WKWebView's httpCookieStore, including googlevideo.com
    /// cookies required for rqh=1-enforced CDN segment requests.
    /// Moved verbatim from `PlaybackViewModel+Fallback.swift`, where its only
    /// call site was `tryWebViewHLS`.
    @MainActor
    private static func extractWKWebViewCookies() async -> [HTTPCookie] {
        await withCheckedContinuation { (cont: CheckedContinuation<[HTTPCookie], Never>) in
            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                let gvCount = cookies.filter { $0.domain.contains("googlevideo") }.count
                playerLog.notice("[webView/HLS] extracted \(cookies.count) cookies (\(gvCount) googlevideo) for proxy")
                cont.resume(returning: cookies)
            }
        }
    }

    // MARK: - StreamSource (former racePathB)

    /// Path B of the exhaustiveRetry race: early WKWebView HLS path.
    /// Awaits the `wkHLSEarlyTask` started in `loadAsync` (already in-flight).
    /// Returns `true` if a stream reached `readyToPlay`.
    func attempt(video: Video) async -> Bool {
        guard let earlyTask = earlyTaskProvider() else {
            playerLog.notice("⚠️ [webView] no earlyTask — Path B done")
            return false
        }
        playerLog.notice("⚠️ [webView] Path B awaiting early WKWebView HLS task…")
        guard let url = await earlyTask.value, !Task.isCancelled else {
            playerLog.notice("⚠️ [webView] earlyTask returned nil or cancelled — Path B done")
            return false
        }
        // fix20: Capture nSolver and poToken after earlyTask completes — the fresh
        // extraction has the up-to-date values (extractedPoToken is set at end of extractHLSURL).
        let (nSolver, capturedPoToken) = extractorTokensProvider()
        if let pot = capturedPoToken {
            await storePoToken(pot, video.id)
            playerLog.notice("[webView] pot= token stored from WKWebView (\(pot.count) chars)")
        }
        let nInfo = nSolver.map { "\($0.unsolved)→\($0.solved)" } ?? "nil"
        playerLog.notice("⚠️ [webView] Path B got hlsManifestUrl — nSolver=\(nInfo as NSString)")
        let won = await attemptHLS(url, nSolver: nSolver, poToken: capturedPoToken, for: video)
        if won { playerLog.notice("✅ [webView] Path B won — WKWebView HLS") }
        return won
    }

    // MARK: - WKWebView HLS attempt (former tryWebViewHLS)

    /// Loads an HLS manifest URL extracted by `YouTubeWebViewHLSExtractor` directly into AVPlayer.
    ///
    /// The URL was obtained by intercepting the YouTube JS player's internal InnerTube call in a
    /// hidden WKWebView — the JS player computes the `spc=` token that bypasses `rqh=1` CDN
    /// restrictions. Segment URLs in the manifest are signed by YouTube and served without 403.
    ///
    /// Fetches the `hls_variant` master manifest, parses it for a per-quality `hls_playlist`
    /// URL at ≥720p, then loads that into AVPlayer via YTHLSProxyLoader so that ALL
    /// HLS requests (playlist + segments) are forwarded through URLSession with the
    /// correct desktop-Safari User-Agent that manifest.googlevideo.com requires.
    /// - Parameter poToken: When non-nil, the proxy rewrites variant playlist URIs to the
    ///   proxy scheme and injects ?pot=<token> into every segment URL so rqh=1-enforced
    ///   CDN requests are authenticated without needing googlevideo.com session cookies.
    /// - Parameter skipIfPfa1: When `true` (Phase -1a only), bail immediately if the selected
    ///   variant URL contains `pfa/1` and `poToken` is nil. The Phase -1a cached preWarm URL has
    ///   a STALE `xpc=` credential that CDN always rejects for pfa/1 videos. Racing paths and
    ///   serial-extraction paths pass `false` because those use a FRESH `xpc=` URL (earlyTask).
    func attemptHLS(
        _ masterURL: URL, nSolver: (unsolved: String, solved: String)?, poToken: String? = nil,
        skipIfPfa1: Bool = false, for video: Video
    ) async -> Bool {
        playerLog.notice("[webView/HLS] fetching master manifest: \(masterURL.absoluteString.prefix(120))")

        let ua =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"

        // 1. Download the master M3U8 via URLSession (spc= in URL = self-authenticating)
        guard let fetchedManifest = await loadManifest(masterURL, ua) else {
            playerLog.error("❌ [webView/HLS] failed to fetch master manifest")
            return false
        }
        let (data, manifestText) = (fetchedManifest.data, fetchedManifest.manifestText)
        playerLog.notice("[webView/HLS] master manifest OK bytes=\(data.count)")

        // 2. Parse ALL variants for the quality picker and best ≥720p for initial playback.
        let allVariants = HLSManifestParsing.parseHLSAllVariants(from: manifestText, baseURL: masterURL)
        let bestURL =
            HLSManifestParsing.parseHLSBestVariant(from: manifestText, baseURL: masterURL, minHeight: 720)
            ?? HLSManifestParsing.parseHLSBestVariant(from: manifestText, baseURL: masterURL, minHeight: 0)
        guard let bestURL else {
            playerLog.error("❌ [webView/HLS] no quality URL found in master manifest")
            return false
        }
        playerLog.notice("[webView/HLS] selected per-quality URL: \(bestURL.absoluteString.prefix(200))")

        // fix28: Fast-fail for pfa/1 urls in Phase -1a when no pot= is available.
        //
        // For pfa/1 variants the CDN rejects segment requests (-12660) unless the URL's
        // xpc= credential is FRESH (< ~5 s, minted by the YouTube player at wv.load() time).
        // When Phase -1a calls tryWebViewHLS with the CACHED preWarm URL (stored 90+ s ago),
        // that URL's xpc= is always stale → CDN rejects all segments → 1.1 s wasted.
        //
        // Returning false immediately lets the race start earlier. Race Path B awaits
        // wkHLSEarlyTask (priorityExtract), which has already extracted a FRESH xpc= URL.
        // Path B wins with that fresh URL, reducing c1 from ~2.87 s → ~1.0-1.4 s.
        //
        // IMPORTANT: this guard only fires when `skipIfPfa1 == true` (Phase -1a mode).
        // The race path (racePathB) and serial extraction after race-failed pass
        // `skipIfPfa1: false` so fresh liveRace URLs are never prematurely rejected.
        if skipIfPfa1, poToken == nil,
            (bestURL.absoluteString.contains("/pfa/1/") || bestURL.absoluteString.contains("pfa%2F1"))
        {
            playerLog.notice(
                "[webView/HLS] Phase -1a pfa/1 + pot=nil — stale xpc= cannot auth CDN segments; bailing early (fix28)")
            return false
        }

        // Cache the master manifest URL so future loads of this video (or pre-extracted
        // neighbours) can skip the 5–9 s WKWebView extraction step entirely.
        await storeManifestURL(masterURL, video.id)

        // Extract WKWebView cookies for the proxy loader.
        // Note: segment URLs in variant playlists are served natively by AVPlayer (not proxied),
        // so the proxy does not need googlevideo.com cookies for rqh=1 content. The master
        // manifest URL is self-authenticating via spc=, and youtube.com session cookies
        // (VISITOR_INFO1_LIVE, YSC, etc.) are sufficient for CDN segment auth in practice.
        let webViewCookies = await extractCookies()
        let gvCount = webViewCookies.filter { $0.domain.contains("googlevideo") }.count
        playerLog.notice("[webView/HLS] extracted \(webViewCookies.count) cookies (\(gvCount) googlevideo) for proxy")

        // Populate the quality picker with the HLS variant heights from the master manifest.
        // These are the only formats guaranteed to work via the proxy — iOS adaptive rqh=1
        // streams are intentionally excluded from the picker.
        if !allVariants.isEmpty {
            let syntheticFormats = allVariants.keys.sorted(by: >).map { h in
                VideoFormat(
                    label: "\(h)p", width: 0, height: h, fps: 30,
                    mimeType: "video/mp4; codecs=\"avc1.640028\"",
                    url: allVariants[h], bitrate: nil)
            }
            applyVariantSelection(allVariants, masterURL, syntheticFormats)
            playerLog.notice(
                "[webView/HLS] quality picker: \(syntheticFormats.map { $0.qualityLabel }.joined(separator: ", "))")
        }

        // 2b. Parse dubbed-audio language tracks from YT-EXT-AUDIO-CONTENT-ID attributes.
        //     YouTube encodes dubbed languages in #EXT-X-STREAM-INF lines (not #EXT-X-MEDIA
        //     TYPE=AUDIO), so loadMediaSelectionGroup returns nil. We parse them directly here
        //     and populate AudioTrackManager so the language selector appears immediately.
        let hlsLanguageTracks = HLSManifestParsing.parseHLSAudioLanguages(from: manifestText)
        playerLog.notice(
            "[webView/HLS] YT-EXT-AUDIO-CONTENT-ID tracks: \(hlsLanguageTracks.count) — \(hlsLanguageTracks.map { $0.name }.joined(separator: ", "))"
        )
        if !hlsLanguageTracks.isEmpty {
            audioManager.loadHLSVariantTracks(hlsLanguageTracks)
            // Wire language switching: when the user picks a track, reload the AVPlayerItem
            // with the proxy filtered for that language. The callback is cleared by reset()
            // when a new video loads. It captures `player` and the switch action directly
            // (never `self`): this per-attempt source is released once the attempt returns,
            // while the callback lives on `audioManager` until the view model resets it.
            let player = self.player
            let switchHLSLanguageAction = self.switchHLSLanguageAction
            audioManager.onHLSLanguageChange = { (track: AudioTrack?) in
                let savedPos = player.currentTime().seconds
                // Use contentID (the YT-EXT-AUDIO-CONTENT-ID value) for proxy filtering.
                // nil means original audio: for real originals that lack the attribute,
                // contentID is nil on the synthetic "Original" entry; for real originals
                // with the attribute (e.g. "en-US.4"), contentID equals the real value.
                // The "Auto" picker row passes track=nil → contentID=nil → original filter.
                let contentID = track?.contentID
                Task {
                    await switchHLSLanguageAction(
                        contentID,
                        masterURL,
                        manifestText,
                        nSolver,
                        webViewCookies,
                        video,
                        savedPos
                    )
                }
            }
        }

        // 3. Route through YTHLSProxyLoader using the MASTER manifest URL (not a per-quality
        //    variant URL). The proxy filters #EXT-X-STREAM-INF variants for the selected
        //    dubbed language (or original audio when none is selected). Without the proxy,
        //    AVPlayer would receive all N×M language+quality variant entries and could pick
        //    any language during ABR adaptation.
        guard let proxyURL = masterURL.proxyURL else {
            playerLog.error("❌ [webView/HLS] failed to build proxy URL for master")
            return false
        }
        // Determine the initial content ID: if the user has a saved language preference that
        // matches one of the HLS variant tracks, start with that language; otherwise nil (original).
        // Use contentID (not id) so the synthetic "Original" entry (id="yt-original-audio",
        // contentID=nil) correctly maps to nil → proxy keeps no-content-ID variants.
        let initialContentID: String?
        if let pref = settingsProvider().preferredAudioLanguage,
            let preferred = hlsLanguageTracks.first(where: { $0.languageCode == pref })
        {
            initialContentID = preferred.contentID
        } else {
            initialContentID = nil
        }
        let langDisplay = initialContentID ?? "original"
        // fix20: Use the caller-supplied poToken (captured before wkHLSEarlyTask clears
        // extractedPoToken). With a non-nil poToken the proxy rewrites variant playlist URLs
        // to ytwebhls:// and injects ?pot=<token> into segment URLs, authenticating rqh=1
        // CDN requests without requiring googlevideo.com session cookies in the cookie jar.
        // Falls back to extractedPoToken in case the caller didn't supply one.
        let effectivePoToken = poToken ?? fallbackPoTokenProvider()
        let potDisplay = effectivePoToken.map { "\($0.count) chars" } ?? "nil"
        playerLog.notice(
            "[webView/HLS] ✅ proxying master URL (lang=\(langDisplay), pot=\(potDisplay), YT-EXT-AUDIO-CONTENT-ID filter active)"
        )
        let proxyLoader = YTHLSProxyLoader(
            ua: ua, nSolver: nSolver, webViewCookies: webViewCookies,
            selectedLanguageContentID: initialContentID,
            poToken: effectivePoToken)
        let asset = AVURLAsset(url: proxyURL)
        // Keep proxy loader alive for the lifetime of this asset
        asset.resourceLoader.setDelegate(proxyLoader, queue: DispatchQueue.global(qos: .userInitiated))
        // Store reference so ARC doesn't release the loader while AVPlayer uses the asset
        setProxyLoader(proxyLoader)

        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .spectral
        // Fast-start: require only 0.5 s of buffered content before readyToPlay fires
        // (matches the primary HLS path in loadAsync). Forward buffer is reset to system
        // default in the readyToPlay ramp task below.
        item.preferredForwardBufferDuration = 0.5
        // Fast-start ABR: cap initial variant at 360p so AVPlayer downloads the smallest
        // first segment, then ramp to preferred quality after readyToPlay.
        // Compute preferred height here so the ramp Task captures it.
        let preferredHeight: Int
        if settingsProvider().preferredQuality != .auto, let cap = settingsProvider().preferredQuality.maxHeight {
            preferredHeight = cap
        } else if let best = allVariants.keys.filter({ $0 >= 720 }).max()
            ?? allVariants.keys.max()
        {
            preferredHeight = best
        } else {
            preferredHeight = 0
        }
        // Start at 360p (fast first-frame) regardless of preferred quality.
        item.preferredMaximumResolution = CGSize(width: 640, height: 360)
        playerLog.notice(
            "[webView/HLS] fast-start ABR: initial cap 360p → ramp to \(preferredHeight > 0 ? "\(preferredHeight)p" : "Auto") after readyToPlay"
        )
        // fix235: Final cancellation / video-identity check before touching the player.
        // A stale exhaustiveRetry task (cancelled by a subsequent load() or stop()) must not
        // call replaceCurrentItem — doing so would silently swap the visible video.
        let currentVideoID = currentVideoIDProvider()
        guard !Task.isCancelled, currentVideoID == video.id else {
            playerLog.notice(
                "⚠️ [webView/HLS] fix235: task cancelled or video changed (current=\(currentVideoID ?? "nil") expected=\(video.id)) — aborting replaceCurrentItem"
            )
            return false
        }
        setLastAttemptedStreamURL(masterURL)
        player.replaceCurrentItem(with: item)
        cancelItemObserver()
        for await status in item.statusStream {
            switch status {
            case .readyToPlay:
                playerLog.notice("[benchmark] readyToPlay — webView/HLS — videoId=\(video.id) title=\(video.title)")
                playerLog.notice("✅ [webView/HLS] readyToPlay")
                // Refresh duration from AVPlayerItem — the YouTube API metadata may be
                // absent (nil) or inaccurate, leaving duration=0 and breaking scrubbing.
                let itemDur = item.duration.seconds
                if itemDur.isFinite && itemDur > 0 {
                    let prevDur = currentDurationProvider()
                    setDuration(itemDur)
                    playerLog.notice(
                        "[duration] updated from webView/HLS AVPlayerItem: \(String(format: "%.1f", itemDur))s (was \(String(format: "%.1f", prevDur))s)"
                    )
                } else if currentDurationProvider() == 0 {
                    startDurationObserver(item)
                }
                // Try the standard #EXT-X-MEDIA path (works if manifest has audio groups).
                // For YouTube's YT-EXT-AUDIO-CONTENT-ID format, loadAudioTracks returns nil
                // but tracks are already loaded via loadHLSVariantTracks above.
                loadAudioTracksAction(item)
                let timeToPlayMs = Int(Date().timeIntervalSince(videoLoadStartedAtProvider()) * 1000)
                applyReadyState(video, timeToPlayMs)
                // Fast-start quality ramp: first frame is on screen at 360p. Upgrade ABR hints
                // to preferred quality (same pattern as primary HLS path in loadAsync).
                scheduleQualityRamp(item, preferredHeight)
                return true
            case .failed:
                let err = item.error?.localizedDescription ?? "nil"
                playerLog.error("❌ [webView/HLS] AVPlayerItem failed: \(err)")
                // If the CDN denied access (permission error), a fresh WKWebView extraction
                // will produce the same URL signed by the same CDN session → same 403.
                // Flag this so exhaustiveRetry skips the serial extraction entirely.
                if err.lowercased().contains("permission") || err.lowercased().contains("not have access") {
                    markPermissionDenied()
                    playerLog.notice("[webView/HLS] CDN permission error — serial extraction will be skipped")
                }
                return false
            case .unknown: continue
            @unknown default: continue
            }
        }
        return false
    }
}
#endif
