import AVFoundation
import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - SponsorBlock `.mute` action tests (V5, sb-mute-action)
//
// Covers: enum persistence compatibility (legacy payloads byte-identical,
// unknown values fall back via the existing safeDecode pattern), the pure
// SponsorBlockMuteState enter/exit policy, the decision engine's `.mute`
// branch, and the AVPlayer manager wiring (volume sink = real AVPlayer's
// `volume`, as in SponsorBlockSkipManagerTests). TOS shares the same pure
// state machine; its JS bridge has no volume getter, so TOSPlayerViewModel
// tracks last-set volume and feeds it into the same enter/exit calls.

// MARK: - @Suite SponsorBlockAction persistence

@Suite("SponsorBlockAction persistence (mute)")
struct SponsorBlockMutePersistenceTests {

    @Test("raw values are stable, including the new mute case")
    func rawValuesStable() {
        #expect(AppSettings.SponsorBlockAction.skip.rawValue == "skip")
        #expect(AppSettings.SponsorBlockAction.showToast.rawValue == "showToast")
        #expect(AppSettings.SponsorBlockAction.nothing.rawValue == "nothing")
        #expect(AppSettings.SponsorBlockAction.mute.rawValue == "mute")
    }

    @Test("actions dict round-trips through JSON including mute")
    func dictRoundTrip() throws {
        let dict: [SponsorSegment.Category: AppSettings.SponsorBlockAction] = [
            .sponsor: .skip,
            .selfPromo: .mute,
            .interaction: .showToast,
            .outro: .nothing,
        ]
        let data = try JSONEncoder().encode(dict)
        let decoded = try JSONDecoder().decode(
            [SponsorSegment.Category: AppSettings.SponsorBlockAction].self, from: data)
        #expect(decoded == dict)
    }

    // NOTE: `[Category: SponsorBlockAction]`'s synthesized Codable uses the
    // flat-array form (["sponsor","skip",...]), which is what production has
    // always persisted — "legacy payload" below means that exact form with
    // pre-mute raw values only. Values chosen NON-default so a silent
    // fall-back-to-defaults decode cannot false-pass these tests.
    @Test("legacy payload (pre-mute values only) decodes unchanged")
    func legacyDictDecodes() throws {
        let json = Data(#"["sponsor","showToast","interaction","skip","outro","nothing"]"#.utf8)
        let decoded = try JSONDecoder().decode(
            [SponsorSegment.Category: AppSettings.SponsorBlockAction].self, from: json)
        #expect(decoded == [.sponsor: .showToast, .interaction: .skip, .outro: .nothing])
    }

    @Test("legacy AppSettings JSON preserves stored sponsorBlockActions")
    func legacyAppSettingsPreservesActions() throws {
        // Subset JSON in the style of AppSettingsMigrationTests: absent keys
        // take defaults, present keys must survive verbatim.
        let json = Data(
            """
            {
                "sponsorBlockEnabled": true,
                "sponsorBlockActions": ["sponsor", "showToast", "interaction", "skip"]
            }
            """.utf8)

        let settings = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(settings.sponsorAction(for: .sponsor) == .showToast)
        #expect(settings.sponsorAction(for: .interaction) == .skip)
    }

    @Test("unknown action value falls back to the default dict (safeDecode pattern)")
    func unknownValueFallsBackToDefault() throws {
        let json = Data(
            """
            {
                "autoplayEnabled": false,
                "sponsorBlockActions": ["sponsor", "bogus-future-action"]
            }
            """.utf8)

        let settings = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(settings.autoplayEnabled == false, "unrelated fields still decode")
        #expect(settings.sponsorBlockActions == AppSettings().sponsorBlockActions)
    }

    @Test("mute categories count as active sponsor categories")
    func muteIsActiveCategory() {
        var settings = AppSettings()
        settings.sponsorBlockActions = [.selfPromo: .mute]
        #expect(settings.activeSponsorCategories == [.selfPromo])
    }
}

// MARK: - @Suite SponsorBlockMuteState (pure)

@Suite("SponsorBlockMuteState")
struct SponsorBlockMuteStateTests {

    @Test("enter mutes and remembers the pre-mute volume")
    func enterRemembersVolume() {
        var state = SponsorBlockMuteState()
        #expect(state.enter(currentVolume: 0.8) == 0)
        #expect(state.isMutedByUs)
        #expect(state.preMuteVolume == 0.8)
    }

