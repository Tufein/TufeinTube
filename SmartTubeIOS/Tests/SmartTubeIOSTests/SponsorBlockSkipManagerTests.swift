import AVFoundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - SponsorBlockSkipManager unit tests
//
// Tests verify the four key behaviours from task #63:
//   1. .skip category seeks past the segment and returns true
//   2. isSkippingSegment guard prevents re-entry while a seek is in-flight
//   3. .showToast category surfaces currentToastSegment without auto-seeking
//   4. Near-end segment calls handlePlaybackEnd instead of seeking

// MARK: - Test double

@MainActor
private final class SpyDelegate: SponsorBlockDelegate {
    var settings: AppSettings
    var duration: Double = 100.0
    var seekCalled: Double? = nil
    var playbackEndCalled = false
    var showControlsCalled = false
    var snapCalled: Double? = nil
    /// Strong reference so SponsorBlockSkipManager's weak `player` stays alive in tests.
    let retainedPlayer = AVPlayer()

    init(sponsorBlockEnabled: Bool = true) {
        var appSettings = AppSettings()
        appSettings.sponsorBlockEnabled = sponsorBlockEnabled
        self.settings = appSettings
    }

    func seek(to seconds: Double) { seekCalled = seconds }
    func handlePlaybackEnd() { playbackEndCalled = true }
    func showControls() { showControlsCalled = true }
    func snapCurrentTime(to seconds: Double) { snapCalled = seconds }
}

// MARK: - Tests

@Suite("SponsorBlockSkipManager")
struct SponsorBlockSkipManagerTests {

    // MARK: - 1. .skip category triggers seek

    @Test(".skip segment returns true and triggers seek on delegate")
    @MainActor func skipCategorySeeks() async {
        let manager = SponsorBlockSkipManager()
        let delegate = SpyDelegate()
        let player = AVPlayer()
        manager.delegate = delegate
        manager.player = player
        manager.sponsorSegments = [
            SponsorSegment(
                id: UUID(), start: 10.0, end: 30.0, category: .sponsor
            )
        ]
        // Override delegate settings to use .skip for sponsor
        var settings = AppSettings()
        settings.sponsorBlockEnabled = true
        settings.sponsorBlockActions[.sponsor] = .skip
        delegate.settings = settings

        let result = manager.checkSponsorSkip(at: 15.0)
        #expect(result == true)
    }

    // MARK: - 2. isSkippingSegment guard prevents re-entry

    @Test("checkSponsorSkip returns true immediately when isSkippingSegment is set")
    @MainActor func isSkippingSegmentGuard() async {
        let manager = SponsorBlockSkipManager()
        let delegate = SpyDelegate()
        manager.delegate = delegate
        manager.player = AVPlayer()
        manager.sponsorSegments = [
            SponsorSegment(
                id: UUID(), start: 5.0, end: 20.0, category: .sponsor
            )
        ]
        var settings = AppSettings()
        settings.sponsorBlockEnabled = true
        settings.sponsorBlockActions[.sponsor] = .skip
        delegate.settings = settings

        // First call sets isSkippingSegment = true
        _ = manager.checkSponsorSkip(at: 10.0)
        #expect(manager.isSkippingSegment == true)

        // Second call while flag is set should still return true (guard path)
        let secondResult = manager.checkSponsorSkip(at: 10.0)
        #expect(secondResult == true)
    }

    // MARK: - 3. .showToast category surfaces currentToastSegment

    @Test(".showToast segment sets currentToastSegment without seeking")
    @MainActor func showToastSetsCurrent() async {
        let manager = SponsorBlockSkipManager()
        let delegate = SpyDelegate()
        manager.delegate = delegate
        let seg = SponsorSegment(id: UUID(), start: 5.0, end: 15.0, category: .selfPromo)
        manager.sponsorSegments = [seg]
        var settings = AppSettings()
        settings.sponsorBlockEnabled = true
        settings.sponsorBlockActions[.selfPromo] = .showToast
        delegate.settings = settings

        let result = manager.checkSponsorSkip(at: 8.0)
        #expect(result == false)
        #expect(manager.currentToastSegment?.id == seg.id)
        #expect(delegate.seekCalled == nil)
    }

    // MARK: - 4. Near-end segment calls handlePlaybackEnd

    @Test("segment ending within 2s of duration calls handlePlaybackEnd")
    @MainActor func nearEndSegmentEndsPlayback() async {
        let manager = SponsorBlockSkipManager()
        let delegate = SpyDelegate()
        delegate.duration = 30.0
        manager.delegate = delegate
        manager.player = nil  // no real player, uses delegate.duration
        manager.sponsorSegments = [
            SponsorSegment(
                id: UUID(), start: 25.0, end: 29.5, category: .sponsor
            )
        ]
        var settings = AppSettings()
        settings.sponsorBlockEnabled = true
        settings.sponsorBlockActions[.sponsor] = .skip
        delegate.settings = settings

        let result = manager.checkSponsorSkip(at: 26.0)
        #expect(result == true)
        #expect(delegate.playbackEndCalled == true)
        #expect(delegate.seekCalled == nil)
    }

    // MARK: - 5. reset() clears all state

    @Test("reset() clears segments, toast, and isSkippingSegment")
    @MainActor func resetClearsState() async {
        let manager = SponsorBlockSkipManager()
        manager.sponsorSegments = [SponsorSegment(id: UUID(), start: 0, end: 10, category: .sponsor)]
        manager.currentToastSegment = SponsorSegment(id: UUID(), start: 5, end: 8, category: .selfPromo)
        manager.reset()
        #expect(manager.sponsorSegments.isEmpty)
        #expect(manager.currentToastSegment == nil)
        #expect(manager.isSkippingSegment == false)
        #expect(manager.activeSkipEnd == nil)
    }

