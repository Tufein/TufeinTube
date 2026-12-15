#if os(iOS)
import AVFoundation
import Foundation
import SmartTubeIOSCore
import UIKit
import WebKit
import os

private let tosPiPLog = Logger(subsystem: "com.void.smarttube.app", category: "TOSPlayer")

// MARK: - Picture in Picture (iOS)
//
// The TOS player's <video> lives inside YouTube's cross-origin embed iframe. WebKit
// exposes native PiP for it through `video.webkitSetPresentationMode('picture-in-picture')`.
// That call needs a user gesture; an app-evaluated script (`evaluateJavaScript(_:in:in:)`
// targeting the embed frame) counts as one, which is why every trigger here goes through
// `eval(...)` rather than the page's own code. See docs/adr/0007 — this stays on the
// single WKWebView engine (no AVPlayer handoff).

extension TOSPlayerViewModel {

    /// Called from `TOSPlayerStateStore`'s willResignActive observer. Starts the
    /// system PiP window before the app reaches the background so the video keeps
    /// playing (and stays watchable) while the user switches apps / goes Home.
    func enterPictureInPictureFromAppBackground() {
        guard !isPictureInPictureActive else { return }
        didAutoEnterPictureInPicture = true
        beginPictureInPictureBackgroundTask()
        // PiP needs the playback audio session; loadEmbed() sets it at load time,
        // re-assert in case it was deactivated while the player was idle.
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            tosPiPLog.error("[pip] audioSession failed: \(error.localizedDescription, privacy: .public)")
        }
        tosPiPLog.notice("[pip] app leaving foreground — requesting PiP")
        eval("enterPictureInPicture", Self.enterPictureInPictureJS)
    }

    /// Manual toggle for the player's PiP button.
    func togglePictureInPicture() {
        if isPictureInPictureActive {
            didAutoEnterPictureInPicture = false
            exitPictureInPicture()
            return
        }
        guard isReady else { return }
        tosPiPLog.notice("[pip] PiP button tapped")
        eval("enterPictureInPicture", Self.enterPictureInPictureJS)
    }

    /// Called when the app becomes active again (TOSPlayerStateStore observer).
    /// If PiP was started automatically on the way out, bring the video back inline
    /// into the player — mirrors YouTube returning from PiP when the app reopens.
    func handleAppBecameActiveFromBackground() {
        endPictureInPictureBackgroundTask()
        guard didAutoEnterPictureInPicture else { return }
        didAutoEnterPictureInPicture = false
        tosPiPLog.notice("[pip] app active again — returning video inline")
        exitPictureInPicture()
    }

    /// Explicitly leave PiP and release the background task (stop / cancel / swipe).
    func exitPictureInPictureIfActive() {
        let wasActive = isPictureInPictureActive || didAutoEnterPictureInPicture
        didAutoEnterPictureInPicture = false
        endPictureInPictureBackgroundTask()
        guard wasActive else { return }
        exitPictureInPicture()
    }

    func exitPictureInPicture() {
        eval("exitPictureInPicture", Self.exitPictureInPictureJS)
    }

    /// Called from the `pipChange` bridge message emitted by stateDetectionJS on
    /// `webkitpresentationmodechanged`.
    func handlePictureInPictureModeChange(_ mode: String) {
        isPictureInPictureActive = (mode == "picture-in-picture")
        tosPiPLog.notice("[pip] presentation mode → \(mode, privacy: .public)")
        guard isPictureInPictureActive else { return }
        endPictureInPictureBackgroundTask()
        // If the PiP window came up after the app already reached the background,
        // WebKit has marked the page unseen and would freeze/close the window once
        // the background task ends. Re-inserting the web view into its superview
        // makes WebKit re-check visibility: a page whose video is in PiP counts as
        // seen, so playback (and the PiP window) keeps running.
        if UIApplication.shared.applicationState == .background,
            let superview = webView.superview,
            let index = superview.subviews.firstIndex(of: webView)
        {
            webView.removeFromSuperview()
            superview.insertSubview(webView, at: index)
            // removeFromSuperview drops the host container's edge constraints;
            // re-install them so the web view keeps filling its container.
            if !webView.translatesAutoresizingMaskIntoConstraints {
                NSLayoutConstraint.activate([
                    webView.topAnchor.constraint(equalTo: superview.topAnchor),
                    webView.bottomAnchor.constraint(equalTo: superview.bottomAnchor),
                    webView.leadingAnchor.constraint(equalTo: superview.leadingAnchor),
                    webView.trailingAnchor.constraint(equalTo: superview.trailingAnchor),
                ])
            }
            tosPiPLog.notice("[pip] window came up in background — re-inserted webView")
        }
    }

    // MARK: - Background task

    /// Keeps the app alive for a few hundred milliseconds while WebKit starts the
    /// PiP window after willResignActive. Capped at 10 s in case PiP is declined
    /// and no pipChange message ever arrives.
    func beginPictureInPictureBackgroundTask() {
        if pipBackgroundTask == .invalid {
            pipBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "TOS Picture in Picture") {
                [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.endPictureInPictureBackgroundTask()
                }
            }
        }
        pipBackgroundTaskTimeout?.cancel()
        pipBackgroundTaskTimeout = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            self?.endPictureInPictureBackgroundTask()
        }
    }

    func endPictureInPictureBackgroundTask() {
        pipBackgroundTaskTimeout?.cancel()
        pipBackgroundTaskTimeout = nil
        guard pipBackgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(pipBackgroundTask)
        pipBackgroundTask = .invalid
    }

    // MARK: - Page scripts (run in the YouTube embed iframe via eval)

    /// Clears YouTube's `disablePictureInPicture` opt-out and enters native PiP.
    /// Sets a short `__tufeinPipEntering` window that stateDetectionJS checks so
    /// page-hidden events stay masked while the system PiP window comes up.
    static let enterPictureInPictureJS: String = """
        (function() {
            var v = document.querySelector('video');
            if (!v) return 'no-video';
            if (v.webkitPresentationMode === 'picture-in-picture') return 'already';
            if (v.webkitPresentationMode && v.webkitPresentationMode !== 'inline') return 'presented';
            window.__tufeinPipEntering = true;
            setTimeout(function() { window.__tufeinPipEntering = false; }, 4000);
            if (v.disablePictureInPicture) {
                try { v.disablePictureInPicture = false; } catch (e) {}
            }
            var canWebKit = typeof v.webkitSetPresentationMode === 'function'
                && (typeof v.webkitSupportsPresentationMode !== 'function'
                    || v.webkitSupportsPresentationMode('picture-in-picture'));
            if (canWebKit) {
                try {
                    v.webkitSetPresentationMode('picture-in-picture');
                    return 'entered';
                } catch (e) {
                    window.__tufeinPipEntering = false;
                }
            }
            if (typeof v.requestPictureInPicture === 'function') {
                try {
                    v.requestPictureInPicture()['catch'](function() {
                        window.__tufeinPipEntering = false;
                    });
                    return 'requested';
                } catch (e) {
                    window.__tufeinPipEntering = false;
                }
            }
            window.__tufeinPipEntering = false;
            return 'unsupported';
        })();
        """

    /// Returns an active PiP video to the page (still playing). No-op when the
    /// video is already inline.
    static let exitPictureInPictureJS: String = """
        (function() {
            var v = document.querySelector('video');
            if (!v) return 'no-video';
            if (v.webkitPresentationMode === 'picture-in-picture') {
                try {
                    if (typeof v.webkitSetPresentationMode === 'function') {
                        v.webkitSetPresentationMode('inline');
                        return 'exited';
                    }
                } catch (e) {
                    return 'error';
                }
            }
            if (document.pictureInPictureElement === v && typeof document.exitPictureInPicture === 'function') {
                document.exitPictureInPicture()['catch'](function() {});
                return 'exited';
            }
            return v.webkitPresentationMode || 'inline';
        })();
        """
}
#endif  // os(iOS)
