@preconcurrency import AVFoundation
import Foundation
import SmartTubeIOSCore
import os

private let playerLog = CrashlyticsLogger(category: "Player")

// MARK: - StreamAttemptEngine (WS4 step 5)
//
// Extraction of the stream-attempt core from `PlaybackViewModel+Fallback.swift`
// (`tryAllStreams`, `attemptURL`, `attemptComposition` + their exclusive
// helpers), zero behavior change: same attempt order, same log lines (same
// `CrashlyticsLogger(category: "Player")` destination and messages), same
// cancellation semantics, same success/failure results.
//
// The three bodies moved verbatim; each `PlaybackViewModel` touch is replaced
// by the injected closure noted on the dependency groups below. Production
// wiring lives in `PlaybackViewModel.makeStreamAttemptEngine()`; every closure
// there captures the view model weakly, matching the WS4 step 2–4 sources.
//
// `tryAllStreams` and `attemptURL` remain thin wrappers on the view model
// because call sites outside this core still exist in Fallback
// (`exhaustiveRetry`, the race-source factories, `backgroundQualityUpgrade`,
// `probeStreamMethod`); `attemptComposition` had no other caller and is gone
// from Fallback entirely.
//
// What stays in Fallback (shared view-model operations, injected here):
// `deduplicatedVideoFormats`, `autoApplyCaptionPreference`, `displayMaxVideoHeight`,
// `peakBitRate`, `fetchHLSVariantURLs`, `seek`, `loadAudioTracks`, `launchPhase2`,
// the HLS variant cache, the quality-manager HLS configuration/asset calls, and
// the player/observer state. `HLSPlaybackPolicy` was only used by `attemptURL`,
// so it moved with it.

/// Client-specific HLS settings used for both initial playback and quality changes.
struct HLSPlaybackPolicy: Equatable, Sendable {
    let userAgent: String
    let maximumHeight: Int?
    let filtersMasterManifest: Bool
    let requiresH264: Bool

    static func resolve(label: String, isHLS: Bool) -> Self {
        guard isHLS else {
            return Self(
                userAgent: "com.google.ios.youtube/19.45.4 (iPhone16,2; U; CPU iOS 18_1_0 like Mac OS X)",
                maximumHeight: nil,
                filtersMasterManifest: false,
                requiresH264: false
            )
        }
        if label.localizedCaseInsensitiveContains("visionos") {
            return Self(
                userAgent: InnerTubeClients.VisionOS.userAgent,
                maximumHeight: InnerTubeClients.VisionOS.maximumHLSHeight,
                filtersMasterManifest: true,
                requiresH264: true
            )
        }
        if label.contains("WebSafari") {
            return Self(
                userAgent: InnerTubeClients.WebSafari.userAgent,
                maximumHeight: nil,
                filtersMasterManifest: false,
                requiresH264: false
            )
        }
        return Self(
            userAgent: "com.google.ios.youtube/19.45.4 (iPhone16,2; U; CPU iOS 18_1_0 like Mac OS X)",
            maximumHeight: nil,
            filtersMasterManifest: false,
            requiresH264: false
        )
    }

    func cappedHeight(requested: Int?) -> Int? {
        guard let maximumHeight else { return requested }
        return min(requested ?? maximumHeight, maximumHeight)
    }

    func allowsFormat(height: Int, mimeType: String) -> Bool {
        if let maximumHeight, height > maximumHeight { return false }
        if requiresH264, !mimeType.contains("avc1") { return false }
        return true
    }
}

@MainActor
final class StreamAttemptEngine {

    // MARK: - Injected dependencies

    /// Reads and writes the view model's mutable playback state.
    struct State {
        var setPlayerInfo: @MainActor (PlayerInfo?) -> Void
        var availableFormats: @MainActor () -> [VideoFormat]
        var setAvailableFormats: @MainActor ([VideoFormat]) -> Void
        var setAvailableCaptions: @MainActor ([CaptionTrack]) -> Void
        var setHLSVariantURLs: @MainActor ([Int: URL]) -> Void
        var duration: @MainActor () -> TimeInterval
        var setDuration: @MainActor (TimeInterval) -> Void
        var savedPosition: @MainActor () -> TimeInterval?
        var setSavedPosition: @MainActor (TimeInterval?) -> Void
        var needsQuickStartup: @MainActor () -> Bool
        var setNeedsQuickStartup: @MainActor (Bool) -> Void
        var setLoading: @MainActor (Bool) -> Void
        var setTimeToPlayMs: @MainActor (Int) -> Void
        var setLastSuccessfulStreamType: @MainActor (String) -> Void
        var setLastAttemptedStreamURL: @MainActor (URL) -> Void
        var setPlaying: @MainActor (Bool) -> Void
        var setMuxedFallback: @MainActor (Bool) -> Void
        var currentVideoID: @MainActor () -> String?
        var videoLoadStartedAt: @MainActor () -> Date
        var settings: @MainActor () -> AppSettings
        var hasAuthToken: @MainActor () -> Bool
        var currentAuthToken: @MainActor () -> String?
        var hasMintedPoToken: @MainActor () -> Bool
    }

    /// Player and item side effects (the view model's own instances/operations).
    struct PlayerIO {
        var player: AVPlayer
        var cancelItemObserver: @MainActor () -> Void
        var startDurationObserver: @MainActor (AVPlayerItem) -> Void
        var loadAudioTracks: @MainActor (AVPlayerItem) -> Void
        var seek: @MainActor (TimeInterval) -> Void
        var launchPhase2: @MainActor (Video, PlayerInfo) -> Void
    }

    /// Quality-policy helpers owned by the view model / quality manager.
    struct Quality {
        var deduplicateFormats: @MainActor ([VideoFormat]) -> [VideoFormat]
        var autoApplyCaptionPreference: @MainActor ([CaptionTrack]) -> Void
        var displayMaxVideoHeight: @MainActor () -> Int
        var peakBitRate: @MainActor (Int) -> Double
        var fetchHLSVariantURLs: @MainActor (URL) async -> [Int: URL]
        var fetchHLSVariantURLsFromManager: @MainActor (URL, String) async -> [Int: URL]
        var cachedHLSVariants: @MainActor (String) -> [Int: URL]?
        var cacheHLSVariants: @MainActor ([Int: URL], String) -> Void
        var configureHLSPlayback: @MainActor (String, Int?, String?) -> Void
        var setSelectedFormatForCurrentPreference: @MainActor () -> Void
        var makeHLSAsset: @MainActor (URL, [String: Any]) -> AVURLAsset
        var effectiveQuality: @MainActor () -> AppSettings.VideoQuality
    }

