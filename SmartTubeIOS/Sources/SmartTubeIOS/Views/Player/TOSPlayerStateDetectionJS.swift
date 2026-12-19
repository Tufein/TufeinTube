#if !os(tvOS)
import Foundation
import SmartTubeIOSCore

/// JavaScript sources injected into the YouTube embed page, plus the
/// frame-targeted command scripts evaluated against its `<video>` element.
///
/// Extracted verbatim from `TOSPlayerViewModel` (behaviour unchanged):
/// `webkitHiderJS` / `blockVisibilityChangeScript` / `stateDetectionJS` are
/// the `WKUserScript`s installed in the view model's `WKWebViewConfiguration`,
/// and the command builders produce the exact strings the view model's
/// `play()` / `pause()` / `seekTo()` / `setPlaybackRate()` / `setVideoVolume()`
/// previously built inline.
enum TOSPlayerStateDetectionJS {  // swiftlint:disable:this type_body_length

    // MARK: - W13 Video Fit (fill) scale computation
    //
    // The embed letterboxes because the video element fits its container.
    // Fill scales the container (`.html5-video-container`, centre origin) by
    // the ratio between surface aspect and video aspect, cropping the
    // overflow symmetrically; aspect is preserved. The live transform is
    // applied inside `stateDetectionJS` (see `applyVideoFit` there) because
    // only the page knows the real surface size (`window.innerWidth/Height`)
    // and the real video aspect (`videoWidth/videoHeight`) — and the poll
    // loop already re-visits the `<video>` element every tick plus on
    // resize, so rotation / aspect changes re-fit with no Swift round-trip.
    // These pure Swift twins exist so the computation is unit-testable and
    // give the JS mirror below a single documented formula to follow.

    /// Sane upper bound for the fill scale: portrait surfaces holding a
    /// landscape video would otherwise need >3× (a heavily cropped, soft
    /// upscale). The JS in `stateDetectionJS` mirrors this literal (`2`);
    /// `TOSVideoFitScaleTests` pins both sides.
    static let maximumVideoFitScale: Double = 2

    /// Pure fill scale for a surface/video pair: `1` means "already fills"
    /// (aspects match — the no-op case). Invalid (non-positive or
    /// non-finite) dimensions yield `1` (fit, today's behaviour).
    ///
    /// Formula: `max(surfaceAspect/videoAspect, videoAspect/surfaceAspect)`,
    /// clamped to `maximumVideoFitScale`. The max of a ratio and its inverse
    /// is always ≥ 1, so one axis always lands exactly flush while the other
    /// overflows symmetrically around the centre origin.
    static func fillScale(
        surfaceWidth: Double, surfaceHeight: Double,
        videoWidth: Double, videoHeight: Double,
        maximumScale: Double = maximumVideoFitScale
    ) -> Double {
        guard surfaceWidth > 0, surfaceHeight > 0, videoWidth > 0, videoHeight > 0,
            surfaceWidth.isFinite, surfaceHeight.isFinite, videoWidth.isFinite, videoHeight.isFinite
        else { return 1 }
        let surfaceAspect = surfaceWidth / surfaceHeight
        let videoAspect = videoWidth / videoHeight
        let scale = max(surfaceAspect / videoAspect, videoAspect / surfaceAspect)
        guard scale.isFinite, scale > 1 else { return 1 }
        return min(scale, max(1, maximumScale))
    }

    /// Mode-aware scale: `.fit` is always `1` (no transform, current
    /// behaviour byte-for-byte); `.fill` delegates to `fillScale`.
    static func videoFitScale(
        mode: AppSettings.VideoFitMode,
        surfaceWidth: Double, surfaceHeight: Double,
        videoWidth: Double, videoHeight: Double
    ) -> Double {
        mode == .fill
            ? fillScale(
                surfaceWidth: surfaceWidth, surfaceHeight: surfaceHeight,
                videoWidth: videoWidth, videoHeight: videoHeight)
            : 1
    }

    /// Swift → page push for the persisted Video Fit mode. Sets the global
    /// `applyVideoFit` in `stateDetectionJS` reads every poll, then applies
    /// immediately when that script is already installed in the targeted
    /// frame. Frame targeting is the caller's job (`vm.eval` targets
    /// `embedFrameInfo`; before the first "ready" it no-ops in the wrapper
    /// frame and TOSPlayerView re-pushes on `isReady`). Instant switch, no
    /// CSS transition — Reduce Motion is therefore irrelevant here.
    static func setVideoFitJS(_ mode: AppSettings.VideoFitMode) -> String {
        "(function(){window.__tufeinVideoFitMode='\(mode.rawValue)';"
            + "if(typeof window.__tufeinApplyVideoFit==='function'){window.__tufeinApplyVideoFit();}"
            + "return {videoFitMode: window.__tufeinVideoFitMode};})();"
    }

