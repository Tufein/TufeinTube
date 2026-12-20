#if !os(tvOS)
import Foundation
import CoreFoundation
import ObjectiveC
import WebKit
import os
import SmartTubeIOSCore
#if os(macOS)
import AppKit
#endif

private let tosLog = Logger(subsystem: appSubsystem, category: "TOSPlayer")

// MARK: - Embed performance state (ENG-04)
//
// Two measurements live here because this file is the only bridge reachable
// without editing TOSPlayerViewModel.swift (owned by the decompose agent):
//
// 1. Embed load time (`tosEmbedReady`): anchored at the first "ping" bridge
//    message of a not-yet-ready load — posted by `stateDetectionJS` at
//    document-end injection, in every frame — and finished at the first
//    "ready" (`!isReady → ready` transition, re-armed by the reconnect
//    reload's `isReady = false`). It therefore excludes the intentional
//    window-ready delay and cookie sync before `loadEmbed`, and starts at
//    bridge-script injection rather than navigation start. Follow-up when
//    TOSPlayerViewModel.swift is next touched: call
//    `noteEmbedLoadStarted()` at the top of `loadEmbed` (one line) to anchor
//    at navigation start instead; the generation guard already handles the
//    ping that follows it.
//
// 2. Idle tick dedupe: `stateDetectionJS` polls every 250 ms
//    (`setInterval(pollVideo, 250)`) and posts a "tick" on every poll, even
//    paused. Swift cannot throttle that JS from here (forbidden file), so
//    this file only skips redundant *Swift-side* processing of ticks whose
//    full payload repeats while not playing — see `TOSTickFingerprint`.
//    Follow-up (JS side, in `pollVideo`): after the play-retry / auto-unmute
//    / mute-tracking / stuck-buffering blocks have run, suppress the tick
//    `postMsg` when (state, t, duration, live, seekableStart, seekableEnd)
//    are all unchanged since the last posted tick and state is not playing;
//    the separate `stateChange` post must keep its current debounce. That
//    saves the cross-process post + JSON parse this dedupe cannot.

/// Identity of one processed "tick" payload. Equality is exact (no position
/// bucket): a paused video's `currentTime` is bit-identical across polls, so
/// exact equality still catches the idle case, while a seek-while-paused —
/// however small — always differs and re-processes. The live/seekable fields
/// are part of the identity because a live DVR window slides while paused;
/// those ticks intentionally never dedupe. A NaN position never equals its
/// predecessor, so malformed payloads always process.
struct TOSTickFingerprint: Equatable {
    let stateRaw: Int
    let position: Double
    let duration: Double?
    let isLive: Bool?
    let seekableStart: Double?
    let seekableEnd: Double?

    /// True only for an identical repeat of the previous tick in a known
    /// non-playing state. Playing ticks always process (position drives the
    /// progress UI, checkpointing and SponsorBlock); unknown/malformed
    /// states always process (dedupe is opportunistic, never load-bearing).
    static func shouldSkip(previous: TOSTickFingerprint?, current: TOSTickFingerprint) -> Bool {
        guard let previous, previous == current else { return false }
        return current.stateRaw != YTPlayerState.playing.rawValue
            && current.stateRaw != YTPlayerState.unknown.rawValue
    }
}

/// Per-VM bridge performance state, held as an associated object for the
/// same reason as `isLive` in TOSPlayerViewModel+NowPlaying.swift: this
/// slice must not add stored properties to TOSPlayerViewModel.swift.
@MainActor
private final class TOSWebBridgePerfState {
    var embedLoadTiming = TOSEmbedLoadTiming()
    var lastTickFingerprint: TOSTickFingerprint?
    /// Consecutive deduped idle ticks; logged once when processing resumes.
    var skippedIdleTicksInRun = 0
}

nonisolated(unsafe) private var tosWebBridgePerfAssociationKey: UInt8 = 0