    /// Remaining network/singleton seams.
    struct Sources {
        var hasPoToken: @MainActor (String) async -> Bool
        var consumeCachedPlayerInfo: @MainActor (String) async -> PlayerInfo?
        /// Range probe for AndroidVR rqh=1 URLs; `nil` mirrors any probe
        /// failure (transport error, non-HTTP response) exactly as the inline
        /// guard did.
        var probeAndroidVRRange: @MainActor (URL, String) async -> HTTPURLResponse? = { url, ua in
            await StreamAttemptEngine.defaultProbeAndroidVRRange(url, ua)
        }
        var youTubeCookies: @MainActor () -> [HTTPCookie] = {
            HTTPCookieStorage.shared.cookies(for: URL(string: "https://www.youtube.com")!) ?? []
        }
        var tvEmbeddedEarlyTask: @MainActor () -> Task<PlayerInfo?, Never>?
        var setTVEmbeddedEarlyTask: @MainActor (Task<PlayerInfo?, Never>?) -> Void
        var makeTVEmbeddedEarlyTask: @MainActor (String) -> Task<PlayerInfo?, Never>
    }

    private let state: State
    private let io: PlayerIO
    private let quality: Quality
    private let sources: Sources

    init(state: State, playerIO: PlayerIO, quality: Quality, sources: Sources) {
        self.state = state
        self.io = playerIO
        self.quality = quality
        self.sources = sources
    }

    // MARK: - Stream exhaustion (former PlaybackViewModel.tryAllStreams)

    /// Tries HLS → adaptive composition → (optionally) muxed direct from one PlayerInfo.
    /// Returns true if any stream starts playing successfully.
    /// - Parameter skipMuxed: When `true`, the muxed direct-MP4 fallback is skipped so that
    ///   the caller can try higher-priority clients before accepting the 360p muxed last-resort.
    func tryAllStreams(
        video: Video, info: PlayerInfo, label: String,
        skipMuxed: Bool = false
    ) async -> Bool {
        let hasHLS = info.hlsURL != nil
        let hasDASH = info.dashURL != nil
        let hasAdaptiveVideo = qualityCapVideoURL(from: info.formats) != nil
        let hasAdaptiveAudio = info.bestAdaptiveAudioURL != nil
        let hasMuxed = info.bestMuxedDownloadURL != nil
        // Diagnostic: show first adaptive video URL prefix to detect SABR (c=TVHTML5) vs standard
        let firstAdaptiveURL =
            info.formats.first(where: {
                $0.mimeType.hasPrefix("video/mp4") && !$0.mimeType.contains(", ") && $0.url != nil
            })?.url?.absoluteString.prefix(200) ?? "none"
        playerLog.notice(
            "[\(label)] streams: HLS=\(hasHLS) DASH=\(hasDASH) adaptiveVideo=\(hasAdaptiveVideo) adaptiveAudio=\(hasAdaptiveAudio) muxed=\(hasMuxed) skipMuxed=\(skipMuxed) firstAdaptiveURL=\(firstAdaptiveURL)"
        )

        // 1. HLS manifest — best quality, native AVPlayer ABR, alternate audio renditions
        if let hlsURL = info.hlsURL {
            playerLog.notice("[\(label)] Trying HLS")
            if await attemptURL(hlsURL, for: video, info: info, label: "\(label)/HLS") { return true }
            playerLog.notice("[\(label)] HLS failed — trying adaptive composition")
        }

        // 2. Adaptive composition — video-only + audio-only; avoids muxed CDN pot restrictions
        if let videoURL = qualityCapVideoURL(from: info.formats),
            let audioURL = info.bestAdaptiveAudioURL
        {
            // Guard: if every adaptive video URL is SABR (c=TVHTML5), AVURLAsset.loadTracks
            // will stall for 60 s then return -11828 "Cannot Open". Skip composition entirely
            // and let exhaustiveRetry's WKWebView path handle the video instead.
            if info.containsSabrFormats {
                playerLog.notice(
                    "[\(label)] All adaptive video URLs are SABR (c=TVHTML5) — skipping loadTracks stall, falling through"
                )
                // Guard: if every adaptive video URL has rqh=1, AVURLAsset.loadTracks stalls
                // for ~8 s on the CDN's byte-range probe because rqh=1 requires CDN auth that
                // URLSession cannot provide (same class of stall as SABR but shorter timeout).
                // Skip composition and route to WKWebView HLS (spc=-authenticated).
                // Exception: if a WKWebView-extracted pot= token is available (Option B), the
                // adaptive URLs have already had &pot=<token> appended via applyingPoToken(),
                // so CDN auth may succeed — attempt composition before falling through.
            } else if info.containsRqhAdaptiveFormats {
                let hasPot = await sources.hasPoToken(video.id)
                // ANDROID_VR is exempt from CDN rqh=1 enforcement (no GVS_PO_TOKEN_POLICY
                // defined for android_vr per yt-dlp source). attemptComposition also has
                // this exemption via isAndroidVR, but it was unreachable from here because
                // this guard returned early before calling it. Allow VR through directly.
                let isAndroidVRLabel = label.contains("AndroidVR") || label.contains("ANDROID_VR")
                if hasPot || isAndroidVRLabel {
                    #if os(tvOS)
                    // fix2: Pre-fetch TVEmbedded concurrently while AndroidVR rqh=1 composition
                    // times out (2s on tvOS). By the time the timeout fires and exhaustiveRetry
                    // reaches Phase 1, the result is ready — eliminating the sequential ~0.5s fetch.
                    // Fire for all AndroidVR attempts regardless of hasPot: the pot= token doesn't
                    // prevent the CDN from enforcing rqh=1 at the segment level (only firstByte
                    // probe returns 206; actual segments still reject with rqh=1).
                    if isAndroidVRLabel, sources.tvEmbeddedEarlyTask() == nil {
                        let prefetchVideoId = video.id
                        sources.setTVEmbeddedEarlyTask(sources.makeTVEmbeddedEarlyTask(prefetchVideoId))
                        playerLog.notice("[\(label)] fix2: started TVEmbedded early pre-fetch alongside rqh=1 timeout")
                    }
                    #endif
                    playerLog.notice(
                        "[\(label)] rqh=1 but \(hasPot ? "pot= token available" : "ANDROID_VR exempt") — attempting adaptive composition"
                    )
                    if await attemptComposition(
                        videoURL: videoURL, audioURL: audioURL,
                        for: video, info: info, label: label)
                    {
                        return true
                    }
                    playerLog.notice("[\(label)] adaptive composition with pot= failed — falling through")
                } else {
                    playerLog.notice(
                        "[\(label)] All adaptive video URLs are rqh=1 — skipping 8 s loadTracks stall, falling through")
                }
            } else {
                playerLog.notice("[\(label)] Trying adaptive composition")
                if await attemptComposition(
                    videoURL: videoURL, audioURL: audioURL,
                    for: video, info: info, label: label)
                {
                    return true
                }
                // A background prefetch may have stored an HLS URL in the cache while adaptive
                // was running (confirmed in logs: hls=true stored mid-retry for LSMQ3U1Thzw).
                // Check before falling through to muxed — HLS gives us multi-audio track support.
                let freshCachedInfo = await sources.consumeCachedPlayerInfo(video.id)
                if let freshHLSURL = freshCachedInfo?.hlsURL, freshHLSURL != info.hlsURL {
                    playerLog.notice("[\(label)] HLS URL appeared in cache after adaptive failed — trying HLS")
                    if await attemptURL(
                        freshHLSURL, for: video, info: freshCachedInfo!,
                        label: "\(label)/HLS-late")
                    {
                        return true
                    }
                }
                playerLog.notice("[\(label)] Adaptive composition failed — trying muxed")
            }
        }

        // 3. Muxed direct MP4 (itag=18, 360p — last resort, skipped when skipMuxed=true)
        if !skipMuxed, let muxedURL = info.bestMuxedDownloadURL {
            // Guard: TVHTML5 SABR-protocol URLs serve binary data, not a standard MP4 container.
            // AVPlayer returns -11828 (AVFoundationErrorDomain "Cannot Open") for these.
            if muxedURL.absoluteString.contains("c=TVHTML5") {
                playerLog.notice("[\(label)] Skipping SABR muxed URL (c=TVHTML5) — not a playable MP4")
            } else {
                playerLog.notice("[\(label)] Trying muxed")
                let muxedItag =
                    muxedURL.absoluteString
                    .components(separatedBy: "&")
                    .first(where: { $0.contains("itag=") })
                    .flatMap { $0.components(separatedBy: "=").last } ?? "?"
                let muxedBitrate =
                    info.formats.first(where: { $0.url == muxedURL })?.bitrate.map { "\($0/1000)kbps" } ?? "?"
                playerLog.notice(
                    "[\(label)] muxed candidate: itag=\(muxedItag) bitrate=\(muxedBitrate) url=\(muxedURL.absoluteString.prefix(100))"
                )
                if await attemptURL(muxedURL, for: video, info: info, label: "\(label)/muxed") { return true }
                playerLog.notice("[\(label)] Muxed failed — no more alternatives for this client")
            }
        }

        return false
    }