    /// Injected at atDocumentStart into every frame BEFORE blockVisibilityChangeScript.
    /// Hides window.webkit before any page script runs so YouTube's player can't detect
    /// the WKWebView environment. Stores the native ytCallback reference as
    /// window.__nativeYTCallback for stateDetectionJS.
    ///
    /// Also captures the native `addEventListener` as
    /// `window.__tufeinNativeAddEventListener` BEFORE blockVisibilityChangeScript
    /// overrides `EventTarget.prototype.addEventListener`: stateDetectionJS's own
    /// visibilitychange handler (pageVisible recovery + _wasHidden bg-remute) must
    /// still register and fire even while page scripts are blocked from those events.
    static let webkitHiderJS: String = """
        (function() {
            try {
                var nativeAdd = null;
                try {
                    if (typeof EventTarget !== 'undefined' && EventTarget
                        && EventTarget.prototype
                        && typeof EventTarget.prototype.addEventListener === 'function') {
                        nativeAdd = EventTarget.prototype.addEventListener;
                    }
                } catch (e0) {}
                if (!nativeAdd && typeof document !== 'undefined' && document
                    && typeof document.addEventListener === 'function') {
                    nativeAdd = document.addEventListener;
                }
                if (nativeAdd) {
                    window.__tufeinNativeAddEventListener = nativeAdd;
                }
            } catch(e) {}
            try {
                var wk = window.webkit;
                if (!wk) return;
                var mh = wk.messageHandlers;
                window.__nativeYTCallback = (mh && mh.ytCallback) ? mh.ytCallback : null;
                Object.defineProperty(window, 'webkit', {
                    get: function() { return undefined; },
                    set: function() {},
                    configurable: true,
                    enumerable: false
                });
            } catch(e) {}
        })();
        """

    /// Always-on Page Visibility masking adapted from Unwatched (github.com/fer0n/Unwatched,
    /// GPL-3.0) — `Unwatched/Unwatched/View/Player/PlayerWebView/PlayerWebView+Scripts.swift`
    /// (`blockVisibilityChangeScript`). Injected at atDocumentStart AFTER webkitHiderJS
    /// and forMainFrameOnly: false (the video lives in the cross-origin YouTube iframe).
    /// Replaces the old conditional getter patch: document.hidden/visibilityState are
    /// masked unconditionally, page addEventListener registrations for visibility/lifecycle
    /// events are dropped, and the inline handlers are neutralized. stateDetectionJS keeps
    /// its own visibilitychange handler via the saved native addEventListener.
    static let blockVisibilityChangeScript: String = """
        (function() {
            try {
                Object.defineProperty(document, 'hidden', {
                    get: function() { return false; },
                    configurable: true
                });
                Object.defineProperty(document, 'visibilityState', {
                    get: function() { return 'visible'; },
                    configurable: true
                });
                try {
                    Object.defineProperty(document, 'webkitHidden', {
                        get: function() { return false; },
                        configurable: true
                    });
                    Object.defineProperty(document, 'webkitVisibilityState', {
                        get: function() { return 'visible'; },
                        configurable: true
                    });
                } catch (e) {}
                document.hasFocus = function() { return true; };

                var blockedTypes = ['visibilitychange', 'webkitvisibilitychange', 'pagehide', 'freeze'];
                if (typeof EventTarget !== 'undefined' && EventTarget && EventTarget.prototype
                    && typeof EventTarget.prototype.addEventListener === 'function') {
                    var originalAddEventListener = EventTarget.prototype.addEventListener;
                    EventTarget.prototype.addEventListener = function(type, listener, options) {
                        if (blockedTypes.indexOf(type) !== -1) {
                            return;
                        }
                        return originalAddEventListener.call(this, type, listener, options);
                    };
                }

                Object.defineProperty(document, 'onvisibilitychange', {
                    get: function() { return null; },
                    set: function() {},
                    configurable: true
                });
                Object.defineProperty(document, 'onwebkitvisibilitychange', {
                    get: function() { return null; },
                    set: function() {},
                    configurable: true
                });
            } catch (error) {
                // best-effort: leave visibility reporting untouched if anything throws
            }
        })();
        """