    // MARK: - 6. Auto-skip undo + report parity (PL-07)

    @MainActor
    private func makeSkipManager(
        segments: [SponsorSegment]
    ) -> (SponsorBlockSkipManager, SpyDelegate) {
        let manager = SponsorBlockSkipManager()
        let delegate = SpyDelegate()
        manager.delegate = delegate
        manager.player = delegate.retainedPlayer
        manager.sponsorSegments = segments
        var settings = AppSettings()
        settings.sponsorBlockEnabled = true
        settings.sponsorBlockActions[.sponsor] = .skip
        delegate.settings = settings
        return (manager, delegate)
    }

    @Test("auto-skip populates recentAutoSkip and activeSkipEnd for undo")
    @MainActor func autoSkipPopulatesRecentAutoSkip() {
        let seg = SponsorSegment(start: 10, end: 30, category: .sponsor)
        let (manager, delegate) = makeSkipManager(segments: [seg])
        withExtendedLifetime(delegate) {
            let triggered = manager.checkSponsorSkip(at: 15)
            #expect(triggered == true)
            #expect(manager.recentAutoSkip == seg)
            #expect(manager.activeSkipEnd == 30)
            #expect(manager.currentToastSegment == nil)
        }
    }

    @Test("undoAutoSkip seeks back to segment start and clears recentAutoSkip")
    @MainActor func undoAutoSkipSeeksBack() {
        let seg = SponsorSegment(start: 10, end: 30, category: .sponsor)
        let (manager, delegate) = makeSkipManager(segments: [seg])
        withExtendedLifetime(delegate) {
            manager.checkSponsorSkip(at: 15)
            #expect(manager.recentAutoSkip == seg)

            manager.undoAutoSkip()

            #expect(manager.recentAutoSkip == nil)
            #expect(manager.activeSkipEnd == 30, "undo keeps the in-flight guard until segment end")
            #expect(delegate.seekCalled == 10)
            #expect(manager.isSkippingSegment == true, "undo must not clear the in-flight guard")
        }
    }

    @Test("re-checking at the undone position does not re-trigger a skip")
    @MainActor func recheckAfterUndoDoesNotReskip() {
        let seg = SponsorSegment(start: 10, end: 30, category: .sponsor)
        let (manager, delegate) = makeSkipManager(segments: [seg])
        withExtendedLifetime(delegate) {
            manager.checkSponsorSkip(at: 15)
            manager.undoAutoSkip()
            #expect(manager.recentAutoSkip == nil)

            // Simulate the time observer re-checking once playback resumes inside
            // the undone segment: activeSkipEnd must suppress an immediate re-skip.
            let triggered = manager.checkSponsorSkip(at: 10)
            #expect(triggered == true)
            #expect(manager.recentAutoSkip == nil)
            #expect(manager.activeSkipEnd == 30)

            // Once playback reaches the segment end, the guard clears normally.
            manager.checkSponsorSkip(at: 30)
            #expect(manager.activeSkipEnd == nil)
        }
    }

    @Test("undoAutoSkip is a no-op when nothing was auto-skipped")
    @MainActor func undoWithoutRecentIsNoOp() {
        let (manager, delegate) = makeSkipManager(segments: [])
        withExtendedLifetime(delegate) {
            manager.undoAutoSkip()
            #expect(manager.recentAutoSkip == nil)
            #expect(delegate.seekCalled == nil)
        }
    }

    @Test("reportIncorrectSegment returns false for a segment with no apiUUID")
    @MainActor func reportWithoutUUIDReturnsFalse() async {
        let manager = SponsorBlockSkipManager()
        let seg = SponsorSegment(start: 10, end: 30, category: .sponsor, apiUUID: nil)
        #expect(await manager.reportIncorrectSegment(seg) == false)
    }

    @Test("reportIncorrectSegment forwards apiUUID to the injected reporter")
    @MainActor func reportForwardsUUID() async {
        let spy = ReportSpy()
        let manager = SponsorBlockSkipManager()
        manager.reportIncorrectHandler = { uuid in await spy.record(uuid) }
        let seg = SponsorSegment(start: 10, end: 30, category: .sponsor, apiUUID: "uuid-abc")

        let result = await manager.reportIncorrectSegment(seg)

        #expect(result == true)
        #expect(await spy.uuids == ["uuid-abc"])
    }

    @Test("reportIncorrectSegment returns false when no reporter is injected")
    @MainActor func reportWithoutHandlerReturnsFalse() async {
        let manager = SponsorBlockSkipManager()
        let seg = SponsorSegment(start: 10, end: 30, category: .sponsor, apiUUID: "uuid-abc")
        #expect(await manager.reportIncorrectSegment(seg) == false)
    }

    @Test("reset() also clears recentAutoSkip")
    @MainActor func resetClearsRecentAutoSkip() {
        let seg = SponsorSegment(start: 10, end: 30, category: .sponsor)
        let (manager, delegate) = makeSkipManager(segments: [seg])
        withExtendedLifetime(delegate) {
            manager.checkSponsorSkip(at: 15)
            #expect(manager.recentAutoSkip == seg)
            manager.reset()
            #expect(manager.recentAutoSkip == nil)
        }
    }
}

private actor ReportSpy {
    private(set) var uuids: [String] = []

    func record(_ uuid: String) -> Bool {
        uuids.append(uuid)
        return true
    }
}