    // MARK: - Attempt helpers

    /// Tries a single URL in AVPlayer. Returns true if `.readyToPlay` is received.
    /// `statusStream` finishes after `.readyToPlay` or `.failed`, making it safe to await inline.
    func attemptURL(_ url: URL, for video: Video, info: PlayerInfo, label: String) async -> Bool {
        playerLog.notice("[\(label)]: \(url.absoluteString.prefix(120))")

        state.setPlayerInfo(info)
        let isHLSManifest = label.contains("/HLS")
        let hlsPolicy = HLSPlaybackPolicy.resolve(label: label, isHLS: isHLSManifest)
        let newFormats = quality.deduplicateFormats(info.formats)
        // Never reduce quality options for adaptive/HLS streams — preserve the richest set seen.
        // Exception: muxed fallback (label contains "/muxed") always resets availableFormats to
        // the muxed-only formats. This prevents stale rqh=1-blocked adaptive formats from
        // appearing in the quality picker when they can never actually play.
        let maxCurrentHeight = state.availableFormats().map(\.height).max() ?? 0
        let maxNewHeight = newFormats.map(\.height).max() ?? 0
        let isMuxedFallback = label.contains("/muxed")
        if isMuxedFallback || newFormats.count > state.availableFormats().count || maxNewHeight > maxCurrentHeight
            || state.availableFormats().isEmpty
        {
            state.setAvailableFormats(newFormats)
        }
        playerLog.notice(
            "[\(label)] availableFormats after dedup: input=\(info.formats.count) output=\(newFormats.count) kept=\(state.availableFormats().count) maxH=\(state.availableFormats().map(\.height).max() ?? 0)"
        )
        state.setAvailableCaptions(info.captionTracks)
        quality.autoApplyCaptionPreference(info.captionTracks)

        var effectiveURL = url
        var applyHLSHints = false
        if let hlsURL = info.hlsURL, url == hlsURL {
            let videoId = video.id
            let allVariantURLs: [Int: URL]
            if hlsPolicy.filtersMasterManifest {
                let fetched = await quality.fetchHLSVariantURLsFromManager(
                    hlsURL, hlsPolicy.userAgent
                )
                if fetched.isEmpty,
                    let cached = quality.cachedHLSVariants(videoId)
                {
                    allVariantURLs = cached
                } else {
                    allVariantURLs = fetched
                }
                if !fetched.isEmpty {
                    quality.cacheHLSVariants(fetched, videoId)
                }
            } else if let cached = quality.cachedHLSVariants(videoId) {
                playerLog.notice("[\(label)] HLS: using cached manifest for \(videoId) variantCount=\(cached.count)")
                allVariantURLs = cached
            } else {
                let fetched = await quality.fetchHLSVariantURLs(hlsURL)
                allVariantURLs = fetched
                if !fetched.isEmpty {
                    quality.cacheHLSVariants(fetched, videoId)
                }
            }
            let variantURLs =
                hlsPolicy.maximumHeight.map { cap in
                    allVariantURLs.filter { $0.key <= cap }
                } ?? allVariantURLs
            playerLog.notice(
                "[\(label)] HLS: hlsURL=yes variantCount=\(variantURLs.count) effectiveQuality=\(quality.effectiveQuality())"
            )
            if hlsPolicy.requiresH264 {
                state.setAvailableFormats(
                    state.availableFormats().filter { format in
                        hlsPolicy.allowsFormat(height: format.height, mimeType: format.mimeType)
                    })
            }
            if !variantURLs.isEmpty {
                state.setHLSVariantURLs(variantURLs)
                let playableFormats = state.availableFormats().filter { variantURLs.keys.contains($0.height) }
                state.setAvailableFormats(playableFormats)
                // Use a variant playlist URL directly rather than the master manifest URL.
                // The master manifest (hls_variant) stalls AVPlayer on manifest.googlevideo.com
                // because it requires session-level auth that AVPlayer's isolated network stack
                // cannot provide. Variant playlist URLs (hls_playlist) are directly downloadable
                // — yt-dlp confirms 720p in 13 s, 1080p in 29 s for the same video.
                // Per-video pick (when set) takes precedence over the persisted default —
                // a mid-playback 403 recovery must not silently revert the user's choice.
                let preferredMaxH = hlsPolicy.cappedHeight(requested: quality.effectiveQuality().maxHeight)
                let chosen =
                    preferredMaxH
                    .flatMap { h in variantURLs.filter { $0.key <= h }.max(by: { $0.key < $1.key }) }
                    ?? variantURLs.max(by: { $0.key < $1.key })
                if let chosen {
                    if hlsPolicy.filtersMasterManifest {
                        effectiveURL = hlsURL
                        playerLog.notice(
                            "[\(label)] HLS: using H.264-filtered master with \(chosen.key)p cap and audio renditions")
                    } else {
                        effectiveURL = chosen.value
                        playerLog.notice("[\(label)] HLS: selected variant \(chosen.key)p")
                    }
                    // DIAGNOSTIC D-14: probe variant playlist + first segment before handing to AVPlayer.
                    // Ephemeral session → no cookies, no shared state.
                    // 200 → URL is publicly accessible; 403 → YouTube session (SAPISID) required.
                    // Also logs first segment URL to determine if rqh=1 is enforced at segment level.
                    let variantURL = chosen.value
                    let capturedLabel = label
                    let capturedAuthToken = state.currentAuthToken()
                    Task.detached {
                        var diagReq = URLRequest(url: variantURL)
                        diagReq.setValue(
                            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15,gzip(gfe)",
                            forHTTPHeaderField: "User-Agent"
                        )
                        diagReq.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
                        diagReq.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
                        diagReq.timeoutInterval = 8
                        guard
                            let (diagData, diagResp) = try? await URLSession(configuration: .ephemeral).data(
                                for: diagReq),
                            let http = diagResp as? HTTPURLResponse
                        else {
                            playerLog.notice(
                                "[\(capturedLabel)] D-14 HLS variant probe: fail/timeout (no-cookie/Safari UA)")
                            return
                        }
                        let playlistText = String(data: diagData, encoding: .utf8) ?? ""
                        // Find first absolute segment URL (https:// line not starting with #)
                        let firstSegURL =
                            playlistText.components(separatedBy: "\n")
                            .first { $0.hasPrefix("https://") } ?? "(no absolute URL found)"
                        // rqh=1 appears as /rqh/1/ path-style in HLS URLs (not ?rqh=1 query-style)
                        let hasRqh =
                            firstSegURL.contains("/rqh/1") || firstSegURL.contains("rqh=1")
                            || firstSegURL.contains("rqh%3D1")
                        playerLog.notice(
                            "[\(capturedLabel)] D-14 HLS variant probe: HTTP \(http.statusCode) bytes=\(diagData.count) firstSeg_rqh=\(hasRqh) firstSeg=\(firstSegURL.prefix(600))"
                        )
                        // If no absolute URL, log the first non-comment line to see relative segment format
                        if !firstSegURL.hasPrefix("https://") {
                            let firstNonComment =
                                playlistText.components(separatedBy: "\n")
                                .first { !$0.hasPrefix("#") && !$0.isEmpty } ?? "(empty)"
                            playerLog.notice(
                                "[\(capturedLabel)] D-14 first non-comment line: \(firstNonComment.prefix(200))")
                        }
                        // Also test first segment URL (if absolute) to see if segments need auth
                        if firstSegURL.hasPrefix("https://"), let segURL = URL(string: firstSegURL) {
                            var segReq = URLRequest(url: segURL)
                            segReq.setValue(
                                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15,gzip(gfe)",
                                forHTTPHeaderField: "User-Agent"
                            )
                            segReq.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
                            segReq.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
                            segReq.timeoutInterval = 8
                            // Range request — just the first byte to test access
                            segReq.setValue("bytes=0-0", forHTTPHeaderField: "Range")
                            if let (_, segResp) = try? await URLSession(configuration: .ephemeral).data(for: segReq),
                                let segHttp = segResp as? HTTPURLResponse
                            {
                                playerLog.notice(
                                    "[\(capturedLabel)] D-14 segment probe (Safari UA/no-cookie): HTTP \(segHttp.statusCode) rqh=\(hasRqh)"
                                )
                            } else {
                                playerLog.notice("[\(capturedLabel)] D-14 segment probe: fail/timeout")
                            }

                            // D-15: probe same segment WITH Bearer token — determines if
                            // OAuth2 Bearer satisfies rqh=1 for HLS path-style segments.
                            // If this returns 200/206, resource-loader interception is viable.
                            if let bearerToken = capturedAuthToken, hasRqh {
                                var segBearerReq = URLRequest(url: segURL)
                                segBearerReq.setValue(
                                    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15,gzip(gfe)",
                                    forHTTPHeaderField: "User-Agent"
                                )
                                segBearerReq.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
                                segBearerReq.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
                                segBearerReq.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
                                segBearerReq.setValue("bytes=0-0", forHTTPHeaderField: "Range")
                                segBearerReq.timeoutInterval = 8
                                if let (_, segResp2) = try? await URLSession(configuration: .ephemeral).data(
                                    for: segBearerReq),
                                    let segHttp2 = segResp2 as? HTTPURLResponse
                                {
                                    playerLog.notice(
                                        "[\(capturedLabel)] D-15 segment probe (Safari UA+Bearer): HTTP \(segHttp2.statusCode) rqh=\(hasRqh)"
                                    )
                                } else {
                                    playerLog.notice("[\(capturedLabel)] D-15 segment probe (Bearer): fail/timeout")
                                }
                            }
                        }
                    }
                }
            } else {
                playerLog.notice("[\(label)] HLS manifest fetch returned 0 variants — using master as-is")
            }
            quality.configureHLSPlayback(
                hlsPolicy.userAgent,
                hlsPolicy.maximumHeight,
                hlsPolicy.requiresH264 ? "avc1" : nil
            )
            quality.setSelectedFormatForCurrentPreference()
            applyHLSHints = true
        } else {
            playerLog.notice("[\(label)] non-HLS URL — no EXT-X-MEDIA, audio tracks will be unavailable")
        }

        state.setLastAttemptedStreamURL(effectiveURL)
        // WebSafari HLS variant playlists are served from manifest.googlevideo.com and
        // signed for a browser WEB client. The CDN checks that the requesting UA matches
        // a web browser; sending the iOS YouTube UA returns 403. Use the Safari macOS UA
        // for WebSafari HLS, and Origin + Referer for all HLS (browser-style headers).
        let hlsUA = hlsPolicy.userAgent
        var hlsHeaders: [String: String] = ["User-Agent": hlsUA]
        if isHLSManifest {
            hlsHeaders["Origin"] = "https://www.youtube.com"
            hlsHeaders["Referer"] = "https://www.youtube.com/"
        }

        let item: AVPlayerItem
        if applyHLSHints {
            // Use AVURLAsset with custom UA headers for HLS — AVFoundation handles
            // HLS natively and sends our YouTube UA for ALL requests (manifest +
            // segments). AetherEngine cannot be used here because FFmpegBuild has
            // no HTTP protocol handler, so segment sub-requests inside HLS always
            // fail regardless of the io_open callback approach.
            let uaOpts: [String: Any] = ["AVURLAssetHTTPHeaderFieldsKey": hlsHeaders]
            let asset = quality.makeHLSAsset(effectiveURL, uaOpts)
            playerLog.notice("[\(label)] HLS via AVURLAsset (native stack) url=\(effectiveURL.lastPathComponent)")
            item = AVPlayerItem(asset: asset)
        } else {
            // Non-HLS (muxed / DASH): direct AVURLAsset with iOS UA headers.
            let uaOpts: [String: Any] = ["AVURLAssetHTTPHeaderFieldsKey": hlsHeaders]
            item = AVPlayerItem(asset: AVURLAsset(url: effectiveURL, options: uaOpts))
        }
        item.audioTimePitchAlgorithm = .spectral
        // Reduce startup latency: begin playback after 0.5 s of buffered content
        // (matches the primary HLS path). Reset to system default after readyToPlay.
        item.preferredForwardBufferDuration = 0.5
        Task { [weak item] in
            try? await Task.sleep(for: .seconds(5))
            item?.preferredForwardBufferDuration = 0
        }
        if applyHLSHints {
            if let maxH = hlsPolicy.cappedHeight(requested: quality.effectiveQuality().maxHeight) {
                item.preferredMaximumResolution = CGSize(width: CGFloat(maxH) * 4, height: CGFloat(maxH))
                item.preferredPeakBitRate = quality.peakBitRate(maxH)
                playerLog.notice(
                    "[\(label)] HLS ABR hints: maxH=\(maxH)p peakBitRate=\(quality.peakBitRate(maxH) / 1_000_000)Mbps (master URL preserved)"
                )
            } else {
                // Auto: remove all constraints so AVPlayer picks the best available variant.
                item.preferredMaximumResolution = .zero
                item.preferredPeakBitRate = 0
                playerLog.notice("[\(label)] HLS ABR hints cleared (Auto quality, unconstrained)")
            }
        }
        // fix235: Guard cancellation and video identity immediately before touching the player.
        // Covers adaptive/muxed paths: a stale exhaustiveRetry (cancelled by load() or stop())
        // must not swap the AVPlayerItem under a correctly-playing video.
        guard !Task.isCancelled, state.currentVideoID() == video.id else {
            playerLog.notice(
                "⚠️ [\(label)] fix235: task cancelled or video changed (current=\(state.currentVideoID() ?? "nil") expected=\(video.id)) — aborting replaceCurrentItem"
            )
            return false
        }
        io.player.replaceCurrentItem(with: item)
        io.cancelItemObserver()

        for await status in item.statusStream {
            switch status {
            case .readyToPlay:
                playerLog.notice("[benchmark] readyToPlay — \(label) — videoId=\(video.id) title=\(video.title)")
                playerLog.notice("✅ [\(label)] readyToPlay")
                let itemDur = item.duration.seconds
                if itemDur.isFinite && itemDur > 0 {
                    let prevDur = state.duration()
                    state.setDuration(itemDur)
                    playerLog.notice(
                        "[duration] updated from AVPlayerItem: \(String(format: "%.1f", itemDur))s (was \(String(format: "%.1f", prevDur))s from metadata)"
                    )
                } else if state.duration() == 0 {
                    io.startDurationObserver(item)
                }
                if let pos = state.savedPosition(), pos > 0 {
                    state.setSavedPosition(nil)
                    io.seek(pos)
                }
                io.loadAudioTracks(item)
                state.setNeedsQuickStartup(false)
                state.setLoading(false)
                let timeToPlayMs = Int(Date().timeIntervalSince(state.videoLoadStartedAt()) * 1000)
                state.setTimeToPlayMs(timeToPlayMs)
                state.setLastSuccessfulStreamType(label)
                if timeToPlayMs > 4_000 {
                    CrashlyticsLogger.recordSlowVideoLoad(
                        videoId: video.id,
                        elapsedMs: timeToPlayMs,
                        streamType: label,
                        hasError: false
                    )
                }
                io.player.rate = Float(state.settings().playbackSpeed)
                state.setPlaying(true)
                io.launchPhase2(video, info)
                // Track whether the succeeded stream is muxed so quality-switch attempts
                // can detect the state and trigger fresh WKWebView extraction (#210).
                state.setMuxedFallback(isMuxedFallback)
                return true
            case .failed:
                let err = item.error.map { "\($0)" } ?? "nil"
                let nsErr = item.error as? NSError
                let failURL =
                    nsErr?.userInfo[NSURLErrorFailingURLStringErrorKey] as? String
                    ?? nsErr?.userInfo["NSErrorFailingURLKey"] as? String
                playerLog.error("❌ [\(label)] AVPlayerItem failed: \(err)")
                if let failURL {
                    playerLog.error("❌ [\(label)] failing URL: \(failURL.prefix(200))")
                }
                return false
            case .unknown:
                continue
            @unknown default:
                continue
            }
        }
        return false
    }