    /// JavaScript injected at document-end into the YouTube embed page.
    /// Polls the `<video>` element and relays state via
    /// window.__nativeYTCallback (saved by webkitHiderJS before
    /// window.webkit was hidden). Playback-critical cadence is
    /// unchanged: 250 ms while playing, buffering/seeking, ended or
    /// pre-ready. W10 adaptive cadence re-creates that interval on
    /// transitions (at the end of `pollVideo`, after the tick and
    /// `stateChange` posts, so a transition is never delayed by the
    /// re-arm itself): paused-but-visible (debounced state 2, not
    /// ended) polls at 1000 ms — 4× fewer wakeups, justified because a
    /// paused `currentTime` cannot move, so nothing position-based is
    /// lost, and ≤1 s is the worst-case extra reporting latency for a
    /// play/seek/mute out of paused — and hidden stops the timer
    /// outright (`clearInterval`), restarted with an immediate tick
    /// from the visibilitychange→visible handler. Note iOS masks
    /// `document.hidden` to false via `blockVisibilityChangeScript`,
    /// so the hidden gate is live only where that masking does not
    /// apply (unmasked macOS/desktop frames, PiP detached states);
    /// on masked iOS the handler always takes its visible branch.
    ///
    /// W7 idle suppression (JS half of the W6 ENG-04 dedupe in
    /// `TOSPlayerViewModel+WebBridge`) is retained on top of the
    /// adaptive cadence: an unchanged tick is not posted across the
    /// bridge while paused, ended or hidden (ended therefore still
    /// polls at 250 ms but posts nothing while unchanged). Safe while
    /// paused because `currentTime` cannot move, so SponsorBlock
    /// position reporting loses nothing: it only matters once playing
    /// resumes, and playing ticks are never slowed or suppressed
    /// (advancing `t`), and the visibilitychange→visible handler
    /// resets the posted-tick fingerprint. A state transition, seek,
    /// duration arrival or live/DVR window change always makes the
    /// tick changed, so it always posts on the next poll;
    /// `stateChange` — which drives end-of-video handling in
    /// WebBridge — stays outside the suppression. It is poll-driven
    /// in JS (posted from `pollVideo` on a debounced-state change),
    /// so transitions into paused/ended are detected at the 250 ms
    /// cadence before any slowing, while play out of paused is
    /// detected ≤1000 ms after it happens and that same poll then
    /// re-arms 250 ms immediately. There is no `seeked` listener in
    /// this script, so a seek-while-paused likewise posts on the next
    /// (≤1000 ms) poll — an explicit ≤1 s reporting delay (the
    /// fingerprint change guarantees it is never dropped). Poll-
    /// calibrated counters stretch in wall-clock while paused (e.g.
    /// play-retry at `t === 0`), except the stuck-buffering watchdog:
    /// buffering is never slowed, so its 24/48-poll ≈6s/12s timing is
    /// unchanged.
    ///
    /// W13 Video Fit: `mediaState` additionally reports `videoWidth` /
    /// `videoHeight` (additive, backward-compatible — existing Swift handlers
    /// ignore unknown fields) and the tick fingerprint includes them so an
    /// aspect change while paused still posts. When Swift sets
    /// `window.__tufeinVideoFitMode === 'fill'` (see `setVideoFitJS`),
    /// `applyVideoFit` scales `.html5-video-container` about its centre by
    /// `max(surfaceAspect/videoAspect, videoAspect/surfaceAspect)` clamped
    /// to ≤2 — mirroring `TOSPlayerStateDetectionJS.fillScale` — so the
    /// video fills the surface with symmetric crop instead of letterboxing.
    /// Unset/other values leave the historical fit layout untouched.
    static let stateDetectionJS: String = """
        (function() {
            try {
                var _cb = window.__nativeYTCallback;
                if (_cb) _cb.postMessage('{"type":"ping"}');
            } catch(e) {}

            var _prevState = -2;
            var _playAttempts = 0;
            var _autoUnmuted = false;
            var _pausedCandidate = false;
            var _prevMuted = null;
            // Set to true by visibilitychange when the page hides (app backgrounds).
            // Cleared when we detect a mute→true transition caused by the hide, so the
            // subsequent false→true mute is attributed to iOS, not to the user.
            var _wasHidden = false;
            // When > 0, pollVideo re-applies unmute each tick and decrements.
            // Started when we detect iOS re-muted the video after a background event.
            // Cap of 12 polls ≈ 3 seconds — enough for YouTube's player to finish
            // re-initialising after setAllMediaPlaybackSuspended(false), but short enough
            // that we don't fight a user-intentional mute forever.
            var _bgRemutePollRetries = 0;
            // Stuck-buffering recovery: if the reported state stays buffering (3)
            // while currentTime does not advance for ~6s (≈24 polls), the embed
            // has wedged (hidden-page config check, stalled MSE append, suspended
            // media). pollVideo then jogs the playhead and re-plays muted; if it
            // is STILL stuck after a second window, a single location.reload()
            // restarts the embed. Both steps are once-per-stall and re-armed by
            // any forward progress.
            var _stuckPolls = 0;
            var _stuckJogged = false;
            var _stuckReloaded = false;
            var _lastAdvanceT = 0;
            // W7 idle tick suppression (JS half of the W6 dedupe):
            // fingerprint of the last tick actually posted. pollVideo
            // keeps running (the blocks above the tick post —
            // play-retry, auto-unmute, mute tracking, stuck watchdog
            // — are calibrated in polls), but an unchanged tick is
            // not posted across the bridge while paused, ended or
            // hidden. See the tick site for the safety rules.
            var _hasPostedTick = false;
            var _lastPostedTickState = -999;
            var _lastPostedTickT = -1;
            var _lastPostedTickDuration = -1;
            var _lastPostedTickLive = null;
            var _lastPostedTickSeekableStart = -1;
            var _lastPostedTickSeekableEnd = -1;
            // W13: videoWidth/videoHeight are part of the tick fingerprint so
            // an aspect change (e.g. adaptive stream switching resolution)
            // posts a tick even while paused/ended.
            var _lastPostedTickVideoWidth = 0;
            var _lastPostedTickVideoHeight = 0;
            // W10 adaptive cadence: handle of the live poll timer and
            // its current period (ms). Re-created only on transitions
            // (see the end of pollVideo) and stopped outright while
            // hidden; the visibilitychange→visible handler restarts
            // it. 250 ms is the unchanged playback-critical cadence;
            // 1000 ms is the paused-but-visible cadence (see the
            // stateDetectionJS doc comment for the justification).
            var _pollTimer = null;
            var _pollIntervalMs = 250;

            function postMsg(obj) {
                try {
                    var cb = window.__nativeYTCallback;
                    if (cb) cb.postMessage(JSON.stringify(obj));
                } catch(e) {}
            }

            // W10: (re-)create the poll timer at the given period.
            function armPollTimer(ms) {
                if (_pollTimer !== null) clearInterval(_pollTimer);
                _pollIntervalMs = ms;
                _pollTimer = setInterval(pollVideo, ms);
            }

            // W10: stop the poll timer outright (hidden state).
            function stopPollTimer() {
                if (_pollTimer !== null) {
                    clearInterval(_pollTimer);
                    _pollTimer = null;
                }
            }

            // Live/DVR + finite-duration probe (PL-09). JSON.stringify turns
            // Infinity/NaN into null, so sanitise the media duration and report the
            // finite seekable range separately; Swift applies LiveSeekPolicy to
            // live seeks while VOD keeps its existing finite-duration seeking.
            function mediaState(video) {
                var rawDuration = video.duration;
                var hasFiniteDuration =
                    typeof rawDuration === 'number' && isFinite(rawDuration) && rawDuration > 0;
                var isInfiniteDuration =
                    typeof rawDuration === 'number' && rawDuration === Infinity;
                var seekableStart = 0;
                var seekableEnd = 0;
                try {
                    var seekable = video.seekable;
                    if (seekable && seekable.length > 0) {
                        var s0 = seekable.start(0);
                        var s1 = seekable.end(seekable.length - 1);
                        if (typeof s0 === 'number' && isFinite(s0) && s0 >= 0) seekableStart = s0;
                        if (typeof s1 === 'number' && isFinite(s1) && s1 >= seekableStart) seekableEnd = s1;
                    }
                } catch (e) {}
                // W13: intrinsic video size (0 until metadata arrives). Additive
                // fields — pre-W13 Swift handlers ignore them.
                var videoWidth = 0;
                var videoHeight = 0;
                try {
                    if (typeof video.videoWidth === 'number' && video.videoWidth > 0) videoWidth = video.videoWidth;
                    if (typeof video.videoHeight === 'number' && video.videoHeight > 0) videoHeight = video.videoHeight;
                } catch (e) {}
                return {
                    duration: hasFiniteDuration ? rawDuration : 0,
                    live: isInfiniteDuration,
                    seekableStart: seekableStart,
                    seekableEnd: seekableEnd,
                    videoWidth: videoWidth,
                    videoHeight: videoHeight
                };
            }

            // W13 Video Fit (fill) — see the stateDetectionJS doc comment.
            // Swift pushes the mode via setVideoFitJS into
            // window.__tufeinVideoFitMode; undefined means 'fit' (historical
            // letterbox, no transform ever written). Scaling only
            // .html5-video-container — not the whole #movie_player — keeps
            // YouTube's own chrome (scrubber, buttons, title) at native size
            // and on screen, while the video raster scales to fill. The
            // container is centred in the player, so a centre transform
            // origin crops symmetrically. In document-level Picture in
            // Picture the system presents the <video> element itself, so the
            // page transform is cleared (and simply reapplies on exit via
            // the next poll); the WKWebView-transplant PiP path keeps its
            // fill because the poll recomputes from the PiP surface size.
            var _fitAppliedElement = null;
            var _fitAppliedScale = 0;
            function clearVideoFitTransform() {
                if (_fitAppliedElement) {
                    try {
                        _fitAppliedElement.style.transform = '';
                        _fitAppliedElement.style.transformOrigin = '';
                    } catch (e) {}
                }
                _fitAppliedElement = null;
                _fitAppliedScale = 0;
            }
            function applyVideoFit(video) {
                try {
                    if (window.__tufeinVideoFitMode !== 'fill'
                        || document.pictureInPictureElement === video) {
                        if (_fitAppliedElement) clearVideoFitTransform();
                        return;
                    }
                    var target = document.querySelector('.html5-video-container');
                    if (!target) {
                        target = (video.parentElement && video.parentElement !== document.body)
                            ? video.parentElement : video;
                    }
                    var vw = video.videoWidth;
                    var vh = video.videoHeight;
                    var sw = window.innerWidth;
                    var sh = window.innerHeight;
                    if (!(vw > 0) || !(vh > 0) || !(sw > 0) || !(sh > 0)) return;
                    var surfaceAspect = sw / sh;
                    var videoAspect = vw / vh;
                    var scale = Math.max(surfaceAspect / videoAspect, videoAspect / surfaceAspect);
                    if (!isFinite(scale) || scale < 1) scale = 1;
                    scale = Math.min(scale, 2);
                    if (target === _fitAppliedElement
                        && Math.abs(scale - _fitAppliedScale) < 0.001) return;
                    if (_fitAppliedElement && _fitAppliedElement !== target) clearVideoFitTransform();
                    target.style.transformOrigin = 'center center';
                    target.style.transform = scale > 1.001 ? 'scale(' + scale + ')' : '';
                    _fitAppliedElement = target;
                    _fitAppliedScale = scale;
                } catch (e) {}
            }
            // Swift entry point (setVideoFitJS): apply a just-pushed mode
            // change immediately instead of waiting for the next poll.
            window.__tufeinApplyVideoFit = function() {
                var v = document.querySelector('video');
                if (v) applyVideoFit(v);
            };

            // Uses the original addEventListener saved by webkitHiderJS before
            // blockVisibilityChangeScript replaced EventTarget.prototype.addEventListener,
            // so this internal handler still receives real visibilitychange events while
            // page listeners remain blocked.
            function addNativeEventListener(target, type, fn, options) {
                try {
                    var nativeAdd = window.__tufeinNativeAddEventListener;
                    if (typeof nativeAdd === 'function') {
                        nativeAdd.call(target, type, fn, options);
                        return;
                    }
                } catch (e) {}
                try { target.addEventListener(type, fn, options); } catch (e) {}
            }

            // W13: rotation / surface resize re-fits immediately instead of
            // waiting for the next poll (which backs off to 1000 ms while
            // paused). Registered via the saved native listener like the
            // visibilitychange handler below.
            addNativeEventListener(window, 'resize', function() {
                var v = document.querySelector('video');
                if (v) applyVideoFit(v);
            }, false);

            // Picture in Picture active-state reporting (JS PiP primary path).
            // enterpictureinpicture / leavepictureinpicture are the standard API events;
            // webkitpresentationmodechanged covers legacy webkitSetPresentationMode.
            // Adapted from Unwatched PlayerWebView+Initscript.swift (pip listeners).
            function reportPiPChange(mode) {
                postMsg({type: 'pipChange', mode: mode});
            }
            document.addEventListener('enterpictureinpicture', function(e) {
                if (e && e.target && e.target.tagName === 'VIDEO') reportPiPChange('enter');
            }, true);
            document.addEventListener('leavepictureinpicture', function(e) {
                if (e && e.target && e.target.tagName === 'VIDEO') reportPiPChange('exit');
            }, true);
            document.addEventListener('webkitpresentationmodechanged', function(event) {
                var video = event && event.target;
                if (!video || !video.webkitPresentationMode) return;
                reportPiPChange(video.webkitPresentationMode === 'picture-in-picture' ? 'enter' : 'exit');
            }, true);
            document.addEventListener('canplay', function(e) {
                if (e && e.target && e.target.tagName === 'VIDEO') {
                    try {
                        e.target.addEventListener('webkitpresentationmodechanged', function(ev) {
                            try { ev.stopPropagation(); } catch (err) {}
                        }, true);
                    } catch (err) {}
                }
            }, { capture: true, once: true, passive: true });

            // Picture in Picture: Swift sets `window.__tufeinPiPHold` while PiP is
            // armed/active; keep blur masking via _inPictureInPicture. Visibility events
            // are neutralized globally by blockVisibilityChangeScript.
            function _inPictureInPicture() {
                if (window.__tufeinPiPHold === true) return true;
                var v = document.querySelector('video');
                return !!(v && (v.webkitPresentationMode === 'picture-in-picture' || document.pictureInPictureElement === v));
            }

            // While the video is in the PiP window, mask the remaining page-lifecycle
            // events in the capture phase so YouTube does not pause playback on
            // backgrounding (visibilitychange/pagehide/freeze are already dropped by
            // blockVisibilityChangeScript). Window capture runs before page listeners.
            ['visibilitychange', 'webkitvisibilitychange', 'pagehide', 'freeze', 'blur'].forEach(function(type) {
                window.addEventListener(type, function(event) {
                    if ((event.target === window || event.target === document) && _inPictureInPicture()) {
                        event.stopImmediatePropagation();
                    }
                }, true);
            });

            // Page Visibility handler — registered through the saved native
            // addEventListener because blockVisibilityChangeScript drops page-level
            // registrations. Always-on masking makes document.hidden always false, so
            // the pageHidden/_wasHidden branch is effectively dead (kept harmless);
            // the visible branch still runs on visibilitychange and performs the
            // paused-video recovery play() when the page becomes visible again.
            // W10: the hidden branch stops the poll timer outright and the
            // visible branch restarts it with an immediate tick. Where the
            // masking above applies (iOS) the hidden branch never runs and
            // document.hidden is always false, so this gate is live only
            // where unmasked (macOS/desktop frames, PiP detached states).
            addNativeEventListener(document, 'visibilitychange', function() {
                if (document.hidden) {
                    _wasHidden = true;
                    stopPollTimer();
                    postMsg({type: 'pageHidden'});
                } else {
                    postMsg({type: 'pageVisible', wasHidden: _wasHidden});
                    // Page just became visible — reset the play-attempt counter so the
                    // poll loop's uncapped play() retries have a fresh budget. The cap
                    // was already removed (the test simulator's cover-present animation
                    // routinely takes >5s to finish), but resetting the counter here
                    // also ensures we don't keep trying to play forever after the page
                    // stabilised in a paused state.
                    _playAttempts = 0;
                    // W7: resume tick posting immediately on return to
                    // visible — the next poll posts even if its payload
                    // still matches the last pre-hide tick.
                    _hasPostedTick = false;
                    var v = document.querySelector('video');
                    if (v && v.paused) {
                        var p = v.play();
                        if (p && p['catch']) { p['catch'](function() {}); }
                    }
                    // W10: restart the poll timer (it may have been
                    // stopped while hidden) at the 250 ms playback
                    // cadence and post an immediate tick — the
                    // _hasPostedTick reset above makes that poll post
                    // even if its payload matches the last pre-hide
                    // tick. That poll re-slows to the paused cadence
                    // if the video is still paused-but-visible.
                    armPollTimer(250);
                    pollVideo();
                }
            }, false);

            // Watch for YouTube's error overlay appearing in the DOM. This fires when
            // the player shows "Error 153 - Video player configuration error" (or similar)
            // instead of loading the video. MutationObserver is used so the check runs
            // asynchronously on DOM changes, not inside the pollVideo hot-path.
            var _errorReported = false;
            function checkErrorOverlay(node) {
                if (_errorReported || node.nodeType !== 1) return;
                var errEl = null;
                if (node.classList && node.classList.contains('ytp-error')) {
                    errEl = node;
                } else if (node.querySelector && node.querySelector('.ytp-error')) {
                    errEl = node.querySelector('.ytp-error');
                } else if (node.closest) {
                    // Content filled into an overlay that was already in the DOM (#158).
                    errEl = node.closest('.ytp-error');
                }
                if (!errEl) return;
                _errorReported = true;
                // Let the overlay finish filling in before reading its text.
                setTimeout(function() {
                    var txt = (errEl.textContent || '').trim();
                    var m = txt.match(/Error\\s+(\\d+)/i);
                    // -2 = sign-in / bot check (#158), handled as signInRequired natively.
                    var code = m ? parseInt(m[1], 10) : (/sign in|not a bot/i.test(txt) ? -2 : 153);
                    postMsg({type: 'error', code: code, text: txt.substring(0, 200)});
                }, 300);
            }
            var _observer = new MutationObserver(function(mutations) {
                for (var i = 0; i < mutations.length; i++) {
                    var added = mutations[i].addedNodes;
                    for (var j = 0; j < added.length; j++) { checkErrorOverlay(added[j]); }
                }
            });
            _observer.observe(document.documentElement, {childList: true, subtree: true});

            function pollVideo() {
                var video = document.querySelector('video');
                if (!video) return;

                // W13: (re)apply/clear the fill transform every poll — cheap
                // no-op when nothing changed (scale + element are cached),
                // and it is what makes aspect/surface changes self-fitting
                // even with no Swift round-trip. Runs before any tick
                // suppression below: suppression gates bridge posts, not
                // page-local layout.
                applyVideoFit(video);

                // video.paused can flicker true→false within a single poll interval right
                // after a resume (confirmed via live device log on the Shorts copy of this
                // poll — see ShortsEmbedJS.swift's stateDetectionJS for the full story).
                // Debounce: only commit to the paused state on the 2nd consecutive poll
                // observing it after a playing state, so a transient blip doesn't get
                // broadcast as a real pause. Already-paused readings (and ended) report
                // immediately.
                var rawPaused = video.paused;
                var s;
                if (video.ended) {
                    s = 0;
                    _pausedCandidate = false;
                } else if (rawPaused) {
                    var wasActivelyPlaying = (_prevState === 1 || _prevState === 3);
                    if (wasActivelyPlaying && !_pausedCandidate) {
                        _pausedCandidate = true;
                        s = _prevState;
                    } else {
                        s = 2;
                    }
                } else {
                    _pausedCandidate = false;
                    s = (video.readyState >= 3) ? 1 : 3;
                }

                var t = video.currentTime || 0;

                if (_prevState === -2) {
                    _prevState = s;
                    var readyMedia = mediaState(video);
                    postMsg({type: 'ready', duration: readyMedia.duration,
                             live: readyMedia.live,
                             seekableStart: readyMedia.seekableStart,
                             seekableEnd: readyMedia.seekableEnd,
                             videoWidth: readyMedia.videoWidth,
                             videoHeight: readyMedia.videoHeight,
                             readyState: video.readyState, buffered: video.buffered.length});
                }

                // Kick off playback if YouTube's own autoplay didn't fire (common in WKWebView).
                // Retry every poll, no cap — when the WKWebView finally becomes visible
                // (cover-present animation completes, app returns from background, etc.)
                // the next play() will succeed. The 20-poll cap that used to be here was
                // removed because the test simulator's cover-present animation can take
                // >5s on the first run, leaving the page hidden long enough to exhaust
                // the old cap and leave the video stuck at t=0 indefinitely.
                if (video.paused && t === 0) {
                    _playAttempts++;
                    video.muted = true;
                    var p = video.play();
                    if (p && p['catch']) { p['catch'](function() {}); }
                }

                // Auto-unmute once playback is CONFIRMED actively progressing. Loading
                // muted (URL's mute=1 + the video.muted=true nudge above) exists solely
                // to satisfy WebKit's autoplay policy — autoplay is only ever guaranteed
                // to fire unmuted after a recent user gesture, so a muted start is the
                // only reliable way to avoid landing on a frozen first frame. Once we can
                // SEE forward progress (t advancing past startup), drop the mute exactly
                // once. Gated by _autoUnmuted so a later user-initiated mute (via
                // YouTube's own controls=1 chrome) is never fought/overridden.
                //
                // Both video.muted AND #movie_player.unMute() are needed: YouTube's
                // player object keeps its own internal mute flag (seeded true from the
                // mute=1 URL param) and periodically re-applies it onto video.muted,
                // undoing a DOM-only override ~250ms later. unMute() updates that
                // internal flag directly.
                if (!_autoUnmuted && !video.paused && t > 0.1 && s === 1) {
                    _autoUnmuted = true;
                    video.muted = false;
                    var ytPlayer = document.getElementById('movie_player');
                    if (ytPlayer && typeof ytPlayer.unMute === 'function') { ytPlayer.unMute(); }
                    postMsg({type: 'autoUnmuted', t: t, muted: video.muted});
                }

                // Track video.muted transitions. When we see false→true AFTER _autoUnmuted
                // and the page was recently hidden, iOS re-muted the video during background.
                // Start the retry cycle to fight it from inside the iframe (correct frame,
                // always has access to movie_player) rather than from a Swift eval.
                if (_prevMuted !== null && video.muted !== _prevMuted) {
                    if (video.muted && _autoUnmuted && _wasHidden) {
                        // iOS re-muted after background — arm the retry loop.
                        _wasHidden = false;
                        _bgRemutePollRetries = 12;
                        postMsg({type: 'bgRemute', t: t, retriesArmed: _bgRemutePollRetries});
                    } else if (video.muted && _autoUnmuted) {
                        // Muted without a preceding background event — treat as user action.
                        postMsg({type: 'userMute', t: t});
                    }
                    postMsg({type: 'muteChange', muted: video.muted, t: t, prevMuted: _prevMuted});
                }
                _prevMuted = video.muted;

                // Self-healing unmute: re-apply every poll tick until the counter runs out.
                // Runs entirely inside the iframe's document so movie_player is always
                // reachable — no embedFrameInfo needed, no cross-origin issues.
                if (_bgRemutePollRetries > 0) {
                    _bgRemutePollRetries--;
                    video.muted = false;
                    var ytp = document.getElementById('movie_player');
                    if (ytp && typeof ytp.unMute === 'function') { ytp.unMute(); }
                    postMsg({type: 'pollUnmuted', t: t, retriesLeft: _bgRemutePollRetries, muted: video.muted});
                }

                // Stuck-buffering watchdog (see _stuckPolls declaration): counts
                // buffering polls without forward progress; a user pause reports
                // state 2, so it never triggers this.
                if (s === 3) {
                    if (t > _lastAdvanceT + 0.05) {
                        _lastAdvanceT = t;
                        // Natural progress re-arms the watchdog — but a seek by
                        // our own jog also moves currentTime without unblocking
                        // playback. Once jogged, keep counting toward the reload
                        // instead of resetting on the seek-induced advance.
                        if (!_stuckJogged) {
                            _stuckPolls = 0;
                            _stuckReloaded = false;
                        } else {
                            _stuckPolls++;
                        }
                    } else {
                        _stuckPolls++;
                    }
                    if (_stuckPolls === 24 && !_stuckJogged) {
                        // ~6s stuck: jog + muted replay to unstall MSE appends.
                        // Re-arm auto-unmute so a successful recovery unmutes
                        // again (it already fired earlier in this session).
                        _stuckJogged = true;
                        _autoUnmuted = false;
                        try {
                            if (isFinite(video.duration) && video.duration > 1) {
                                video.currentTime = Math.min(t + 0.25, video.duration - 0.5);
                            }
                        } catch(e) {}
                        video.muted = true;
                        var pj = video.play();
                        if (pj && pj['catch']) { pj['catch'](function() {}); }
                        postMsg({type: 'stuckBuffering', stage: 'jog', t: t});
                    } else if (_stuckPolls === 48 && !_stuckReloaded) {
                        // ~12s still stuck: one reload restarts the embed (the
                        // page is visible by now, so the config check passes).
                        _stuckReloaded = true;
                        postMsg({type: 'stuckBuffering', stage: 'reload', t: t});
                        try { location.reload(); } catch(e) {}
                    }
                } else {
                    _stuckPolls = 0;
                    _stuckJogged = false;
                    _stuckReloaded = false;
                    _lastAdvanceT = t;
                }

                var tickMedia = mediaState(video);
                // W7 idle suppression, after every side-effect block
                // above (play-retry / auto-unmute / mute / stuck
                // watchdog all still run each poll; W10 may have
                // slowed that poll to 1000 ms while paused, or
                // stopped it entirely while hidden): skip posting only
                // a tick identical to the last posted one while paused
                // (s === 2, debounced), ended, or hidden. A paused
                // video's currentTime cannot move, so suppressing its
                // repeats loses no SponsorBlock position reporting —
                // that only matters while playing, and playing ticks
                // are never suppressed here (advancing t makes them
                // changed; the visibilitychange→visible handler above
                // also resets _hasPostedTick). A state transition,
                // seek-while-paused, late duration or sliding live/DVR
                // window likewise makes the tick changed, so it posts.
                var tickUnchanged = _hasPostedTick
                    && s === _lastPostedTickState
                    && t === _lastPostedTickT
                    && tickMedia.duration === _lastPostedTickDuration
                    && tickMedia.live === _lastPostedTickLive
                    && tickMedia.seekableStart === _lastPostedTickSeekableStart
                    && tickMedia.seekableEnd === _lastPostedTickSeekableEnd
                    && tickMedia.videoWidth === _lastPostedTickVideoWidth
                    && tickMedia.videoHeight === _lastPostedTickVideoHeight;
                var suppressIdleTick = tickUnchanged
                    && (s === 2 || video.ended || document.hidden);
                if (!suppressIdleTick) {
                    postMsg({type: 'tick', t: t, state: s, duration: tickMedia.duration,
                             live: tickMedia.live,
                             seekableStart: tickMedia.seekableStart,
                             seekableEnd: tickMedia.seekableEnd,
                             videoWidth: tickMedia.videoWidth,
                             videoHeight: tickMedia.videoHeight});
                    _hasPostedTick = true;
                    _lastPostedTickState = s;
                    _lastPostedTickT = t;
                    _lastPostedTickDuration = tickMedia.duration;
                    _lastPostedTickLive = tickMedia.live;
                    _lastPostedTickSeekableStart = tickMedia.seekableStart;
                    _lastPostedTickSeekableEnd = tickMedia.seekableEnd;
                    _lastPostedTickVideoWidth = tickMedia.videoWidth;
                    _lastPostedTickVideoHeight = tickMedia.videoHeight;
                }

                if (s !== _prevState) {
                    _prevState = s;
                    postMsg({type: 'stateChange', state: s});
                }

                // W10 adaptive cadence, applied after every post
                // above so a transition's tick/stateChange is never
                // delayed by the re-arm itself, and re-created only
                // on a cadence change: hidden stops the timer
                // outright (the visibilitychange→visible handler
                // restarts it — this also covers a hide observed
                // here before that handler runs); paused-but-visible
                // (s === 2, not ended) re-arms at 1000 ms; everything
                // else — playing, buffering/seeking, ended (keeps
                // the W7 suppression above at 250 ms), pre-ready —
                // re-arms/keeps 250 ms, so play/playing/buffering/
                // seeking return to the playback cadence on the very
                // poll that discovers them. While paused that
                // discovery can lag the actual play/seek/mute by up
                // to the 1000 ms paused interval: this script has no
                // 'seeked' listener to make a seek-while-paused
                // immediate, so its (fingerprint-changed) tick posts
                // ≤1000 ms late, never dropped.
                if (document.hidden) {
                    stopPollTimer();
                } else if (s === 2 && !video.ended) {
                    if (_pollIntervalMs !== 1000) armPollTimer(1000);
                } else if (_pollIntervalMs !== 250) {
                    armPollTimer(250);
                }
            }

            armPollTimer(250);
        })();
        """