    @Test("re-enter while muted is a no-op preserving the original volume")
    func reenterPreservesOriginal() {
        var state = SponsorBlockMuteState()
        _ = state.enter(currentVolume: 0.8)
        #expect(state.enter(currentVolume: 0) == nil)
        #expect(state.preMuteVolume == 0.8)
        #expect(state.exit(currentVolume: 0) == 0.8, "restores the ORIGINAL volume, not 0")
    }

    @Test("exit restores when the volume is still 0")
    func exitRestoresWhenStillMuted() {
        var state = SponsorBlockMuteState()
        _ = state.enter(currentVolume: 0.6)
        #expect(state.exit(currentVolume: 0) == 0.6)
        #expect(!state.isMutedByUs)
        #expect(state.exit(currentVolume: 0) == nil, "second exit is a no-op")
    }

    @Test("exit does not restore when the user changed volume mid-segment")
    func exitUserChangedWins() {
        var state = SponsorBlockMuteState()
        _ = state.enter(currentVolume: 0.8)
        #expect(state.exit(currentVolume: 0.5) == nil)
        #expect(!state.isMutedByUs, "flag clears so no stale restore can fire later")
    }

    @Test("exit without enter is a no-op")
    func exitWithoutEnter() {
        var state = SponsorBlockMuteState()
        #expect(state.exit(currentVolume: 0) == nil)
        #expect(state.exit(currentVolume: 0.7) == nil)
    }

    @Test("entering at volume 0 restores to 0 (no surprise unmute)")
    func enterAtZero() {
        var state = SponsorBlockMuteState()
        #expect(state.enter(currentVolume: 0) == 0)
        #expect(state.exit(currentVolume: 0) == 0)
    }

    @Test("volumes are clamped to 0...1")
    func clampsVolume() {
        var state = SponsorBlockMuteState()
        _ = state.enter(currentVolume: 1.7)
        #expect(state.preMuteVolume == 1.0)
    }
}

// MARK: - @Suite DecisionEngine mute branch

@Suite("SponsorBlockDecisionEngine mute")
struct SponsorBlockDecisionMuteTests {

    private func settings(_ action: AppSettings.SponsorBlockAction, enabled: Bool = true) -> AppSettings {
        var appSettings = AppSettings()
        appSettings.sponsorBlockEnabled = enabled
        appSettings.sponsorBlockActions = [.selfPromo: action]
        return appSettings
    }

    @Test(".mute action mid-segment decides .mute")
    func muteMidSegment() {
        let seg = SponsorSegment(start: 10, end: 30, category: .selfPromo)
        let result = SponsorBlockDecisionEngine.decide(
            at: 15, segments: [seg], settings: settings(.mute),
            isSkipInProgress: false, duration: 100
        )
        #expect(result == .mute(seg))
    }

    @Test(".mute outside the segment clears (restore trigger)")
    func muteOutsideSegmentClears() {
        let seg = SponsorSegment(start: 10, end: 30, category: .selfPromo)
        let result = SponsorBlockDecisionEngine.decide(
            at: 30, segments: [seg], settings: settings(.mute),
            isSkipInProgress: false, duration: 100
        )
        #expect(result == .clearToast)
    }

    @Test("disabled SponsorBlock clears instead of muting")
    func disabledClears() {
        let seg = SponsorSegment(start: 10, end: 30, category: .selfPromo)
        let result = SponsorBlockDecisionEngine.decide(
            at: 15, segments: [seg], settings: settings(.mute, enabled: false),
            isSkipInProgress: false, duration: 100
        )
        #expect(result == .clearToast)
    }
}

// MARK: - @Suite SponsorBlockSkipManager mute wiring (AVPlayer volume sink)

@MainActor
private final class MuteSpyDelegate: SponsorBlockDelegate {
    var settings = AppSettings()
    var duration: Double = 100.0
    var seekCalled: Double?
    var playbackEndCalled = false
    let retainedPlayer = AVPlayer()

    func seek(to seconds: Double) { seekCalled = seconds }
    func handlePlaybackEnd() { playbackEndCalled = true }
    func showControls() {}
    func snapCurrentTime(to seconds: Double) {}
}

@Suite("SponsorBlockSkipManager mute (AVPlayer)")
struct SponsorBlockSkipManagerMuteTests {