    /// Composes a video-only + audio-only adaptive stream pair via `AVMutableComposition`.
    /// Returns true on successful `.readyToPlay`.
    func attemptComposition(
        videoURL: URL, audioURL: URL,
        for video: Video, info: PlayerInfo, label: String
    ) async -> Bool {
        let videoItag =
            URLComponents(url: videoURL, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "itag" })?.value ?? "?"
        let audioItag =
            URLComponents(url: audioURL, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "itag" })?.value ?? "?"
        let videoRqh = videoURL.absoluteString.contains("rqh=1") || videoURL.absoluteString.contains("/rqh/1")

        // Use the client UA that matches the URL's signing client.
        let clientParam =
            URLComponents(url: videoURL, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "c" })?.value?.uppercased() ?? ""

        // Skip every rqh=1 stream by default — no client works without a pot= token.
        // Exception: TVAuth (TVHTML5) with a valid Bearer token. The official YouTube TV
        // app plays TVHTML5 rqh=1 adaptive streams without BotGuard — Bearer token may
        // satisfy CDN auth for authenticated TV sessions. An 8-second timeout (added to
        // the raceStream below) prevents indefinite hangs if the CDN holds the connection.
        // NOTE: BotGuard websafe fallback token (json[3] from GenerateIT) is NOT accepted
        // by the CDN for rqh=1 segments — only the full minting path (getMinter) produces
        // a CDN-accepted token, which requires a real browser JS context (WKWebView).
        // hasMintedPoToken is set in exhaustiveRetry when BotGuardWebViewRunner succeeds
        // with a full getMinter-minted token — those ARE accepted by the CDN.
        let isTVAuthBearer = label.contains("TVAuth") && state.hasAuthToken() && state.currentAuthToken() != nil
        let isAndroidVR = clientParam == "ANDROID_VR"
        #if canImport(WebKit)
        let isBotGuardMinted = label == "BotGuardWV" && state.hasMintedPoToken()
        #else
        let isBotGuardMinted = false
        #endif
        if videoRqh && !isTVAuthBearer && !isAndroidVR && !isBotGuardMinted {
            playerLog.notice("[\(label)/adaptive] skipping rqh=1 (client=\(clientParam)) — not exempt")
            return false
        }
        if videoRqh && isBotGuardMinted {
            playerLog.notice(
                "[\(label)/adaptive] attempting rqh=1 with WKWebView-minted BotGuard token (client=\(clientParam)) — CDN should accept"
            )
        } else if videoRqh {
            playerLog.notice("[\(label)/adaptive] attempting rqh=1 TVAuth with Bearer — CDN auth experiment")
        }
        let ua: String
        switch clientParam {
        case "ANDROID_VR": ua = InnerTubeClients.AndroidVR.userAgent
        case "ANDROID": ua = InnerTubeClients.Android.userAgent
        case "VISIONOS": ua = InnerTubeClients.VisionOS.userAgent
        case "TVHTML5": ua = InnerTubeClients.TV.userAgent
        case "MWEB": ua = InnerTubeClients.MWEB.userAgent
        case "WEB_CREATOR": ua = InnerTubeClients.Web.userAgent
        default: ua = InnerTubeClients.iOS.userAgent
        }

        playerLog.notice("[\(label)/adaptive] videoItag=\(videoItag) client=\(clientParam) audioItag=\(audioItag)")

        state.setPlayerInfo(info)
        let newFormats = quality.deduplicateFormats(info.formats)
        // Never reduce quality options — same policy as attemptURL.
        let maxCurrentHeight = state.availableFormats().map(\.height).max() ?? 0
        let maxNewHeight = newFormats.map(\.height).max() ?? 0
        if newFormats.count > state.availableFormats().count || maxNewHeight > maxCurrentHeight
            || state.availableFormats().isEmpty
        {
            state.setAvailableFormats(newFormats)
        }
        playerLog.notice(
            "[\(label)/adaptive] availableFormats after dedup: input=\(info.formats.count) output=\(newFormats.count) kept=\(state.availableFormats().count) maxH=\(state.availableFormats().map(\.height).max() ?? 0)"
        )
        state.setAvailableCaptions(info.captionTracks)
        quality.autoApplyCaptionPreference(info.captionTracks)

        // Inject Bearer only for TVAuth (TVHTML5 authenticated) — CDN validates the
        // TV session token for rqh=1 streams. Android VR uses Oculus UA without OAuth;
        // injecting a TV Bearer token causes CDN to hold the connection and reject it.
        var assetHeaders: [String: String] = ["User-Agent": ua]
        if videoRqh && isTVAuthBearer, let token = state.currentAuthToken() {
            assetHeaders["Authorization"] = "Bearer \(token)"
            playerLog.notice("[\(label)/adaptive] injecting Bearer auth into CDN headers for TVAuth rqh=1")
        }
        if videoRqh && isBotGuardMinted {
            // Inject youtube.com cookies (VISITOR_INFO1_LIVE) cross-domain to googlevideo.com.
            // The CDN validates bui= against VISITOR_INFO1_LIVE — without it, the CDN holds
            // the connection (no immediate 403, but our 3s loadTracks timeout fires).
            // BotGuardWebViewRunner.propagateWebViewCookies() copies WKWebView session cookies
            // into HTTPCookieStorage.shared, making VISITOR_INFO1_LIVE available here.
            let ytCookies = sources.youTubeCookies()
            if !ytCookies.isEmpty {
                assetHeaders["Cookie"] = ytCookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
                playerLog.notice(
                    "[\(label)/adaptive] injecting \(ytCookies.count) youtube.com cookies for BotGuard rqh=1 CDN auth")
            }
        }

        // CDN probe for Android VR rqh=1 — avoids loadTracks timeout when CDN enforces
        // SABR at the content level. URLSession.data(for:) accumulates the full response
        // body before returning; if the CDN stalls mid-body the 1.5s timeout fires → nil.
        //
        // Range must cover the moov atom. The CDN returns HTTP 206 for small byte ranges
        // (including bytes=0-0 and bytes=0-1023) even for SABR-enforced videos — it
        // serves the initial container bytes (ftyp box, partial moov header) freely —
        // but then stalls larger sequential reads that AVURLAsset.loadTracks needs to
        // parse track metadata. The moov atom for a typical YouTube 720p video is
        // 20–200 KB; using bytes=0-131071 (128 KB) ensures we cover it. A stalling CDN
        // delivers a few KB then hangs; URLSession.data(for:) won't return until the
        // complete 128 KB body arrives, so the 1.5s timeout fires and we bail early.
        //
        // Timing: 128 KB at 148 Mbps ≈ 7 ms; at 10 Mbps ≈ 100 ms; stall → 1.5s.
        // TVAuth with Bearer is intentionally excluded — injecting an OAuth token into
        // a bare URLSession changes CDN session state, separate from AVURLAsset context.
        if videoRqh && isAndroidVR {
            if let http = await sources.probeAndroidVRRange(videoURL, ua) {
                if http.statusCode == 403 || http.statusCode == 401 {
                    playerLog.notice(
                        "❌ [\(label)/adaptive] rqh=1 probe: HTTP \(http.statusCode) — CDN enforcing rqh, skipping composition"
                    )
                    return false
                }
                playerLog.notice(
                    "[\(label)/adaptive] rqh=1 probe: HTTP \(http.statusCode) 128KB delivered — moov atom accessible, proceeding"
                )
            } else {
                // CDN stalled before delivering 128 KB. This predicts loadTracks failure
                // (moov atom not accessible), so bail immediately rather than waiting 2s.
                playerLog.notice(
                    "⚠️ [\(label)/adaptive] rqh=1 probe: timeout after 1.5s (128KB stall) — CDN enforcing SABR, skipping composition"
                )
                return false
            }
        }

        let videoAsset = AVURLAsset(url: videoURL, options: ["AVURLAssetHTTPHeaderFieldsKey": assetHeaders])
        let audioAsset = AVURLAsset(url: audioURL, options: ["AVURLAssetHTTPHeaderFieldsKey": assetHeaders])

        do {
            // loadTracks can stall indefinitely when rqh=1 CDN URLs don't fail fast.
            // @MainActor task-group child tasks are subject to main-actor scheduling
            // pressure (XCTest accessibility callbacks), so withThrowingTaskGroup is
            // unreliable here even with Task.detached wrappers.
            //
            // Solution: use AsyncStream as a cross-thread coordination channel.
            // Both the loadTracks work AND the 8-second timeout run in fully-detached
            // tasks (thread pool, no actor isolation). Whichever finishes first yields
            // to the stream. The main-actor consumer resumes when either signal arrives,
            // regardless of main-actor scheduling pressure.
            let vTracks: [AVAssetTrack]
            let aTracks: [AVAssetTrack]
            do {
                // AVAssetTrack is not Sendable in Swift 6 strict mode.
                // Wrap the pair so AsyncStream<TrackBox?> satisfies Sendable.
                // Ownership is transferred atomically through the stream; no concurrent
                // access occurs after the box is read on the main actor.
                struct TrackBox: @unchecked Sendable {
                    let video: [AVAssetTrack]
                    let audio: [AVAssetTrack]
                }
                let (raceStream, raceCont) = AsyncStream<TrackBox?>.makeStream()

                // loadTracks on thread pool — yields result or nil on error
                Task.detached {
                    let box: TrackBox? = try? await { () async throws -> TrackBox in
                        async let v = videoAsset.loadTracks(withMediaType: .video)
                        async let a = audioAsset.loadTracks(withMediaType: .audio)
                        let (vv, aa) = try await (v, a)
                        return TrackBox(video: vv, audio: aa)
                    }()
                    raceCont.yield(box)
                    raceCont.finish()
                }

                // Timeout task — prevents indefinite CDN hang for rqh=1 Bearer experiments.
                // After finish() is called by either task, subsequent yield/finish are no-ops.
                // On tvOS/iOS: AndroidVR gets 2s — the firstByte probe (Range: bytes=0-0) is a
                // false positive for rqh=1 CDN enforcement: the CDN serves the first byte (206)
                // but stalls actual AVURLAsset segment requests. fast non-rqh videos complete
                // loadTracks in ~0.4s, so 2s is a safe margin on both platforms.
                // fix1/tvOS: 2s validated correct. fix_task240: apply same 2s cap to iOS — log
                // shows 8s × 2 (race + serial) = 16s wasted on `cnsKl2JouOc` class of video.
                let isVRAttempt = clientParam == "ANDROID_VR"
                #if os(tvOS)
                let timeoutNs: UInt64 = isVRAttempt ? 2_000_000_000 : 3_000_000_000
                #else
                // fix30 (task #230): 1.5s for non-VR iOS first-video loads.
                // fix_task240: 2s for AndroidVR (was 8s) — false-positive probe scenario.
                let timeoutNs: UInt64 =
                    isVRAttempt ? 2_000_000_000 : (state.needsQuickStartup() ? 1_500_000_000 : 8_000_000_000)
                #endif
                Task.detached {
                    try? await Task.sleep(nanoseconds: timeoutNs)
                    raceCont.yield(nil)
                    raceCont.finish()
                }

                if let firstOrNil = await raceStream.first(where: { @Sendable _ in true }),
                    let box = firstOrNil
                {
                    vTracks = box.video
                    aTracks = box.audio
                } else {
                    #if os(tvOS)
                    let timeoutSec = isVRAttempt ? 2 : 3
                    #else
                    // VR=2s (fix_task240), non-VR quick=1.5s (fix30)
                    let timeoutSec = isVRAttempt ? 2 : (state.needsQuickStartup() ? 1 : 8)
                    #endif
                    let reason = "timed out after \(timeoutSec)s or loadTracks failed"
                    playerLog.error("❌ [\(label)/adaptive] loadTracks \(reason) (rqh=\(videoRqh))")
                    return false
                }
            }

            guard let sourceVideoTrack = vTracks.first,
                let sourceAudioTrack = aTracks.first
            else {
                playerLog.error("❌ [\(label)/adaptive] no tracks in remote assets (rqh=\(videoRqh))")
                return false
            }

            let videoDuration = try await videoAsset.load(.duration)
            let timeRange = CMTimeRange(start: .zero, duration: videoDuration)
            let composition = AVMutableComposition()

            guard
                let compVideo = composition.addMutableTrack(
                    withMediaType: .video,
                    preferredTrackID: kCMPersistentTrackID_Invalid),
                let compAudio = composition.addMutableTrack(
                    withMediaType: .audio,
                    preferredTrackID: kCMPersistentTrackID_Invalid)
            else {
                playerLog.error("❌ [\(label)/adaptive] could not add composition tracks")
                return false
            }

            try compVideo.insertTimeRange(timeRange, of: sourceVideoTrack, at: .zero)
            try compAudio.insertTimeRange(timeRange, of: sourceAudioTrack, at: .zero)

            playerLog.notice("✅ [\(label)/adaptive] composition built — testing playback for \(video.id)")
            state.setLastAttemptedStreamURL(videoURL)
            let compositeItem = AVPlayerItem(asset: composition)
            compositeItem.audioTimePitchAlgorithm = .spectral
            // fix11: Fast-start — fire readyToPlay after 0.5 s of buffered content.
            // Without this, AVMutableComposition items use the system default heuristic
            // (effectively unconstrained), which adds 0.3–0.5 s to initial buffering.
            // Reset to system default (0) in a ramp Task so downstream buffering is
            // not constrained after startup (same pattern as HLS paths).
            compositeItem.preferredForwardBufferDuration = 0.5
            Task { [weak compositeItem] in
                try? await Task.sleep(for: .seconds(5))
                compositeItem?.preferredForwardBufferDuration = 0
            }
            // fix235: Guard cancellation and video identity before touching the player.
            guard !Task.isCancelled, state.currentVideoID() == video.id else {
                playerLog.notice(
                    "⚠️ [\(label)/adaptive] fix235: task cancelled or video changed (current=\(state.currentVideoID() ?? "nil") expected=\(video.id)) — aborting replaceCurrentItem"
                )
                return false
            }
            io.player.replaceCurrentItem(with: compositeItem)
            io.cancelItemObserver()

            for await status in compositeItem.statusStream {
                switch status {
                case .readyToPlay:
                    playerLog.notice(
                        "[benchmark] readyToPlay — \(label)/adaptive — videoId=\(video.id) title=\(video.title)")
                    playerLog.notice("✅ [\(label)/adaptive] readyToPlay")
                    let compDur = compositeItem.duration.seconds
                    if compDur.isFinite && compDur > 0 {
                        let prevDur = state.duration()
                        state.setDuration(compDur)
                        playerLog.notice(
                            "[duration] updated from composition AVPlayerItem: \(String(format: "%.1f", compDur))s (was \(String(format: "%.1f", prevDur))s from metadata)"
                        )
                    } else if state.duration() == 0 {
                        io.startDurationObserver(compositeItem)
                    }
                    if let pos = state.savedPosition(), pos > 0 {
                        state.setSavedPosition(nil)
                        io.seek(pos)
                    }
                    io.loadAudioTracks(compositeItem)
                    state.setNeedsQuickStartup(false)
                    state.setLoading(false)
                    let timeToPlayMs = Int(Date().timeIntervalSince(state.videoLoadStartedAt()) * 1000)
                    state.setTimeToPlayMs(timeToPlayMs)
                    if timeToPlayMs > 4_000 {
                        CrashlyticsLogger.recordSlowVideoLoad(
                            videoId: video.id,
                            elapsedMs: timeToPlayMs,
                            streamType: "\(label)/adaptive",
                            hasError: false
                        )
                    }
                    io.player.rate = Float(state.settings().playbackSpeed)
                    state.setPlaying(true)
                    io.launchPhase2(video, info)
                    return true
                case .failed:
                    let nsErr = compositeItem.error as? NSError
                    let httpStatus =
                        (nsErr?.userInfo[NSUnderlyingErrorKey] as? NSError)?.code == -12660 ? 403 : (nsErr?.code ?? -1)
                    playerLog.error(
                        "❌ [\(label)/adaptive] AVPlayerItem failed: domain=\(nsErr?.domain ?? "?") code=\(nsErr?.code ?? -1) httpStatus=\(httpStatus)"
                    )
                    return false
                case .unknown:
                    continue
                @unknown default:
                    continue
                }
            }
            return false
        } catch {
            let nsErr = error as NSError
            let httpStatus = (nsErr.userInfo[NSUnderlyingErrorKey] as? NSError)?.code == -12660 ? 403 : nsErr.code
            playerLog.error(
                "❌ [\(label)/adaptive] setup failed: domain=\(nsErr.domain) code=\(nsErr.code) httpStatus=\(httpStatus)"
            )
            return false
        }
    }

    // MARK: - Exclusive helpers

    /// Production AndroidVR rqh=1 range probe, moved verbatim from `attemptComposition`:
    /// 128 KB range request with a 1.5 s timeout on an ephemeral session; returns the
    /// HTTP response or `nil` on any transport failure or non-HTTP response.
    static func defaultProbeAndroidVRRange(_ videoURL: URL, _ ua: String) async -> HTTPURLResponse? {
        var probeReq = URLRequest(url: videoURL)
        probeReq.setValue(ua, forHTTPHeaderField: "User-Agent")
        probeReq.setValue("bytes=0-131071", forHTTPHeaderField: "Range")
        probeReq.timeoutInterval = 1.5
        if let (_, probeResp) = try? await URLSession(configuration: .ephemeral).data(for: probeReq),
            let http = probeResp as? HTTPURLResponse
        {
            return http
        }
        return nil
    }

    /// Returns the best adaptive video-only MP4 URL, respecting the user's quality preference.
    /// When `preferredQuality != .auto`, filters to formats at or below `maxHeight`, sorts
    /// by height descending then bitrate descending. Falls back to highest bitrate when no
    /// format meets the height cap.
    /// When `preferredQuality == .auto`, caps at the display's native resolution so the
    /// player never fetches a resolution higher than the screen can render.
    ///
    /// H.264 (avc1) is preferred over AV1 (av01) at any given resolution because Android-client
    /// AV1 streams require a proof-of-origin token (pot) that the app does not supply, causing
    /// systematic HTTP 403 errors on adaptive composition. H.264 streams are served without
    /// that restriction and are well-supported by AVFoundation.
    private func qualityCapVideoURL(from formats: [VideoFormat]) -> URL? {
        let maxH: Int
        if state.settings().preferredQuality != .auto, let h = state.settings().preferredQuality.maxHeight {
            maxH = h
        } else {
            // Auto: cap at the display's native resolution — no benefit loading higher
            // than what the screen can actually render.
            maxH = quality.displayMaxVideoHeight()
        }
        return PlaybackQualityManager.selectBestVideoFormat(
            from: formats,
            preferredMaxHeight: maxH,
            preferH264: true
        )?.url
    }
}