    // MARK: - Frame-targeted command scripts

    static func playJS() -> String {
        "(function(){var v=document.querySelector('video');var ifr=document.querySelectorAll('iframe').length;if(v){v.play();}return {found: !!v, iframes: ifr, paused: v ? v.paused : null};})();"
    }

    static func verifyPlayJS() -> String {
        "(function(){var v=document.querySelector('video');if(v&&v.paused){v.play();}return {paused: v?v.paused:null};})();"
    }

    static func pauseJS() -> String {
        "(function(){var v=document.querySelector('video');var ifr=document.querySelectorAll('iframe').length;if(v){v.pause();}return {found: !!v, iframes: ifr, paused: v ? v.paused : null};})();"
    }

    static func seekToJS(_ target: Double) -> String {
        "(function(){var v=document.querySelector('video');var ifr=document.querySelectorAll('iframe').length;if(v){v.currentTime=\(target);}return {found: !!v, iframes: ifr, currentTime: v ? v.currentTime : null};})();"
    }

    static func setPlaybackRateJS(_ rate: Double) -> String {
        "(function(){var v=document.querySelector('video');var ifr=document.querySelectorAll('iframe').length;if(v){v.playbackRate=\(rate);}return {found: !!v, iframes: ifr, playbackRate: v ? v.playbackRate : null};})();"
    }

    static func setVideoVolumeJS(_ clamped: Double) -> String {
        "(function(){var v=document.querySelector('video');if(v){v.volume=\(String(format: "%.3f", clamped));}return {found: !!v, volume: v ? v.volume : null};})();"
    }
}
#endif