    @MainActor
    private func makeManager(
        action: AppSettings.SponsorBlockAction = .mute,
        volume: Float = 0.8
    ) -> (SponsorBlockSkipManager, MuteSpyDelegate) {
        let manager = SponsorBlockSkipManager()
        let delegate = MuteSpyDelegate()
        delegate.retainedPlayer.volume = volume
        manager.delegate = delegate
        manager.player = delegate.retainedPlayer
        manager.sponsorSegments = [SponsorSegment(start: 10, end: 30, category: .selfPromo)]
        var settings = AppSettings()
        settings.sponsorBlockEnabled = true
        settings.sponsorBlockActions = [.selfPromo: action]
        delegate.settings = settings
        return (manager, delegate)
    }

    @Test("entering a mute segment zeroes the volume without seeking")
    @MainActor func enterMutes() {
        let (manager, delegate) = makeManager()
        withExtendedLifetime(delegate) {
            #expect(manager.checkSponsorSkip(at: 15) == false, "mute is not an auto-seek")
            #expect(delegate.retainedPlayer.volume == 0)
            #expect(manager.isMutedBySponsorBlock)
            #expect(delegate.seekCalled == nil)
            #expect(manager.currentToastSegment == nil)
        }
    }

    @Test("repeated ticks inside the segment restore the ORIGINAL volume on exit")
    @MainActor func repeatedTicksPreservePreMuteVolume() {
        let (manager, delegate) = makeManager()
        withExtendedLifetime(delegate) {
            _ = manager.checkSponsorSkip(at: 15)
            _ = manager.checkSponsorSkip(at: 20)
            _ = manager.checkSponsorSkip(at: 29.9)
            #expect(delegate.retainedPlayer.volume == 0)
            _ = manager.checkSponsorSkip(at: 30)
            #expect(delegate.retainedPlayer.volume == 0.8)
            #expect(!manager.isMutedBySponsorBlock)
        }
    }

    @Test("seeking out of the segment restores the volume")
    @MainActor func seekOutRestores() {
        let (manager, delegate) = makeManager()
        withExtendedLifetime(delegate) {
            _ = manager.checkSponsorSkip(at: 15)
            #expect(delegate.retainedPlayer.volume == 0)
            _ = manager.checkSponsorSkip(at: 5)
            #expect(delegate.retainedPlayer.volume == 0.8)
        }
    }

    @Test("reset() mid-segment (video change) restores the volume")
    @MainActor func resetRestores() {
        let (manager, delegate) = makeManager()
        withExtendedLifetime(delegate) {
            _ = manager.checkSponsorSkip(at: 15)
            manager.reset()
            #expect(delegate.retainedPlayer.volume == 0.8)
            #expect(!manager.isMutedBySponsorBlock)
        }
    }

    @Test("user volume change mid-segment wins on exit")
    @MainActor func userChangeWins() {
        let (manager, delegate) = makeManager()
        withExtendedLifetime(delegate) {
            _ = manager.checkSponsorSkip(at: 15)
            delegate.retainedPlayer.volume = 0.5
            _ = manager.checkSponsorSkip(at: 30)
            #expect(delegate.retainedPlayer.volume == 0.5)
            #expect(!manager.isMutedBySponsorBlock)
        }
    }

    @Test("flipping the action to .nothing mid-segment restores on the next tick")
    @MainActor func settingsFlipRestores() {
        let (manager, delegate) = makeManager()
        withExtendedLifetime(delegate) {
            _ = manager.checkSponsorSkip(at: 15)
            delegate.settings.sponsorBlockActions[.selfPromo] = .nothing
            _ = manager.checkSponsorSkip(at: 16)
            #expect(delegate.retainedPlayer.volume == 0.8)
        }
    }

    @Test("no volume change when never inside a mute segment")
    @MainActor func outsideSegmentUntouched() {
        let (manager, delegate) = makeManager()
        withExtendedLifetime(delegate) {
            _ = manager.checkSponsorSkip(at: 5)
            #expect(delegate.retainedPlayer.volume == 0.8)
            #expect(!manager.isMutedBySponsorBlock)
        }
    }
}
