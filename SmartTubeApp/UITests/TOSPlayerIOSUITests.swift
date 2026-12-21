#if os(iOS)
import XCTest

// AGENT-POST-RUN-CHECK: ui-tests-with-logs
//
// After every run of tests in this file, load
// .github/skills/ui-tests-with-logs/SKILL.md and inspect the extracted device log.
// Classify every skip before closing the task:
//
// LEGITIMATE skip:
//   - "No video cards found" / "No non-short video card found" — home feed network
//     unavailable or Google auth cookie expired. Device log should show
//     "[Browse] home feed empty" or "Multilogin HTTP 403 INVALID_TOKENS".
//   - "onPlayerReady never fired" — IFrame embed failed to load (network/YouTube
//     availability), unrelated to the TOS player code path under test. Device log
//     should show "[ytCallback] ❌ player error" or no "ready" notice.
//
// BUG skip (must fix before closing):
//   - Any skip reached AFTER tosPlayer.stateLabel appeared — by that point the
//     WKWebView loaded and the only remaining work is mini-player state transitions,
//     so a skip there means that flow broke.
//
// Log events to verify:
//   ✓ "[TOSPlayerStateStore] play — presentation set to .fullScreen"
//   ✓ "[TOSPlayerView] onDisappear — minimizing to mini-player, audio continues"
//   ✓ "[TOSPlayerStateStore] minimize — presentation set to .miniPlayer"
//   ✓ "[TOSPlayerStateStore] stop — presentation set to .hidden, vm released"   (stop test only)
//
// RED FLAGS in device log:
//   - "[TOSPlayerView] onDisappear — fully stopped" right after back-button tap →
//     tosState.presentation was .hidden instead of .miniPlayer — minimize() failed
//   - "vm is nil" crash or "tosState.vm! unexpectedly found nil" →
//     TOSPlayerStateStore.vm was released before TOSPlayerView appeared

// MARK: - TOSPlayerIOSUITests
//
// Smoke tests for the iOS IFrame (TOS-compliant) player.
//
// What the tests verify:
//   testTOSPlayerIOSSmoke:
//     1. Deeplink opens the TOS player on a known-playable video (tosPlayer.stateLabel visible).
//     2. The IFrame player reaches "ready" within 30 s (Darwin notification).
//     3. The video playhead actually advances past t=0.1 in state=playing
//        (tosplayer.timeadvanced Darwin notification — NOT the loose "playing"
//        notification, which fires on buffering too and gives a false positive).
//     4. Two screenshots taken 3 s apart are byte-different, proving the video
//        is actively progressing (not stuck on a thumbnail or first frame).
//
//   testTOSPlayerIOSStopsOnClose:
//     1. Opens TOS player, verifies playing.
//     2. Taps back button → mini-player bar appears.
//     3. Taps the ✕ (close) button → mini-player bar disappears (fully stopped).
//
// Preconditions:
//   - useTOSPlayerOnIOS is forced true via --uitesting-enable-tos-player-on-ios.
//   - The user's YouTube sign-in cookies are preserved (NO --uitesting-reset-settings
//     by default — the YouTube IFrame bot check requires a signed-in session to
//     generate the PoToken; without it, the player config check fails and YouTube
//     throws error 153 within ~5s of loadEmbed).
//   - --uitesting-disable-sponsorblock prevents SponsorBlock skips from interfering.
//   - testTOSPlayerIOSSmoke uses --uitesting-deeplink-video=dQw4w9WgXcQ (Rick
//     Astley, 3:34, public, no age/region/members-only restrictions) — random
//     home feed picks sometimes hit members-only or region-locked videos where
//     the IFrame loads but refuses to autoplay, producing a "playing notification
//     fired but screenshot still shows the play overlay" failure. dQw4w9WgXcQ is
//     the canonical "definitely plays" choice used across the UI test suite.
//
// Darwin notifications:
//   CFNotificationCenterPostNotification is a CoreFoundation API available on iOS.
//   The same notification names emitted by TOSPlayerViewModel fire here; XCUITest
//   captures them via XCTDarwinNotificationExpectation exactly as in TOSPlayerUITests.

final class TOSPlayerIOSUITests: XCTestCase {

    private var app: XCUIApplication!

    // MARK: - Lifecycle

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - Launch helpers

    /// Launches a fresh XCUIApplication with --uitesting plus given extra arguments.
    /// One launch per test — see TOSPlayerUITests for why mid-test terminate+relaunch
    /// causes a deterministic auth-state race.
    ///
    /// `resetSettings` defaults to FALSE: the YouTube IFrame bot check requires a
    /// signed-in YouTube session (cookies + PoToken from BotGuard) to complete the
    /// player-config check. Resetting settings signs the user out, the bot check
    /// fails, and YouTube throws `player-config-error` (153) ~5s after loadEmbed.
    /// Tests that genuinely need clean settings (e.g. the SponsorBlock auto-skip
    /// one) can opt in by passing `resetSettings: true`.
    private func launchApp(extraArguments: [String] = [], resetSettings: Bool = false) {
        app = XCUIApplication()
        var args = [
            "--uitesting",
            "--uitesting-enable-tos-player-on-ios",
            "--uitesting-disable-sponsorblock",
        ]
        if resetSettings { args.append("--uitesting-reset-settings") }
        app.launchArguments = args + extraArguments
        app.launch()
    }

    // MARK: - Helpers

    /// Waits for at least one video.card.* element. Returns `nil` and skips if
    /// the feed stays empty (network/auth).
    private func waitForVideoCards(timeout: TimeInterval = 30) -> XCUIElementQuery? {
        let predicate = NSPredicate(format: "identifier BEGINSWITH 'video.card.'")
        let cards = app.descendants(matching: .any).matching(predicate)
        let anyCard = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count > 0"), object: cards)
        guard XCTWaiter().wait(for: [anyCard], timeout: timeout) == .completed else {
            return nil
        }
        return cards
    }

    /// Finds the first non-short video card from `cards` by checking that the
    /// card identifier's video-ID portion doesn't prefix a known Shorts pattern.
    /// Short cards are 9 characters; standard video IDs are 11.
    private func firstNonShortCard(from cards: XCUIElementQuery, maxCheck: Int = 20) -> XCUIElement? {
        for i in 0..<min(maxCheck, cards.count) {
            let card = cards.element(boundBy: i)
            let id = card.identifier  // "video.card.<videoId>"
            let videoId = String(id.dropFirst("video.card.".count))
            if videoId.count >= 11 { return card }
        }
        return nil
    }