// MARK: - JS Message Handling
//
// Receives every message posted by `stateDetectionJS` (see the WKUserScripts
// section of TOSPlayerViewModel.swift) via window.__nativeYTCallback.postMessage,
// relayed through `ScriptMessageProxy.userContentController(_:didReceive:)`. This
// poll-and-relay channel is the *only* way playback state reaches Swift — the
// embed is loaded as a plain page (not via the IFrame JS API), so there is no
// native postMessage contract to lean on beyond what stateDetectionJS defines.

extension TOSPlayerViewModel {

    /// Lazily-created per-VM bridge performance state (see the ENG-04 note
    /// above). Only touched from `handleScriptMessage` on the main actor.
    fileprivate var tosBridgePerfState: TOSWebBridgePerfState {
        if let existing = objc_getAssociatedObject(self, &tosWebBridgePerfAssociationKey)
            as? TOSWebBridgePerfState
        {
            return existing
        }
        let created = TOSWebBridgePerfState()
        objc_setAssociatedObject(
            self, &tosWebBridgePerfAssociationKey, created, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return created
    }

    /// Anchors embed-load timing at the current instant (first anchor of a
    /// generation wins). Called from the "ping" case while the embed is not
    /// yet ready; `loadEmbed` should call it too when next touched (see the
    /// ENG-04 note above).
    func noteEmbedLoadStarted() {
        tosBridgePerfState.embedLoadTiming.begin(at: PerformanceSignposts.shared.now())
    }

    /// Called from `ScriptMessageProxy` (main thread guaranteed by WKWebView).
    /// - Parameter frameInfo: the originating frame, threaded through from
    ///   `WKScriptMessage.frameInfo` — see `embedFrameInfo`'s doc comment for why
    ///   this is the missing link that fixes `play/seekTo/setPlaybackRate`.
    func handleScriptMessage(_ body: String, frameInfo: WKFrameInfo) {
        guard let data = body.data(using: .utf8),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let type = json["type"] as? String
        else {
            tosLog.debug("[ytCallback] unparseable message: \(body)")
            return
        }

        switch type {
        #if os(iOS)
        case "pipChange":
            handlePictureInPictureModeChange((json["mode"] as? String) ?? "")
        case "pipEnterFailed":
            handleJSPiPEnterFailed((json["error"] as? String) ?? "unknown")
        #endif
        case "surfaceTap":
            guard let visible = json["controlsVisible"] as? Bool else { return }
            surfaceTapControlsVisible = visible
            surfaceTapRevision += 1

        case "ping":
            // ENG-04: the first ping of a not-yet-ready load anchors the
            // embed-load interval that "ready" finishes. Pings also arrive
            // from the wrapper page and any subframes; `begin` keeps the
            // first anchor, and pings after ready (stale-document reloads)
            // are ignored here.
            if !isReady { noteEmbedLoadStarted() }
            tosLog.notice("[ytCallback] JS<->Swift bridge ping received")
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName("com.void.smarttube.tosplayer.bridge" as CFString),
                nil, nil, true
            )

        case "ready":
            // ENG-04: capture readiness BEFORE this case sets it — only a
            // genuine !isReady → ready transition may record embed load
            // time (see `TOSEmbedLoadTiming`).
            let wasReadyBeforeThisMessage = isReady
            // UI testing (#158): simulate YouTube's "Sign in to confirm you're not a bot"
            // check, which needs a flagged IP to reproduce for real.
            if playerError == nil,
                ProcessInfo.processInfo.arguments.contains("--uitesting-simulate-signin-required")
            {
                playerError = .signInRequired
            }
            // CAPTURE the embed iframe's frame info — exactly once, from the message
            // GUARANTEED to originate inside it: `stateDetectionJS` only posts "ready"
            // after `document.querySelector('video')` actually found the `<video>`
            // element (see pollVideo's `_prevState === -2` branch), and that query can
            // only succeed inside the iframe's own (cross-origin) document — never the
            // wrapper page's main frame, which has no `<video>` at all. From this point
            // on, `eval()` can target `play/seekTo/setPlaybackRate` JS directly at the
            // iframe via the frame-aware `evaluateJavaScript` overload. See
            // `embedFrameInfo`'s doc comment for the full root-cause story.
            if embedFrameInfo == nil {
                embedFrameInfo = frameInfo
                tosLog.notice(
                    "[frame] captured embed iframe frameInfo — isMainFrame=\(frameInfo.isMainFrame, privacy: .public) url=\(frameInfo.request.url?.absoluteString ?? "nil", privacy: .public)"
                )
            }
            applyLiveMediaState(from: json)
            isReady = true
            // ENG-04: finish the embed-load interval anchored by the first
            // "ping" (or a future `loadEmbed` hook). No anchor (ready with
            // no preceding ping) records nothing; a repeat "ready" while
            // already ready is suppressed by the generation guard.
            if let embedLoadStart = tosBridgePerfState.embedLoadTiming.finish(
                isNewReadyTransition: !wasReadyBeforeThisMessage)
            {
                PerformanceSignposts.shared.recordTOSEmbedReady(since: embedLoadStart)
            } else if !wasReadyBeforeThisMessage {
                tosLog.debug("[perf] ready transition without an anchored embed load start — not recording")
            }
            // PL-01: a fresh "ready" after a reconnect reload proves the
            // recovery worked — restore the reconnect budget.
            resetNetworkReconnectSessionAfterSuccess()
            #if os(iOS)
            // A newly loaded embed document starts with window.__tufeinPiPHold unset
            // (the iframe was reloaded, e.g. by the stuck-buffering recovery), so
            // clear the PiP visibility-hold dedupe cache before syncAutoStart() can
            // re-apply it.
            pictureInPictureController?.invalidateVisibilityHoldCache()
            syncAutoStart()
            #endif
            let readyDuration = (json["duration"] as? Double) ?? 0
            if readyDuration > 0 { setDurationIfNewlyKnown(readyDuration) }
            tosLog.notice("[ytCallback] ready — duration=\(self.duration, format: .fixed(precision: 1))s")
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName("com.void.smarttube.tosplayer.ready" as CFString),
                nil, nil, true
            )
            // play() is intentionally NOT called here. "ready" fires only after
            // video.duration > 0, meaning YouTube's MSE stream is initialised.
            // The JS pollVideo() already called video.play() at that point (see
            // stateDetectionJS), so calling it again from Swift would be a no-op or
            // could interrupt the stream seek in progress.
            sponsorTask = Task { await self.fetchSponsorSegments() }
            navigationTask = Task { await self.fetchRelatedVideos() }
            playlistTask = Task { await self.fetchPlaylistUpNext() }
            endCardsTask = Task { await self.fetchEndCards() }
            beginWatchtimeTracking()
            // Apply the user's saved playback-speed preference — parity with
            // PlaybackViewModel+Loading's `player.rate = Float(settings.playbackSpeed)`
            // at load time. setPlaybackRate's JS bridge already existed (used by the
            // standard player's speed picker via a shared call path) but TOS playback
            // always silently started at 1× regardless of the saved preference until now.
            if settings.playbackSpeed != 1.0 {
                setPlaybackRate(settings.playbackSpeed)
                tosLog.notice(
                    "[ytCallback] applied saved playback speed \(self.settings.playbackSpeed, format: .fixed(precision: 2))×"
                )
            }
            #if os(iOS)
            // #283: duration is known now — Now Playing info (lock screen, Control
            // Center, headphone buttons) can be populated correctly for the first time.
            setupRemoteCommandCenter()
            updateNowPlayingInfo()
            #endif

        case "stateChange":
            let raw = (json["state"] as? Int) ?? 999
            playerState = YTPlayerState(raw: raw)
            refreshIdleTimerForPlayback()
            tosLog.debug("[ytCallback] stateChange → \(raw)")
            #if os(iOS)
            updateNowPlayingPlayback()
            #endif
            if playerState == .playing {
                // PL-01: actually playing — the reconnect session succeeded.
                resetNetworkReconnectSessionAfterSuccess()
                notePlaybackPlayingForBackgroundForcePlay()
                // Some resumes happen through the embed's own controls (not play()),
                // which resets playbackRate; re-apply the effective saved speed.
                if abs(settings.playbackSpeed - 1.0) > 0.001 {
                    setPlaybackRate(settings.playbackSpeed)
                }
                CFNotificationCenterPostNotification(
                    CFNotificationCenterGetDarwinNotifyCenter(),
                    CFNotificationName("com.void.smarttube.tosplayer.playing" as CFString),
                    nil, nil, true
                )
            } else if playerState == .paused {
                #if os(iOS)
                forcePlayIfPausedInBackground()
                #endif
            } else if playerState == .ended {
                // #109: TOSPlayerViewModel never had any end-of-video handling at
                // all — never ported from PlaybackViewModel+Navigation.handlePlaybackEnd()
                // when TOS became the iOS default. Without this, every video just
                // stops at YouTube's own native "replay" end screen regardless of
                // the Autoplay/queue settings.
                handlePlaybackEnd()
            }

        case "autoUnmuted":
            // One-shot trace from stateDetectionJS's pollVideo: confirms the
            // load-muted-then-unmute workaround dropped the mute once forward
            // playback was observed (see pollVideo's doc comment).
            let unmutedAt = (json["t"] as? Double) ?? -1
            let stillMuted = (json["muted"] as? Bool) ?? true
            tosLog.notice(
                "[ytCallback] 🔊 auto-unmuted at t=\(unmutedAt, format: .fixed(precision: 2))s — video.muted now \(stillMuted, privacy: .public)"
            )

        case "muteChange":
            let nowMuted = (json["muted"] as? Bool) ?? false
            let wasMuted = (json["prevMuted"] as? Bool) ?? !nowMuted
            let muteT = (json["t"] as? Double) ?? 0
            tosLog.notice(
                "[ytCallback] 🔇 muteChange \(wasMuted, privacy: .public)→\(nowMuted, privacy: .public) at t=\(muteT, format: .fixed(precision: 2))s"
            )

        case "pageHidden":
            tosLog.notice("[ytCallback] 📴 page hidden (app backgrounded)")
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName("com.void.smarttube.tosplayer.pagehidden" as CFString),
                nil, nil, true
            )