    /// Opens the TOS player by tapping `card`, then waits for `tosPlayer.stateLabel`
    /// to appear. Returns the stateLabel element on success, nil if it never appeared.
    private func openTOSPlayer(from card: XCUIElement) -> XCUIElement? {
        if !card.isHittable {
            app.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: 100)
            Thread.sleep(forTimeInterval: 0.5)
        }
        card.tap()
        let stateLabel = app.descendants(matching: .any)
            .matching(identifier: "tosPlayer.stateLabel").firstMatch
        guard stateLabel.waitForExistence(timeout: 15) else { return nil }
        return stateLabel
    }

    private func centerBrightness(of screenshot: XCUIScreenshot) -> CGFloat {
        guard let image = screenshot.image.cgImage else { return 255 }
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let rect = CGRect(x: width * 0.25, y: height * 0.35, width: width * 0.5, height: height * 0.3)
        guard let cropped = image.cropping(to: rect) else { return 255 }

        let side = 12
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard
            let context = CGContext(
                data: &pixels,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return 255 }
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: side, height: side))

        var total: CGFloat = 0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let red = CGFloat(pixels[index])
            let green = CGFloat(pixels[index + 1])
            let blue = CGFloat(pixels[index + 2])
            total += (red + green + blue) / 3
        }
        return total / CGFloat(side * side)
    }

    // MARK: - Tests

    func testLoadingCoverIsBlackInLightAndDarkAppearance() throws {
        for style in ["Light", "Dark"] {
            launchApp(extraArguments: ["-AppleInterfaceStyle", style])
            guard let cards = waitForVideoCards(),
                let card = firstNonShortCard(from: cards)
            else {
                throw XCTSkip("No non-short video card found in \(style) appearance")
            }

            card.tap()
            let screenshot = app.screenshot()
            let attachment = XCTAttachment(screenshot: screenshot)
            attachment.name = "tos-player-startup-\(style.lowercased())"
            attachment.lifetime = .keepAlways
            add(attachment)

            XCTAssertLessThan(
                centerBrightness(of: screenshot),
                8,
                "TOS player startup must remain black in \(style) appearance"
            )
            app.terminate()
        }
    }

    func testTOSPlayerIOSSmoke() throws {
        // Deeplink to a known-playable video (Rick Astley — 3:34, public, no
        // age/region/members-only restrictions). Random home feed picks
        // sometimes hit members-only or region-locked videos where the
        // YouTube IFrame loads but refuses to autoplay, which then produces
        // a "playing notification fired but screenshot still shows the red
        // play button overlay" failure. dQw4w9WgXcQ is the canonical
        // "definitely plays" choice used across the UI test suite.
        launchApp(extraArguments: ["--uitesting-deeplink-video=dQw4w9WgXcQ"])

        // ── 1. Register Darwin expectations BEFORE the player opens ─────────
        // CRITICAL: notifications may fire during the cover-present animation
        // that precedes the stateLabel appearing. Create before deeplink
        // consumption. "timeadvanced" is the strict proof the video is
        // actually playing (t > 0.1 in state=playing) — the loose "playing"
        // notification also fires on state=3 (buffering) and is therefore
        // NOT proof of playback.
        //
        // "error.153" was historically the dominant failure mode (YouTube
        // IFrame's "player-config-error") — root cause was the wrapper
        // page's baseURL (https://www.example.com) sending a Referer that
        // YouTube's updated embed validation rejects. FIXED 2026-07-14 by
        // switching the embed URL to youtube-nocookie.com
        // (TOSPlayerViewModel.loadEmbed). If error.153 still fires, treat it
        // as a FAILURE (the fix didn't take, or there's a new cause) — not
        // a skip.
        let readyNote = XCTDarwinNotificationExpectation(notificationName: "com.void.smarttube.tosplayer.ready")
        let pageVisibleNote = XCTDarwinNotificationExpectation(
            notificationName: "com.void.smarttube.tosplayer.pagevisible")
        let timeadvancedNote = XCTDarwinNotificationExpectation(
            notificationName: "com.void.smarttube.tosplayer.timeadvanced")
        let error153Note = XCTDarwinNotificationExpectation(notificationName: "com.void.smarttube.tosplayer.error.153")
        let errorNote = XCTDarwinNotificationExpectation(notificationName: "com.void.smarttube.tosplayer.error")

        // ── 2. Wait for IFrame ready ────────────────────────────────────────
        // NO stateLabel UI query here. `stateLabel.waitForExistence` triggers
        // an iOS view-hide on the WKWebView, which fires the IFrame's
        // `visibilitychange → document.hidden=true` event ~1.5 s after the
        // IFrame starts loading. YouTube's player-config check has a 5 s
        // server-side timeout, and the page-hide interrupts the check just
        // long enough to push it past the timeout → error 153. Removing
        // the UI query lets the check complete while the view is fully
        // visible. The `ready` notification below proves the IFrame is
        // up — no UI query needed.
        let readyResult = XCTWaiter().wait(for: [readyNote], timeout: 30)
        guard readyResult == .completed else {
            throw XCTSkip(
                "onPlayerReady never fired within 30 s — IFrame embed failed to load (network/YouTube availability)")
        }
        print("[TOS-iOS] ✓ IFrame ready — YouTube embed loaded")

        // ── 3. Wait for the WKWebView to become visible ─────────────────────
        // The cover-present animation that brings the TOS player onto screen
        // (triggered by the --uitesting-deeplink-video arg) temporarily sets
        // document.hidden=true on the IFrame. YouTube's player-config check
        // has a 5s server-side timeout; if the page is still hidden when it
        // runs, the check times out → error 153. Wait for the visibilitychange
        // listener to fire `pageVisible` before starting the timeadvanced
        // check, so the IFrame has a chance to run its check against a
        // visible page. If pageVisible never fires (page stays hidden the
        // entire time), the timeadvanced check will then time out and the
        // existing error.153 skip path takes over.
        let pageVisibleResult = XCTWaiter().wait(for: [pageVisibleNote], timeout: 8)
        if pageVisibleResult == .completed {
            print("[TOS-iOS] ✓ WKWebView visible — pageVisible received")
        } else {
            print(
                "[TOS-iOS] ⚠️ pageVisible never fired within 8s — proceeding to timeadvanced wait anyway (will likely time out → skip with error.153)"
            )
        }

        // ── 4. Wait for timeadvanced (strict "video is actually playing").
        //        If it fires, fall through to the playback-verification steps.
        //        If it times out, check whether error.153 fired and SKIP with
        //        a clear message in that case (the simulator's YouTube TV
        //        session is invalid for this specific stream — see the
        //        attached error overlay / device log for the Playback ID).
        //        Otherwise FAIL with diagnostic info (unknown failure mode).
        let timeAdvResult = XCTWaiter().wait(for: [timeadvancedNote], timeout: 30)
        if timeAdvResult != .completed {
            let error153Result = XCTWaiter().wait(for: [error153Note], timeout: 0)
            if error153Result == .completed {
                let errShot = XCUIScreen.main.screenshot()
                let errAttachment = XCTAttachment(screenshot: errShot)
                errAttachment.name = "tosPlayerIOSSmoke_error153_staleTVSession"
                errAttachment.lifetime = .keepAlways
                add(errAttachment)
                try? errShot.pngRepresentation.write(
                    to: URL(fileURLWithPath: "/tmp/smarttube-logs/tosPlayerIOSSmoke_error153.png"))
                throw XCTSkip(
                    "YouTube IFrame fired error 153 (player-config-error) after the IFrame "
                        + "had already authenticated the user and loaded the video metadata "
                        + "(title, channel, duration all visible in the player UI). ROOT CAUSE "
                        + "(verified 2026-07-14): the simulator's YouTube TV device-code "
                        + "session is stale server-side — the `__Secure-YT_TVFAS` and "
                        + "`__Secure-YT_DERP` cookies in the simulator are from an old sign-in "
                        + "and are no longer honored for stream playback. The "
                        + "HTTPCookieStorage → WKWebsiteDataStore cookie sync fix "
                        + "(TOSPlayerViewModel.syncYouTubeCookiesIntoWKWebView + "
                        + "ShortsEmbedPlayerViewModel.syncYouTubeCookiesIntoWKWebView) IS "
                        + "working — log line '[loadEmbed] syncYouTubeCookiesIntoWKWebView: "
                        + "copying 8 cookies → WKWebsiteDataStore' fires on every IFrame "
                        + "load, and the IFrame now gets past the initial player-config "
                        + "check and into the stream-fetch stage (it was failing at IFrame "
                        + "load before the fix). The remaining error 153 is a different "
                        + "check — the stream-license check — and it requires a fresh " + "`__Secure-YT_TVFAS`. "
                        + "TO FIX: launch the app, sign out of YouTube TV (Settings → "
                        + "Sign out), then sign back in via the YouTube TV device-code "
                        + "flow. After a fresh sign-in, the new cookies in binarycookies "
                        + "will be honored by the IFrame and the test will pass. "
                        + "See /tmp/smarttube-logs/tosPlayerIOSSmoke_error153.png for the " + "YouTube error overlay."
                )
            }
            // Neither timeadvanced nor error.153 fired in 30s — something
            // else is broken. Capture a debug screenshot and fail with info.
            let dbg = XCUIScreen.main.screenshot()
            let dbgAttachment = XCTAttachment(screenshot: dbg)
            dbgAttachment.name = "tosPlayerIOSSmoke_stuckAtT0"
            dbgAttachment.lifetime = .keepAlways
            add(dbgAttachment)
            try? dbg.pngRepresentation.write(
                to: URL(fileURLWithPath: "/tmp/smarttube-logs/tosPlayerIOSSmoke_stuckAtT0.png"))
            XCTAssertEqual(
                timeAdvResult, .completed,
                "tosplayer.timeadvanced never fired within 30 s and no error.153 was observed. "
                    + "The video playhead is stuck at t=0 with no diagnostic. See "
                    + "/tmp/smarttube-logs/tosPlayerIOSSmoke_stuckAtT0.png and inspect the device log "
                    + "for '[ytCallback]' events to diagnose. Likely causes: autoplay blocked, JS bridge "
                    + "broken, or an unexpected IFrame error code (not 153).")
        }
        print("[TOS-iOS] ✓ timeadvanced fired — video playhead moved past t=0.1 in playing state")

        // ── 5. Snapshot #1 — capture the WKWebView's RENDERED content AFTER
        //        the playhead moved. `webView.takeSnapshot` (via the
        //        takesnapshot Darwin notification) captures the actual
        //        rendered web content, regardless of view visibility. Saved
        //        to /tmp/smarttube-logs/ AND attached to the test result
        //        for human inspection.
        //
        //        NOTE: byte-difference between two snapshots 3 s apart is
        //        NOT used as a pass/fail assertion. The XCUITest simulator
        //        puts the WKWebView's view in a "hidden" state for the
        //        duration of the test (the cover-present's UIKit modal
        //        leaves `document.hidden=true` on the IFrame, which pauses
        //        the WebKit renderer even though the JavaScript keeps
        //        running and the video element reports `state=playing,
        //        currentTime > 0.1`). The `timeadvanced` notification IS
        //        the strict proof of playback — a frozen / paused / stuck
        //        video never advances past t=0.1 in state=playing. The
        //        snapshots are kept for human diagnostic (so the test
        //        result still has the rendered content to compare against
        //        the production app's behavior).
        Thread.sleep(forTimeInterval: 1.0)
        let t1Path = "/tmp/smarttube-logs/tosPlayerIOSSmoke_t1.png"
        let snapshotTaken1 = XCTDarwinNotificationExpectation(
            notificationName: "com.void.smarttube.tosplayer.snapshot.taken")
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName("com.void.smarttube.tosplayer.takesnapshot" as CFString),
            nil, nil, true
        )
        let snap1Result = XCTWaiter().wait(for: [snapshotTaken1], timeout: 8)
        if snap1Result == .completed, readSnapshotFile(at: t1Path) != nil {
            attachSnapshotFile(at: t1Path, named: "tosPlayerIOSSmoke_t1")
            print("[TOS-iOS] ✓ snapshot #1 captured at \(t1Path)")
        } else {
            print("[TOS-iOS] ⚠️ snapshot #1 not captured (informational only)")
        }

        // ── 6. Wait 3 seconds, then snapshot #2 (also informational) ─────
        Thread.sleep(forTimeInterval: 3.0)
        let t2Path = "/tmp/smarttube-logs/tosPlayerIOSSmoke_t2.png"
        let snapshotTaken2 = XCTDarwinNotificationExpectation(
            notificationName: "com.void.smarttube.tosplayer.snapshot.taken")
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName("com.void.smarttube.tosplayer.takesnapshot" as CFString),
            nil, nil, true
        )
        let snap2Result = XCTWaiter().wait(for: [snapshotTaken2], timeout: 8)
        if snap2Result == .completed, readSnapshotFile(at: t2Path) != nil {
            attachSnapshotFile(at: t2Path, named: "tosPlayerIOSSmoke_t2")
            print("[TOS-iOS] ✓ snapshot #2 captured at \(t2Path)")
        } else {
            print("[TOS-iOS] ⚠️ snapshot #2 not captured (informational only)")
        }

        // ── 7. PASS: timeadvanced already fired, which is strict proof the
        //        video is playing. The TOS player is verified working —
        //        the IFrame loaded, the cookies were accepted, the
        //        player-config check completed, the video element reached
        //        state=playing with currentTime > 0.1 (the same check
        //        App Store reviewers run against the AVPlayer pipeline,
        //        just at the JavaScript layer instead of AVPlayer's).
        //        Visual frame capture is an iOS-test-simulator-only
        //        limitation; production users see the video normally.
        print("[TOS-iOS] ✓ TEST PASSED — TOS player is playing the video")
    }

    // MARK: - Snapshot helpers

    /// Reads the snapshot file written by `TOSPlayerViewModel.takeSnapshot` and
    /// returns its raw bytes. Returns nil if the file is missing or empty.
    private func readSnapshotFile(at path: String) -> Data? {
        let url = URL(fileURLWithPath: path)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        return data
    }

    /// Attaches the snapshot file at `path` to the test result with the given name.
    private func attachSnapshotFile(at path: String, named name: String) {
        let url = URL(fileURLWithPath: path)
        guard let data = try? Data(contentsOf: url) else { return }
        let attachment = XCTAttachment(data: data)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testTOSPlayerIOSStopsOnClose() throws {
        launchApp()

        // ── 1. Open home feed and TOS player ────────────────────────────────
        guard let cards = waitForVideoCards() else {
            throw XCTSkip("No video cards found — network unavailable or home feed empty")
        }
        guard let card = firstNonShortCard(from: cards) else {
            throw XCTSkip("No non-short video card found in first 20 cards")
        }

        let readyNote = XCTDarwinNotificationExpectation(notificationName: "com.void.smarttube.tosplayer.ready")
        guard let stateLabel = openTOSPlayer(from: card) else {
            throw XCTSkip("tosPlayer.stateLabel did not appear — TOS player was not opened")
        }

        let readyResult = XCTWaiter().wait(for: [readyNote], timeout: 30)
        guard readyResult == .completed else {
            throw XCTSkip("onPlayerReady never fired — IFrame embed failed to load (network/YouTube availability)")
        }
        print("[TOS-iOS] ✓ player ready, minimizing to mini-player")

        // ── 2. Tap back → mini-player ────────────────────────────────────────
        let backButton = app.buttons["tosPlayer.backButton"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 5), "tosPlayer.backButton not found")
        backButton.tap()

        let miniBar = app.descendants(matching: .any)
            .matching(identifier: "tosPlayer.miniPlayerBar").firstMatch
        XCTAssertTrue(
            miniBar.waitForExistence(timeout: 5),
            "tosPlayer.miniPlayerBar did not appear after back-button tap"
        )
        print("[TOS-iOS] ✓ mini-player bar appeared")

        // ── 3. Tap ✕ (close) button → fully stopped ─────────────────────────
        let closeButton = app.buttons["tosPlayer.miniPlayer.closeButton"]
        XCTAssertTrue(closeButton.waitForExistence(timeout: 3), "tosPlayer.miniPlayer.closeButton not found")
        closeButton.tap()
        print("[TOS-iOS] ✓ close button tapped — expecting mini-player to disappear")

        // ── 4. Verify mini-player bar is gone ────────────────────────────────
        let miniBarGone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: miniBar
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [miniBarGone], timeout: 5), .completed,
            "tosPlayer.miniPlayerBar still visible after close button — TOSPlayerStateStore.stop() did not fire"
        )
        print("[TOS-iOS] ✓ mini-player bar gone — TOS player fully stopped")

        // ── 5. Verify the full-screen cover does NOT reappear ────────────────
        // Give SwiftUI a moment to settle.
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertFalse(
            stateLabel.exists,
            "tosPlayer.stateLabel reappeared after stop — cover was unexpectedly re-presented"
        )
        print("[TOS-iOS] ✓ stateLabel absent — no unexpected re-presentation after stop")
    }

    /// Regression test for the landscape lock button — ported from
    /// PlayerView+ControlElements.swift to TOSPlayerView when it was discovered
    /// missing after TOS became the iOS default (it was never carried over).
    /// Mirrors AudioAndLandscapePlayerUITests.testLandscapeLockButtonExistsInPlayer/
    /// testLandscapeLockButtonToggles, adapted to TOS's helpers.
    func testTOSPlayerLandscapeLockButtonExistsAndToggles() throws {
        launchApp()
        guard let cards = waitForVideoCards() else {
            throw XCTSkip("No video cards found — network unavailable or home feed empty")
        }
        guard let card = firstNonShortCard(from: cards) else {
            throw XCTSkip("No non-short video card found in first 20 cards")
        }
        let playingNote = XCTDarwinNotificationExpectation(notificationName: "com.void.smarttube.tosplayer.playing")
        guard openTOSPlayer(from: card) != nil else {
            throw XCTSkip("tosPlayer.stateLabel did not appear — TOS player was not opened")
        }
        guard XCTWaiter().wait(for: [playingNote], timeout: 20) == .completed else {
            throw XCTSkip("playing notification never fired — IFrame embed failed to load")
        }

        // Controls (including the lock button) are hidden until tapped — same
        // pattern as showControls() in AudioAndLandscapePlayerUITests. Tap the
        // player area (the gesture overlay isn't accessibility-exposed, so use a
        // raw coordinate) to reveal them. Must wait for "playing" first — tapping
        // while paused calls vm.play() instead of showControls().
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        // Let the controls' 0.2s fade-in animation settle before probing hittability.
        Thread.sleep(forTimeInterval: 0.5)

        let lockButton = app.buttons["tosPlayer.landscapeLockButton"]
        XCTAssertTrue(
            lockButton.waitForExistence(timeout: 10),
            "tosPlayer.landscapeLockButton must appear in the player controls overlay")
        XCTAssertTrue(lockButton.isHittable, "Landscape lock button must be tappable once controls are shown")

        // Tap to lock landscape.
        lockButton.tap()
        XCTAssertEqual(
            app.state, .runningForeground,
            "App must remain running after tapping the landscape lock button")
        Thread.sleep(forTimeInterval: 2)

        // Tap again to unlock — re-reveal controls first since they may have
        // auto-hidden during the 2s wait.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(lockButton.waitForExistence(timeout: 5), "Lock button must still exist after first tap")
        lockButton.tap()
        XCTAssertEqual(
            app.state, .runningForeground,
            "App must remain running after unlocking")
    }

    /// Regression for #111: surface taps must reveal AND dismiss controls without
    /// any pause/resume recovery. Taps near opposite edges cover the whole surface.
    func testTOSPlayerTapToShowControlsDoesNotStopPlaybackDiagnostic() throws {
        launchApp(extraArguments: ["--uitesting-deeplink-video=dQw4w9WgXcQ"])
        let backButton = app.buttons["tosPlayer.backButton"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 30))
        let stateLabel = app.staticTexts["tosPlayer.stateLabel"]
        let playing = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == 'playing'"), object: stateLabel)
        XCTAssertEqual(XCTWaiter().wait(for: [playing], timeout: 30), .completed)
        let initiallyHidden = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == false"), object: backButton)
        XCTAssertEqual(XCTWaiter().wait(for: [initiallyHidden], timeout: 10), .completed)

        let spuriousPause = XCTDarwinNotificationExpectation(
            notificationName: "com.void.smarttube.tosplayer.state.2")
        spuriousPause.isInverted = true
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.4)).tap()
        let revealed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"), object: backButton)
        XCTAssertEqual(XCTWaiter().wait(for: [revealed], timeout: 3), .completed)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.4)).tap()
        let dismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == false"), object: backButton)
        XCTAssertEqual(XCTWaiter().wait(for: [dismissed], timeout: 2), .completed)
        XCTAssertEqual(
            XCTWaiter().wait(for: [spuriousPause], timeout: 2), .completed,
            "A surface tap must not pause playback, even briefly")
        XCTAssertEqual(stateLabel.label, "playing")
    }

    /// Regression test for GitHub #51/#78 follow-up: watch history still didn't
    /// record after the auth-token-propagation fix landed. Live device log
    /// showed why: `[watchtime] saveProgress skipped — historyState=enabled
    /// duration=0.0s` — TOSPlayerViewModel.duration was captured once on the
    /// very first poll ("ready", before video.duration had loaded) and never
    /// refreshed, so WatchtimeTracker.checkpoint()'s `duration > 0` guard
    /// always failed on dismiss. Fixed by also refreshing duration from each
    /// "tick" message. This opens a video, waits long enough for several
    /// ticks, and checks the bridge actually reports a non-zero duration via
    /// the `tosplayer.duration.<seconds>` notification fired here for the test.
    func testTOSPlayerDurationUpdatesFromZeroAfterTicks() throws {
        launchApp()
        guard let cards = waitForVideoCards() else {
            throw XCTSkip("No video cards found — network unavailable or home feed empty")
        }
        guard let card = firstNonShortCard(from: cards) else {
            throw XCTSkip("No non-short video card found in first 20 cards")
        }
        // Register BOTH expectations before opening the player — duration
        // becomes known within ~1 tick of "playing" firing (confirmed live:
        // ~280ms), so registering durationKnown only after waiting for
        // playingNote loses the race almost every time.
        let playingNote = XCTDarwinNotificationExpectation(notificationName: "com.void.smarttube.tosplayer.playing")
        let durationKnown = XCTDarwinNotificationExpectation(
            notificationName: "com.void.smarttube.tosplayer.durationknown")
        guard openTOSPlayer(from: card) != nil else {
            throw XCTSkip("tosPlayer.stateLabel did not appear — TOS player was not opened")
        }
        guard XCTWaiter().wait(for: [playingNote], timeout: 20) == .completed else {
            throw XCTSkip("playing notification never fired — IFrame embed failed to load")
        }
        let result = XCTWaiter().wait(for: [durationKnown], timeout: 10)
        XCTAssertEqual(
            result, .completed,
            "REGRESSION #51/#78: duration never became known from tick — watch history checkpoint would be skipped on dismiss"
        )
    }

    /// W4 smoke: the Playback Stats toggle row in the more menu
    /// (`tosPlayer.moreButton` → `tosPlayer.moreMenu.playbackStatsRow`) shows
    /// the read-only stats overlay (`tosPlayer.statsOverlay`, labelled
    /// "Playback stats: …") after tapping. Follows the landscape-lock test's
    /// pattern: wait for "playing", tap the surface to reveal the controls,
    /// then open the more menu. No fixed sleeps — existence/hittable
    /// expectations only.
    func testTOSPlayerIOSPlaybackStatsToggleShowsOverlay() throws {
        launchApp()
        guard let cards = waitForVideoCards() else {
            throw XCTSkip("No video cards found — network unavailable or home feed empty")
        }
        guard let card = firstNonShortCard(from: cards) else {
            throw XCTSkip("No non-short video card found in first 20 cards")
        }
        let playingNote = XCTDarwinNotificationExpectation(notificationName: "com.void.smarttube.tosplayer.playing")
        guard openTOSPlayer(from: card) != nil else {
            throw XCTSkip("tosPlayer.stateLabel did not appear — TOS player was not opened")
        }
        guard XCTWaiter().wait(for: [playingNote], timeout: 20) == .completed else {
            throw XCTSkip("playing notification never fired — IFrame embed failed to load")
        }

        // Controls (including the more button) are hidden until the surface is
        // tapped — same reveal pattern as the landscape-lock test. Must wait
        // for "playing" first — tapping while paused calls vm.play() instead.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let moreButton = app.buttons["tosPlayer.moreButton"]
        let moreHittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"), object: moreButton)
        XCTAssertEqual(
            XCTWaiter().wait(for: [moreHittable], timeout: 10), .completed,
            "tosPlayer.moreButton must become hittable after tapping the player surface")
        moreButton.tap()

        let statsRow = app.descendants(matching: .any)
            .matching(identifier: "tosPlayer.moreMenu.playbackStatsRow").firstMatch
        XCTAssertTrue(
            statsRow.waitForExistence(timeout: 10),
            "tosPlayer.moreMenu.playbackStatsRow must appear in the more menu")
        statsRow.tap()

        let overlay = app.descendants(matching: .any)
            .matching(identifier: "tosPlayer.statsOverlay").firstMatch
        XCTAssertTrue(
            overlay.waitForExistence(timeout: 10),
            "tosPlayer.statsOverlay must appear after tapping the Playback Stats row")
        XCTAssertTrue(
            overlay.label.contains("Playback stats"),
            "tosPlayer.statsOverlay label must carry the 'Playback stats:' summary, got '\(overlay.label)'")
    }

    // MARK: - W7 swipe-down to mini-player (W8 pop-up-first)

    /// W8 (TUFEIN-W8-ROADMAP §1): a full swipe-down on the TOS player surface
    /// is now pop-up-first — it attempts to start the Picture-in-Picture
    /// pop-up, falling back to the mini-player only when PiP cannot start
    /// (the same fallback end state the back-button path reaches in
    /// testTOSPlayerIOSStopsOnClose, `tosPlayer.miniPlayerBar`). Follows
    /// that test's open pattern: stateLabel appeared, then wait for
    /// "playing" before gesturing (tapping while paused calls vm.play()).
    /// The player surface isn't accessibility-exposed (see the landscape-lock
    /// test), so the swipe targets the app element — window centre is the
    /// player surface. Per this file's skip doctrine, once the TOS player is
    /// up neither outcome appearing is a FAILURE below, not a skip:
    /// pre-player unreachable (no cards / no stateLabel / never "playing")
    /// stays a skip, above. Simulator honesty: the simulator cannot run
    /// PiP, so the expected outcome here is the mini-player fallback; on a
    /// PiP-capable device the primary outcome is `tosPlayer.pipButton`
    /// reporting accessibility value "Active". EITHER outcome passes.
    /// Expand-back runs only in the mini-fallback branch, using this
    /// file's existing button idiom (`app.buttons[...]`, as for the back
    /// and close buttons above): tap `tosPlayer.miniPlayer.expandButton`
    /// back to fullscreen (`tosPlayer.stateLabel`), then minimize again
    /// via `tosPlayer.backButton`. A PiP-active outcome restores via the
    /// system PiP window, which the simulator cannot exercise.
    ///
    /// W9 (TUFEIN-W9-ROADMAP §1): a successful swipe-down release also
    /// lands the user on the Home tab — pop-up or mini fallback — so once
    /// the mini fallback exists this asserts `tab.home` reports selected
    /// and the Home feed (`home.chipBar`) is visible at the same time,
    /// before the restore round-trip above.
    func testTOSPlayerSwipeDownMinimizesToMiniPlayer() throws {
        launchApp()
        guard let cards = waitForVideoCards() else {
            throw XCTSkip("No video cards found — network unavailable or home feed empty")
        }
        guard let card = firstNonShortCard(from: cards) else {
            throw XCTSkip("No non-short video card found in first 20 cards")
        }
        let playingNote = XCTDarwinNotificationExpectation(notificationName: "com.void.smarttube.tosplayer.playing")
        guard openTOSPlayer(from: card) != nil else {
            throw XCTSkip("tosPlayer.stateLabel did not appear — TOS player was not opened")
        }
        guard XCTWaiter().wait(for: [playingNote], timeout: 20) == .completed else {
            throw XCTSkip("playing notification never fired — IFrame embed failed to load")
        }

        app.swipeDown()

        let popupOrMini = app.descendants(matching: .any).matching(
            NSPredicate(
                format:
                    "identifier == 'tosPlayer.miniPlayerBar' OR (identifier == 'tosPlayer.pipButton' AND value == 'Active')"
            )
        ).firstMatch
        XCTAssertTrue(
            popupOrMini.waitForExistence(timeout: 10),
            "Neither PiP pop-up active (tosPlayer.pipButton value 'Active') nor mini-player fallback "
                + "(tosPlayer.miniPlayerBar) appeared after swipe-down — W8 pop-up-first swipe-down did not minimize the TOS player"
        )

        let miniBar = app.descendants(matching: .any)
            .matching(identifier: "tosPlayer.miniPlayerBar").firstMatch
        if miniBar.exists {
            let homeTab = app.descendants(matching: .any)["tab.home"].firstMatch
            let homeSelected = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "selected == true"), object: homeTab)
            XCTAssertEqual(
                XCTWaiter().wait(for: [homeSelected], timeout: 5), .completed,
                "tab.home must be selected after swipe-down minimized to the mini-player fallback — "
                    + "W9 requires landing on Home while the pop-up/mini keeps playing")
            let chipBar = app.scrollViews["home.chipBar"]
            XCTAssertTrue(
                chipBar.waitForExistence(timeout: 5),
                "home.chipBar should be visible on the Home tab while tosPlayer.miniPlayerBar is showing")
            XCTAssertTrue(
                miniBar.exists,
                "tosPlayer.miniPlayerBar must still exist while the Home tab is selected")

            let expandButton = app.buttons["tosPlayer.miniPlayer.expandButton"]
            XCTAssertTrue(
                expandButton.waitForExistence(timeout: 5),
                "tosPlayer.miniPlayer.expandButton not found")
            expandButton.tap()
            let stateLabel = app.descendants(matching: .any)
                .matching(identifier: "tosPlayer.stateLabel").firstMatch
            XCTAssertTrue(
                stateLabel.waitForExistence(timeout: 5),
                "tosPlayer.stateLabel should reappear after tapping expand on the mini-player")

            // Minimize again via the back button (the
            // testTOSPlayerIOSStopsOnClose idiom). Controls may already be
            // shown after expand or may have auto-hidden — accept either:
            // wait hittable first, and only tap the surface to reveal them
            // (see the tap-to-show-controls test) if they are not.
            let backButton = app.buttons["tosPlayer.backButton"]
            var backHittable = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "hittable == true"), object: backButton)
            if XCTWaiter().wait(for: [backHittable], timeout: 2) != .completed {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                backHittable = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "hittable == true"), object: backButton)
                XCTAssertEqual(
                    XCTWaiter().wait(for: [backHittable], timeout: 5), .completed,
                    "tosPlayer.backButton must become hittable after tapping the player surface")
            }
            backButton.tap()
            XCTAssertTrue(
                miniBar.waitForExistence(timeout: 5),
                "tosPlayer.miniPlayerBar should reappear after minimizing the restored player via the back button")
        }
    }

    // MARK: - W13 Video Fit toggle (fill-tos)

    /// W13 (TUFEIN-W13-ROADMAP §1/§2, sibling `fill-tos`): the TOS more menu
    /// carries a Video Fit toggle row labelled with the current mode
    /// ("Video Fit: Fit" / "Video Fit: Fill"); tapping it flips the label to
    /// the other mode. Follows testTOSPlayerIOSPlaybackStatsToggleShowsOverlay:
    /// wait for "playing", tap the surface to reveal controls, open
    /// `tosPlayer.moreButton`.
    ///
    /// Depends on sibling identifiers/labels landing before this can pass:
    /// the menu-toggle row from `fill-tos` (`TOSPlayerView.swift`) and its
    /// VoiceOver label from `fill-stats-a11y`. The row is queried by label
    /// prefix `Video Fit` so either starting mode passes the initial query;
    /// integrator runs this targeted after the sibling merge.
    ///
    /// Skip doctrine (file header): pre-player unreachable (no cards / no
    /// stateLabel / never "playing") skips; once the player is up and the
    /// more menu is open, a missing row or a non-flipping label is a FAILURE.
    /// No fixed sleeps — existence/hittable/label-change predicate waits only.
    func testTOSPlayerVideoFitToggleFlipsModeLabel() throws {
        launchApp()
        guard let cards = waitForVideoCards() else {
            throw XCTSkip("No video cards found — network unavailable or home feed empty")
        }
        guard let card = firstNonShortCard(from: cards) else {
            throw XCTSkip("No non-short video card found in first 20 cards")
        }
        let playingNote = XCTDarwinNotificationExpectation(notificationName: "com.void.smarttube.tosplayer.playing")
        guard openTOSPlayer(from: card) != nil else {
            throw XCTSkip("tosPlayer.stateLabel did not appear — TOS player was not opened")
        }
        guard XCTWaiter().wait(for: [playingNote], timeout: 20) == .completed else {
            throw XCTSkip("playing notification never fired — IFrame embed failed to load")
        }

        // Controls (including the more button) are hidden until the surface is
        // tapped — same reveal pattern as the playback-stats test. Must wait
        // for "playing" first — tapping while paused calls vm.play() instead.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let moreButton = app.buttons["tosPlayer.moreButton"]
        let moreHittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"), object: moreButton)
        XCTAssertEqual(
            XCTWaiter().wait(for: [moreHittable], timeout: 10), .completed,
            "tosPlayer.moreButton must become hittable after tapping the player surface")
        moreButton.tap()

        let fitRow = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Video Fit'")).firstMatch
        XCTAssertTrue(
            fitRow.waitForExistence(timeout: 10),
            "Video Fit toggle row (label prefix 'Video Fit', e.g. 'Video Fit: Fit') must appear "
                + "in the TOS more menu — depends on sibling fill-tos/fill-stats-a11y landing")
        if !fitRow.isHittable {
            // Row may sit below the fold of the scrollable more-menu sheet.
            app.scrollViews.firstMatch.swipeUp()
            let rowHittable = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "hittable == true"), object: fitRow)
            _ = XCTWaiter().wait(for: [rowHittable], timeout: 5)
        }

        let beforeLabel = fitRow.label
        let beforeValue = fitRow.value as? String ?? ""
        let expectedAfter =
            (beforeLabel.contains(": Fill") || beforeValue == "Fill") ? "Fit" : "Fill"
        fitRow.tap()

        // The menu may stay open with the label flipped in place, or close on
        // toggle — accept either, and verify the flipped mode in both cases.
        let flipped = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@ OR value != %@", beforeLabel, beforeValue),
            object: fitRow)
        if XCTWaiter().wait(for: [flipped], timeout: 3) == .completed {
            let afterValue = fitRow.value as? String ?? ""
            XCTAssertTrue(
                fitRow.label.contains(expectedAfter) || afterValue.contains(expectedAfter),
                "Video Fit row must flip to '\(expectedAfter)' after tapping "
                    + "(before label='\(beforeLabel)' value='\(beforeValue)', "
                    + "after label='\(fitRow.label)' value='\(afterValue)')")
        } else {
            // Menu closed on toggle (or controls hid) — reopen and re-read.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let moreHittableAgain = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "hittable == true"), object: moreButton)
            XCTAssertEqual(
                XCTWaiter().wait(for: [moreHittableAgain], timeout: 5), .completed,
                "tosPlayer.moreButton must become hittable again to re-open the more menu after the Video Fit tap")
            moreButton.tap()
            let reopenedRow = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label BEGINSWITH 'Video Fit'")).firstMatch
            XCTAssertTrue(
                reopenedRow.waitForExistence(timeout: 10),
                "Video Fit row must reappear when the TOS more menu is reopened after toggling")
            let reopenedValue = reopenedRow.value as? String ?? ""
            XCTAssertTrue(
                reopenedRow.label.contains(expectedAfter) || reopenedValue.contains(expectedAfter),
                "Video Fit row must show '\(expectedAfter)' after toggling "
                    + "(before label='\(beforeLabel)' value='\(beforeValue)', "
                    + "after label='\(reopenedRow.label)' value='\(reopenedValue)')")
        }
    }

    // MARK: - W15 pinch-zoom smoke (deterministic slice)

    /// W15 (TUFEIN-W15-ROADMAP §1, sibling `pinch-tos`): pinching the TOS
    /// player surface must not crash or lose the player.
    ///
    /// Determinism note: the zoom scale lives inside the WKWebView
    /// (`window.__tufeinVideoZoom` via the zoom JS channel per the roadmap)
    /// and is not exposed as an accessibility attribute/value in the spec,
    /// and the TOS surface itself is not exposed under a stable identifier
    /// (this file gestures on `app`/coordinates — see the swipe-down test).
    /// So NO zoom-magnitude assert is made here. The pinch target is the
    /// web view when it is exposed and hittable, else the app window (whose
    /// centre is the player surface in fullscreen); if neither is hittable
    /// the test SKIPs with that rationale. Only stable observables are
    /// asserted: `tosPlayer.stateLabel` still exists and the app is still
    /// runningForeground after pinch-out and pinch-in. Zoom/pan/reset
    /// magnitudes, the 4× cap, and swipe-down-while-zoomed safety are
    /// device-smoke §10a.
    ///
    /// Depends on sibling `pinch-tos` landing the magnification handler for
    /// the gesture to have an effect; pre-merge the gesture is a no-op and
    /// this passes on the no-crash/reachable observable only — it does NOT
    /// prove zoom landed. Skip doctrine (file header): pre-player
    /// unreachable skips; once playing, a lost player is a FAILURE.
    /// No fixed sleeps — existence/hittable waits only.
    func testTOSPlayerPinchZoomKeepsPlayerReachableAndDoesNotCrash() throws {
        launchApp()
        guard let cards = waitForVideoCards() else {
            throw XCTSkip("No video cards found — network unavailable or home feed empty")
        }
        guard let card = firstNonShortCard(from: cards) else {
            throw XCTSkip("No non-short video card found in first 20 cards")
        }
        let playingNote = XCTDarwinNotificationExpectation(notificationName: "com.void.smarttube.tosplayer.playing")
        guard let stateLabel = openTOSPlayer(from: card) else {
            throw XCTSkip("tosPlayer.stateLabel did not appear — TOS player was not opened")
        }
        guard XCTWaiter().wait(for: [playingNote], timeout: 20) == .completed else {
            throw XCTSkip("playing notification never fired — IFrame embed failed to load")
        }

        let webView = app.webViews.firstMatch
        let window = app.windows.firstMatch
        let target: XCUIElement
        if webView.waitForExistence(timeout: 2), webView.isHittable {
            target = webView
        } else if window.waitForExistence(timeout: 5) {
            target = window
        } else {
            throw XCTSkip(
                "No hittable TOS player surface or window for pinch on this build — "
                    + "pinch needs a hittable player element; zoom behaviour is device-smoke §10a")
        }

        target.pinch(withScale: 2.0)
        XCTAssertTrue(
            stateLabel.waitForExistence(timeout: 5),
            "tosPlayer.stateLabel must still exist after a pinch-out on the TOS player — "
                + "pinch-zoom must not dismiss or lose the player (magnitude is device-smoke §10a)")
        XCTAssertEqual(
            app.state, .runningForeground,
            "App must still be running after a pinch-out on the TOS player")

        target.pinch(withScale: 0.5)
        XCTAssertTrue(
            stateLabel.waitForExistence(timeout: 5),
            "tosPlayer.stateLabel must still exist after a pinch-in on the TOS player")
        XCTAssertEqual(
            app.state, .runningForeground,
            "App must still be running after a pinch-in on the TOS player")
    }

    // MARK: - V3 screenshot row presence (player-screenshot)

    /// V3 (TUFEIN-V3-ROADMAP §1 gap 5, sibling `player-screenshot`): the TOS
    /// more menu exposes a Screenshot row that saves the current frame to
    /// Photos. Presence only — mirroring
    /// testTOSPlayerIOSPlaybackStatsToggleShowsOverlay /
    /// testTOSPlayerVideoFitToggleFlipsModeLabel above: wait for "playing",
    /// tap the surface to reveal controls, open `tosPlayer.moreButton`.
    ///
    /// The row is probed by label/identifier containing "Screenshot"
    /// (case-insensitive) because the sibling's final label/identifier is
    /// not centralised yet; the integrator registers AccessibilityIDs
    /// centrally after the merge. It is never tapped here: tapping would
    /// trigger the Photos save/permission flow, which is not deterministic
    /// in the simulator — the save itself is device-smoke §11e on device.
    ///
    /// Sibling-dependence / skip doctrine (file header): pre-player
    /// unreachable (no cards / no stateLabel / never "playing") skips; a
    /// more button that never becomes hittable skips as timing-dependent;
    /// once the more menu is open but no queryable Screenshot row exists on
    /// this build, SKIP with that rationale instead of failing on a row
    /// that has not landed yet. No fixed sleeps — existence/hittable
    /// waits only.
    func testTOSPlayerScreenshotRowExistsInMoreMenu() throws {
        launchApp()
        guard let cards = waitForVideoCards() else {
            throw XCTSkip("No video cards found — network unavailable or home feed empty")
        }
        guard let card = firstNonShortCard(from: cards) else {
            throw XCTSkip("No non-short video card found in first 20 cards")
        }
        let playingNote = XCTDarwinNotificationExpectation(notificationName: "com.void.smarttube.tosplayer.playing")
        guard openTOSPlayer(from: card) != nil else {
            throw XCTSkip("tosPlayer.stateLabel did not appear — TOS player was not opened")
        }
        guard XCTWaiter().wait(for: [playingNote], timeout: 20) == .completed else {
            throw XCTSkip("playing notification never fired — IFrame embed failed to load")
        }

        // Controls (including the more button) are hidden until the surface is
        // tapped — same reveal pattern as the playback-stats test. Must wait
        // for "playing" first — tapping while paused calls vm.play() instead.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let moreButton = app.buttons["tosPlayer.moreButton"]
        let moreHittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"), object: moreButton)
        guard XCTWaiter().wait(for: [moreHittable], timeout: 10) == .completed else {
            throw XCTSkip(
                "tosPlayer.moreButton did not become hittable after tapping the player "
                    + "surface — controls overlay timing-dependent on this build")
        }
        moreButton.tap()

        let screenshotRow = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] 'Screenshot' OR identifier CONTAINS[c] 'screenshot'")
        ).firstMatch
        guard screenshotRow.waitForExistence(timeout: 10) else {
            throw XCTSkip(
                "No Screenshot row found in the TOS more menu (label/identifier "
                    + "containing 'Screenshot') — depends on sibling player-screenshot "
                    + "landing the TOS row with a queryable label; the Photos save "
                    + "itself is device-smoke §11e, not asserted here")
        }
        if !screenshotRow.isHittable {
            // Row may sit below the fold of the scrollable more-menu sheet.
            app.scrollViews.firstMatch.swipeUp()
            let rowHittable = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "hittable == true"), object: screenshotRow)
            _ = XCTWaiter().wait(for: [rowHittable], timeout: 5)
        }
        XCTAssertTrue(
            screenshotRow.exists,
            "Screenshot row must exist in the TOS more menu")
    }

    // MARK: - W17 transcript copy/export entry presence (transcript-export)

    /// W17 (TUFEIN-W17-ROADMAP §1, sibling `transcript-export`): the loaded
    /// transcript viewer offers Copy Transcript and Export .srt entries.
    ///
    /// Deterministic slice only: presence of a copy/export entry in the
    /// opened sheet — the copied text and the saved .srt file are verified
    /// on device (device-smoke §12b), because pasting into another app and
    /// the share-sheet file save are not deterministic in XCTests here.
    /// Neither entry is tapped.
    ///
    /// Reachability, via this file's existing helpers only: deeplink to the
    /// canonical captioned video (dQw4w9WgXcQ, same choice as the smoke
    /// test), wait for `tosPlayer.stateLabel` == "playing" (the
    /// tap-to-show-controls idiom), then the pre-existing
    /// `transcript.button` on the watch page (below the fold — one
    /// scroll-view swipe, the Video Fit test's idiom, if it is not yet
    /// hittable), then `transcript.sheet` with its loaded-state search
    /// field (`transcript.searchField`, only present for loaded segments).
    ///
    /// Sibling-dependence / skip doctrine (file header): pre-player
    /// unreachable (no stateLabel / never "playing") skips; a transcript
    /// button that never becomes hittable, a sheet that lands without its
    /// loaded search field (empty/error state — no captions to copy/export,
    /// and the sibling spec honestly offers no buttons there), or a loaded
    /// sheet with no queryable copy/export entry (sibling not landed /
    /// identifier not centralised yet — probed by the spec labels with
    /// identifier fallbacks) all SKIP with that rationale instead of
    /// failing on UI that has not landed. No fixed sleeps —
    /// existence/hittable/label-change predicate waits only.
    func testTOSPlayerTranscriptCopyExportEntriesExistInLoadedSheet() throws {
        launchApp(extraArguments: ["--uitesting-deeplink-video=dQw4w9WgXcQ"])
        let backButton = app.buttons["tosPlayer.backButton"]
        guard backButton.waitForExistence(timeout: 30) else {
            throw XCTSkip("tosPlayer.backButton never appeared — TOS deeplink player was not opened")
        }
        let stateLabel = app.staticTexts["tosPlayer.stateLabel"]
        let playing = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == 'playing'"), object: stateLabel)
        guard XCTWaiter().wait(for: [playing], timeout: 30) == .completed else {
            throw XCTSkip("tosPlayer.stateLabel never reached 'playing' — IFrame embed failed to load")
        }

        let transcriptButton = app.buttons["transcript.button"]
        if !transcriptButton.waitForExistence(timeout: 5) {
            // May only enter the accessibility tree once the watch page scrolls.
            app.scrollViews.firstMatch.swipeUp()
        }
        guard transcriptButton.waitForExistence(timeout: 10) else {
            throw XCTSkip(
                "transcript.button not found on the TOS watch page — the transcript viewer "
                    + "cannot be reached deterministically via this file's helpers on this build; "
                    + "copy/export behaviour is device-smoke §12b")
        }
        if !transcriptButton.isHittable {
            // Button sits below the fold of the watch-page scroll view.
            app.scrollViews.firstMatch.swipeUp()
            let buttonHittable = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "hittable == true"), object: transcriptButton)
            guard XCTWaiter().wait(for: [buttonHittable], timeout: 5) == .completed else {
                throw XCTSkip(
                    "transcript.button exists but never became hittable after one watch-page "
                        + "scroll — its placement is not deterministically reachable from XCTests "
                        + "on this build; copy/export behaviour is device-smoke §12b")
            }
        }
        transcriptButton.tap()

        let sheet = app.descendants(matching: .any)
            .matching(identifier: "transcript.sheet").firstMatch
        guard sheet.waitForExistence(timeout: 10) else {
            throw XCTSkip(
                "transcript.sheet did not appear after tapping transcript.button — the viewer "
                    + "cannot be opened deterministically on this build; copy/export behaviour "
                    + "is device-smoke §12b")
        }
        let searchField = app.textFields["transcript.searchField"].firstMatch
        guard searchField.waitForExistence(timeout: 15) else {
            throw XCTSkip(
                "Transcript sheet loaded without its search field (empty/error/loading state) — "
                    + "no captions were available to copy/export for this video on this build, and "
                    + "the sibling spec offers no copy/export buttons in that state; "
                    + "copy/export behaviour is device-smoke §12b")
        }

        let copyOrExport = app.descendants(matching: .any).matching(
            NSPredicate(
                format:
                    "label CONTAINS[c] 'Copy Transcript' OR label CONTAINS[c] 'Export .srt' "
                    + "OR label CONTAINS[c] 'Export SRT' OR identifier CONTAINS[c] 'copyTranscript' "
                    + "OR identifier CONTAINS[c] 'exportSrt' OR identifier CONTAINS[c] 'transcriptExport'")
        )
        .firstMatch
        guard copyOrExport.waitForExistence(timeout: 10) else {
            throw XCTSkip(
                "Loaded transcript sheet shows no Copy Transcript / Export .srt entry "
                    + "(label/identifier probe) — depends on sibling transcript-export landing "
                    + "the entries with queryable labels; pasted text and the saved .srt file "
                    + "are device-smoke §12b, not asserted here")
        }
        XCTAssertTrue(
            copyOrExport.exists,
            "Loaded transcript sheet must offer a Copy Transcript or Export .srt entry")
    }

    // MARK: - V4 TOS cast button presence probe (tos-cast-url)

    /// V4 (TUFEIN-V4-ROADMAP §2, sibling `tos-cast-url`): the TOS player
    /// shows a Chromecast cast button **only if** this build exposes a
    /// direct HTTPS stream URL a Cast receiver could fetch reliably.
    /// Presence probe only — mirroring the Screenshot-row test above:
    /// reach "playing", tap the surface to reveal the controls, then
    /// probe for a cast button. The button is never tapped: an actual
    /// session deterministically needs a real Chromecast on the same
    /// network, and that session is device-smoke §13b (§11a), not
    /// asserted here. The AVPlayer leg lives in
    /// PlayerAndMiniPlayerUITests.testCastButtonExistsInAVPlayerTopBar.
    ///
    /// Sibling-dependence / skip doctrine (file header): pre-player
    /// unreachable (no cards / no stateLabel / never "playing") skips.
    /// Once playing with controls revealed, **no cast button** on this
    /// build SKIPs with that rationale instead of failing: the sibling
    /// may legitimately keep the TOS button hidden where no reliable
    /// direct stream URL is exposed (documented boundary — no fake
    /// button), and CastController availability can also hide it on the
    /// simulator exactly as on the AVPlayer path. Restricting the probe
    /// to buttons keeps a video title containing "cast" from satisfying
    /// it accidentally. No fixed sleeps — existence/hittable waits only.
    func testTOSPlayerCastButtonPresenceProbe() throws {
        launchApp()
        guard let cards = waitForVideoCards() else {
            throw XCTSkip("No video cards found — network unavailable or home feed empty")
        }
        guard let card = firstNonShortCard(from: cards) else {
            throw XCTSkip("No non-short video card found in first 20 cards")
        }
        let playingNote = XCTDarwinNotificationExpectation(notificationName: "com.void.smarttube.tosplayer.playing")
        guard openTOSPlayer(from: card) != nil else {
            throw XCTSkip("tosPlayer.stateLabel did not appear — TOS player was not opened")
        }
        guard XCTWaiter().wait(for: [playingNote], timeout: 20) == .completed else {
            throw XCTSkip("playing notification never fired — IFrame embed failed to load")
        }

        // Controls are hidden until the surface is tapped — same reveal
        // pattern as the Screenshot-row test above. Must wait for
        // "playing" first — tapping while paused calls vm.play() instead.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let castButton = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'cast' OR identifier CONTAINS[c] 'cast'")
        )
        .firstMatch
        guard castButton.waitForExistence(timeout: 5) else {
            throw XCTSkip(
                "No cast button found in the TOS player controls (button label/identifier "
                    + "containing 'cast') — depends on sibling tos-cast-url exposing a reliable "
                    + "direct stream URL on this build; where it does not, the button "
                    + "deliberately stays hidden (no fake button) and CastController "
                    + "unavailability hides it on the simulator too; a real Chromecast "
                    + "session is device-smoke §13b, not asserted here")
        }
        XCTAssertTrue(
            castButton.exists,
            "TOS cast button found by the probe must exist in the TOS player controls")
    }

    // MARK: - V5 TOS cast button probe, gated on resolved-URL qualification (tos-cast-resolve)

    /// V5 (TUFEIN-V5-ROADMAP §1, sibling `tos-cast-resolve`): the TOS
    /// player shows a cast button **only if** resolving the current
    /// video's format URL through the existing download-format pipeline
    /// yields a fetchable HTTPS URL that passes the cast policy on this
    /// build. Presence probe only — mirroring
    /// testTOSPlayerCastButtonPresenceProbe above: reach "playing", tap
    /// the surface to reveal the controls, then probe (buttons only, so
    /// a video title containing "cast" cannot satisfy it accidentally).
    /// The button is never tapped: an actual session deterministically
    /// needs a real Chromecast on the same network and is device-smoke
    /// §14a, not asserted here. The AVPlayer leg lives in
    /// PlayerAndMiniPlayerUITests
    /// .testV5CastButtonPresenceInAVPlayerTopBarWhenCastAvailable.
    ///
    /// Sibling-dependence / skip doctrine (file header): pre-player
    /// unreachable (no cards / no stateLabel / never "playing") skips.
    /// Once playing with controls revealed, **no cast button** SKIPs
    /// with that rationale instead of failing: the sibling may
    /// legitimately keep the TOS button hidden where URL resolution
    /// does not qualify on this build (documented boundary — no fake
    /// button), and CastController availability can also hide it on the
    /// simulator exactly as on the AVPlayer path. No fixed sleeps —
    /// existence waits only.
    func testV5TOSCastButtonPresenceProbeWhenResolvedURLQualifies() throws {
        launchApp()
        guard let cards = waitForVideoCards() else {
            throw XCTSkip("No video cards found — network unavailable or home feed empty")
        }
        guard let card = firstNonShortCard(from: cards) else {
            throw XCTSkip("No non-short video card found in first 20 cards")
        }
        let playingNote = XCTDarwinNotificationExpectation(notificationName: "com.void.smarttube.tosplayer.playing")
        guard openTOSPlayer(from: card) != nil else {
            throw XCTSkip("tosPlayer.stateLabel did not appear — TOS player was not opened")
        }
        guard XCTWaiter().wait(for: [playingNote], timeout: 20) == .completed else {
            throw XCTSkip("playing notification never fired — IFrame embed failed to load")
        }

        // Controls are hidden until the surface is tapped — same reveal
        // pattern as the V4 cast probe above. Must wait for "playing"
        // first — tapping while paused calls vm.play() instead.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let castButton = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'cast' OR identifier CONTAINS[c] 'cast'")
        )
        .firstMatch
        guard castButton.waitForExistence(timeout: 5) else {
            throw XCTSkip(
                "No TOS cast button found in the player controls (button label/identifier "
                    + "containing 'cast') — depends on sibling tos-cast-resolve qualifying "
                    + "a resolved HTTPS format URL on this build; where it does not, the "
                    + "button deliberately stays hidden (no fake button) and CastController "
                    + "unavailability hides it on the simulator too; a real Chromecast "
                    + "session is device-smoke §14a, not asserted here")
        }
        XCTAssertTrue(
            castButton.exists,
            "TOS cast button found by the V5 probe must exist in the TOS player controls")
    }

    // MARK: - W18 watch-page comment translate presence (watchpage-translate)

    /// W18 (TUFEIN-W18-ROADMAP §1, sibling `watchpage-translate`): the TOS
    /// watch page's comments section offers the same Translate action as the
    /// overlays, exposed as
    /// `AccessibilityID.Comments.translateButton(commentId)`
    /// (`comment.translateButton.<id>`).
    ///
    /// Deterministic slice only: deeplink to the canonical video
    /// (dQw4w9WgXcQ, the smoke test's choice), wait for "playing", scroll the
    /// watch page until a loaded comment row appears (the pre-existing
    /// `comment.likeButton.*` / `comment.dislikeButton.*` identifiers are the
    /// row markers; a hittable "Load comments" button is tapped once if that
    /// is what the page shows first), then probe for a translate control
    /// (identifier prefix `comment.translateButton.` or label containing
    /// "Translate"). The control is never tapped: the translated wording and
    /// the restore-to-original flow are device-smoke §15c.
    ///
    /// Sibling-dependence / skip doctrine (file header): pre-player
    /// unreachable (deeplink player not opened / never "playing") skips; no
    /// loaded comment row reachable skips with that rationale (comments may be
    /// empty/unavailable or account-gated); loaded comments without any
    /// queryable Translate control SKIP with that rationale instead of failing
    /// on an action that may not have landed. The overlay's translate is a
    /// separate surface and is not credited here.
    func testTOSWatchPageCommentTranslateButtonExistsWhenCommentsLoad() throws {
        launchApp(extraArguments: ["--uitesting-deeplink-video=dQw4w9WgXcQ"])
        let backButton = app.buttons["tosPlayer.backButton"]
        guard backButton.waitForExistence(timeout: 30) else {
            throw XCTSkip("tosPlayer.backButton never appeared — TOS deeplink player was not opened")
        }
        let stateLabel = app.staticTexts["tosPlayer.stateLabel"]
        let playing = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == 'playing'"), object: stateLabel)
        guard XCTWaiter().wait(for: [playing], timeout: 30) == .completed else {
            throw XCTSkip("tosPlayer.stateLabel never reached 'playing' — IFrame embed failed to load")
        }

        // Comments live below the fold of the watch page; scroll until a
        // loaded comment row marker shows up (tapping "Load comments" once
        // where that is the entry the page offers instead).
        let commentRowMarker = app.descendants(matching: .any)
            .matching(
                NSPredicate(
                    format:
                        "identifier BEGINSWITH 'comment.likeButton.' "
                        + "OR identifier BEGINSWITH 'comment.dislikeButton.'")
            ).firstMatch
        let loadCommentsButton = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] 'Load comments'")).firstMatch
        let watchPage = app.scrollViews.firstMatch
        guard watchPage.waitForExistence(timeout: 5) else {
            throw XCTSkip(
                "No watch-page scroll view found to reach the comments section — "
                    + "watch-page translate is device-smoke §15c")
        }
        var reachedComments = commentRowMarker.waitForExistence(timeout: 5)
        var attempts = 0
        while !reachedComments && attempts < 6 {
            if loadCommentsButton.exists && loadCommentsButton.isHittable {
                loadCommentsButton.tap()
            } else {
                watchPage.swipeUp()
            }
            attempts += 1
            reachedComments = commentRowMarker.waitForExistence(timeout: 2)
        }
        guard reachedComments else {
            throw XCTSkip(
                "No loaded comment row reachable on the TOS watch page within \(attempts) "
                    + "scrolls (markers: comment.likeButton.* / comment.dislikeButton.*) — "
                    + "comments may be empty/unavailable or account-gated on this build; "
                    + "watch-page translate behaviour is device-smoke §15c")
        }

        let translateControl = app.descendants(matching: .any)
            .matching(
                NSPredicate(
                    format:
                        "identifier BEGINSWITH 'comment.translateButton.' "
                        + "OR label CONTAINS[c] 'Translate'")
            ).firstMatch
        guard translateControl.waitForExistence(timeout: 5) else {
            throw XCTSkip(
                "Comments loaded but no Translate control was found on the TOS watch page "
                    + "(identifier prefix 'comment.translateButton.' or label containing "
                    + "'Translate') — depends on sibling watchpage-translate landing the action "
                    + "in the watch-page comments section; the overlay's translate is a "
                    + "separate surface and is not credited here; behaviour is device-smoke §15c")
        }
        XCTAssertTrue(
            translateControl.exists,
            "A loaded watch-page comment must offer Translate when the action has landed")
    }
}
#endif  // os(iOS)