        case "pageVisible":
            let wasHidden = (json["wasHidden"] as? Bool) ?? false
            tosLog.notice("[ytCallback] 📲 page visible (wasHidden=\(wasHidden, privacy: .public))")
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName("com.void.smarttube.tosplayer.pagevisible" as CFString),
                nil, nil, true
            )
            // Recovery for a first-frame wedge: a buffering embed at t=0 whose
            // 'ready' fired while the page was still hidden can stay stuck even
            // after becoming visible (the JS visible-branch calls play(), but
            // MSE appends that were suspended may never resume). Lifting the
            // OS-level suspension plus an explicit play() from the correct
            // iframe frame restarts the media pipeline. Cheap and idempotent.
            if playerState == .buffering, currentTime <= 0.1 {
                #if os(iOS)
                Task { await webView.setAllMediaPlaybackSuspended(false) }
                #endif
                play()
            }

        case "stuckBuffering":
            let stage = (json["stage"] as? String) ?? "?"
            let stuckT = (json["t"] as? Double) ?? 0
            tosLog.notice(
                "[ytCallback] ⏳ stuck buffering recovered — stage=\(stage, privacy: .public) at t=\(stuckT, format: .fixed(precision: 1))s"
            )

        case "bgRemute":
            let bgrT = (json["t"] as? Double) ?? 0
            let retries = (json["retriesArmed"] as? Int) ?? 0
            tosLog.notice(
                "[ytCallback] 🔇 bgRemute — iOS re-muted after background at t=\(bgrT, format: .fixed(precision: 2))s — arming \(retries, privacy: .public) retry polls"
            )

        case "userMute":
            let umT = (json["t"] as? Double) ?? 0
            tosLog.notice(
                "[ytCallback] 🔇 userMute — video.muted=true without background event at t=\(umT, format: .fixed(precision: 2))s (treating as user action, no retry)"
            )

        case "pollUnmuted":
            let puT = (json["t"] as? Double) ?? 0
            let puRetries = (json["retriesLeft"] as? Int) ?? 0
            let puMuted = (json["muted"] as? Bool) ?? true
            tosLog.notice(
                "[ytCallback] 🔊 pollUnmuted at t=\(puT, format: .fixed(precision: 2))s muted=\(puMuted, privacy: .public) retriesLeft=\(puRetries, privacy: .public)"
            )

        case "tick":
            let t = (json["t"] as? Double) ?? 0
            let s = (json["state"] as? Int) ?? 999
            // ENG-04 idle dedupe: an identical non-playing tick repeats the
            // previous tick's assignments and decisions exactly (state is in
            // the fingerprint, so no state-change/played notification, the
            // one-shot first-tick/timeadvanced signals — playing-only — or
            // checkpointing can be lost). Never dedupe while a skip landing
            // is pending: the next tick may be its confirmation. While
            // paused this only defers SponsorBlock re-evaluation until the
            // next position/state change (e.g. pressing play), which is also
            // when a settings/segments change made during the pause applies.
            let tickFingerprint = TOSTickFingerprint(
                stateRaw: s,
                position: t,
                duration: json["duration"] as? Double,
                isLive: json["live"] as? Bool,
                seekableStart: json["seekableStart"] as? Double,
                seekableEnd: json["seekableEnd"] as? Double)
            let perfState = tosBridgePerfState
            if pendingSkipLog == nil,
                TOSTickFingerprint.shouldSkip(
                    previous: perfState.lastTickFingerprint, current: tickFingerprint)
            {
                perfState.skippedIdleTicksInRun &+= 1
                break
            }
            if perfState.skippedIdleTicksInRun > 0 {
                tosLog.debug(
                    "[ytCallback] tick processing resumed after \(perfState.skippedIdleTicksInRun, privacy: .public) deduped idle tick(s)"
                )
                perfState.skippedIdleTicksInRun = 0
            }
            perfState.lastTickFingerprint = tickFingerprint
            currentTime = t
            applyLiveMediaState(from: json)
            // "ready" fires on the very first poll, before video.duration has
            // necessarily loaded (the video starts muted for autoplay-policy
            // reasons, so metadata can lag a poll or two) — confirmed live:
            // duration stuck at 0.0 for an entire session, which made
            // saveProgress()'s `duration <= 0` guard skip the watch-history
            // checkpoint on every dismiss, even with auth working correctly.
            // Refresh from tick too, once a real value is available.
            if let tickDuration = json["duration"] as? Double, tickDuration > 0 {
                setDurationIfNewlyKnown(tickDuration)
            }
            let newState = YTPlayerState(raw: s)
            if newState == .playing { checkpointIfDue() }
            if !hasReceivedFirstTick {
                hasReceivedFirstTick = true
                tosLog.notice("[ytCallback] first tick — state=\(s) t=\(t, format: .fixed(precision: 2))s")
                CFNotificationCenterPostNotification(
                    CFNotificationCenterGetDarwinNotifyCenter(),
                    CFNotificationName("com.void.smarttube.tosplayer.tickstarted" as CFString),
                    nil, nil, true
                )
            }
            let wasActivelyPlaying = playerState == .playing || playerState == .buffering
            let isNowActivelyPlaying = newState == .playing || newState == .buffering
            if isNowActivelyPlaying && !wasActivelyPlaying {
                tosLog.notice("[ytCallback] tick detected active playback (state=\(s)) — firing playing notification")
                CFNotificationCenterPostNotification(
                    CFNotificationCenterGetDarwinNotifyCenter(),
                    CFNotificationName("com.void.smarttube.tosplayer.playing" as CFString),
                    nil, nil, true
                )
            }
            if newState != playerState {
                tosLog.notice(
                    "[ytCallback] tick state: \(self.playerState.rawValue) → \(s) at t=\(t, format: .fixed(precision: 1))s"
                )
                CFNotificationCenterPostNotification(
                    CFNotificationCenterGetDarwinNotifyCenter(),
                    CFNotificationName("com.void.smarttube.tosplayer.state.\(s)" as CFString),
                    nil, nil, true
                )
            }
            // "timeadvanced" — fires ONCE, on the first tick where currentTime has
            // moved past 0.1 while the player is in state=playing. The existing
            // "playing" Darwin notification is loose: it fires on state=1 OR
            // state=3 (buffering), so a stuck-at-t=0 buffering IFrame triggers it
            // without the playhead ever moving. "timeadvanced" is the strict
            // signal that the video is actually playing — used by the iOS UI
            // test (TOSPlayerIOSUITests) to gate the "video is actually playing"
            // assertion and the screenshot capture. Without it, the test would
            // pass on a thumbnail screenshot, which is what bit us in the
            // previous turn. The t > 0.1 threshold matches the existing
            // autoUnmuted JS check (stateDetectionJS, `_autoUnmuted` branch),
            // so the two signals share the same notion of "actually playing".
            if !hasReceivedTimeAdvanced, newState == .playing, t > 0.1 {
                hasReceivedTimeAdvanced = true
                tosLog.notice(
                    "[ytCallback] 🎬 time advanced — t=\(t, format: .fixed(precision: 2))s, state=\(s) — firing timeadvanced notification"
                )
                CFNotificationCenterPostNotification(
                    CFNotificationCenterGetDarwinNotifyCenter(),
                    CFNotificationName("com.void.smarttube.tosplayer.timeadvanced" as CFString),
                    nil, nil, true
                )
            }
            playerState = newState
            // PL-01: tick ticks can be the first sign of recovered
            // playback (stateChange is debounced in the JS poll).
            if newState == .playing {
                resetNetworkReconnectSessionAfterSuccess()
            }
            checkSponsorSkip(at: t)
            // Confirm/observe the landing of any in-flight auto-skip seek (no-op when
            // none is pending — see PendingSkipLog for why this must happen here, on
            // the next observed tick, rather than synchronously after seekTo()).
            logSkipLanding(at: t)

        case "error":
            let code = (json["code"] as? Int) ?? -1
            let errText = (json["text"] as? String) ?? ""
            let errName: String
            switch code {
            case 2:
                errName = "invalid-param"
                playerError = .iframeError(code)
            case 5:
                errName = "html5-not-supported"
                playerError = .iframeError(code)
            case 100:
                errName = "video-not-found"
                playerError = .notFound
            case 101, 150:
                errName = "embedding-disabled"
                playerError = .embeddingDisabled
            case 153:
                errName = "player-config-error"
                playerError = .iframeError(code)
            case -2:
                errName = "sign-in-required"
                playerError = .signInRequired
            default:
                errName = "unknown(\(code))"
                playerError = .iframeError(code)
            }
            tosLog.notice(
                "[ytCallback] ❌ player error \(code) (\(errName)) text='\(errText)' isFatal=\(self.playerError?.isFatal ?? false) reconnectKind=\(String(describing: self.playerError?.reconnectFailureKind))"
            )
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName("com.void.smarttube.tosplayer.error.\(code)" as CFString),
                nil, nil, true
            )

        default:
            break
        }
    }

    /// Sets `duration` and fires `tosplayer.durationknown` the first time a
    /// positive value becomes available — whether that happens on "ready"
    /// (duration already known) or later via "tick" (the common case: "ready"
    /// fires before video.duration has loaded, since the embed starts muted
    /// for autoplay-policy reasons and metadata can lag a poll or two).
    private func setDurationIfNewlyKnown(_ value: Double) {
        let wasKnown = duration > 0
        duration = value
        guard !wasKnown else { return }
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName("com.void.smarttube.tosplayer.durationknown" as CFString),
            nil, nil, true
        )
    }

    /// Captures the WKWebView's currently-rendered content and writes it to a PNG
    /// at `path`. Used by `TOSPlayerIOSUITests` to verify that the video is
    /// actually rendering frames (not just that the playhead is advancing) —
    /// `XCUIScreen.main.screenshot()` only captures the simulator's on-screen
    /// pixels, which are black when the WKWebView is in a hidden state (e.g. the
    /// SwiftUI `.overlay` path used by the test sets `document.hidden=true` on
    /// the IFrame, pausing the renderer). `webView.takeSnapshot` captures the
    /// rendered web content directly, regardless of view visibility, so the
    /// resulting PNG shows the actual video frame.
    ///
    /// Posted as a Darwin notification response so the test can `wait(for:)`
    /// the file to land: `com.void.smarttube.tosplayer.snapshot.taken`.
    /// `success=false` in the completion closure is also signalled by the
    /// notification firing (the test should treat both outcomes as "snapshot
    /// ready" and just check whether the file exists / has nonzero size).
    func takeSnapshot(to path: String, completion: ((Bool) -> Void)? = nil) {
        let url = URL(fileURLWithPath: path)
        // Ensure the parent directory exists (XCUITest's /tmp/smarttube-logs
        // is created by the test, but a manual launch might not have it).
        let parentDir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        webView.takeSnapshot(with: nil) { [weak self] image, error in
            guard self != nil else {
                completion?(false)
                CFNotificationCenterPostNotification(
                    CFNotificationCenterGetDarwinNotifyCenter(),
                    CFNotificationName("com.void.smarttube.tosplayer.snapshot.taken" as CFString),
                    nil, nil, true
                )
                return
            }
            if let error = error {
                tosLog.error("[snapshot] takeSnapshot failed: \(error.localizedDescription, privacy: .public)")
                completion?(false)
                CFNotificationCenterPostNotification(
                    CFNotificationCenterGetDarwinNotifyCenter(),
                    CFNotificationName("com.void.smarttube.tosplayer.snapshot.taken" as CFString),
                    nil, nil, true
                )
                return
            }
            let pngData: Data?
            #if os(iOS)
            pngData = image?.pngData()
            #else
            if let image,
                let tiff = image.tiffRepresentation,
                let rep = NSBitmapImageRep(data: tiff)
            {
                pngData = rep.representation(using: .png, properties: [:])
            } else {
                pngData = nil
            }
            #endif
            guard let data = pngData else {
                tosLog.error("[snapshot] no image/PNG data returned")
                completion?(false)
                CFNotificationCenterPostNotification(
                    CFNotificationCenterGetDarwinNotifyCenter(),
                    CFNotificationName("com.void.smarttube.tosplayer.snapshot.taken" as CFString),
                    nil, nil, true
                )
                return
            }
            do {
                try data.write(to: url, options: .atomic)
                tosLog.notice("[snapshot] saved \(data.count, privacy: .public) bytes to \(path, privacy: .public)")
                completion?(true)
            } catch {
                tosLog.error("[snapshot] write failed: \(error.localizedDescription, privacy: .public)")
                completion?(false)
            }
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName("com.void.smarttube.tosplayer.snapshot.taken" as CFString),
                nil, nil, true
            )
        }
    }

    /// PNG data of the WKWebView's currently rendered surface, for the
    /// user-facing Screenshot menu action (V3). Thin async sibling of
    /// `takeSnapshot(to:completion:)`: same `webView.takeSnapshot` capture
    /// and platform PNG conversion, but returns bytes instead of writing a
    /// test file (and does not post the test Darwin notification).
    ///
    /// Semantics — an honest "screenshot", not a clean video-only frame:
    /// the whole rendered web surface is captured, so YouTube's own chrome
    /// (title/controls), captions/subtitles and any other page content
    /// visible at capture time are included. There is no way to grab just
    /// the embedded `<video>` pixels through `WKWebView.takeSnapshot`.
    ///
    /// - Returns: PNG bytes, or `nil` when the snapshot fails or yields no
    ///   image — callers surface that as a capture failure, never a crash.
    func captureScreenshotPNGData() async -> Data? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            webView.takeSnapshot(with: nil) { image, error in
                if let error {
                    tosLog.error("[screenshot] takeSnapshot failed: \(error.localizedDescription, privacy: .public)")
                    continuation.resume(returning: nil)
                    return
                }
                #if os(iOS)
                continuation.resume(returning: image?.pngData())
                #else
                if let image,
                    let tiff = image.tiffRepresentation,
                    let rep = NSBitmapImageRep(data: tiff)
                {
                    continuation.resume(returning: rep.representation(using: .png, properties: [:]))
                } else {
                    continuation.resume(returning: nil)
                }
                #endif
            }
        }
    }
}
#endif  // !os(tvOS)
