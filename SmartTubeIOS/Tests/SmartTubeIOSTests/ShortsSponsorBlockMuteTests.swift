#if !os(tvOS)
import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - ShortsSponsorBlockMuteTests (W18)
//
// Wiring tests for the SponsorBlock `.mute` action on the Shorts embed view
// model: enter on a mute-segment tick, hold the ORIGINAL pre-mute volume across
// repeated ticks, and restore on every exit trigger (segment end, seek out,
// settings flip, SponsorBlock disabled, page change/loadShort, ready hook,
// undo/skip-toast seeks). The pure enter/exit policy itself is covered by
// SponsorBlockMuteActionTests in Core; these assert the Shorts adapter feeds
// the same `SponsorBlockMuteState` from `lastSetVideoVolume` (the embed JS
// bridge has no volume getter, so the VM tracks the last volume it sent).

@MainActor
@Suite("Shorts SponsorBlock mute wiring (W18)")
struct ShortsSponsorBlockMuteTests {

    private func makeVM(
        action: AppSettings.SponsorBlockAction = .mute,
        segments: [SponsorSegment] = [SponsorSegment(start: 10, end: 30, category: .selfPromo)],
        initialVolume: Double = 0.8
    ) -> ShortsEmbedPlayerViewModel {
        let vm = ShortsEmbedPlayerViewModel(api: InnerTubeAPI())
        var settings = AppSettings()
        settings.sponsorBlockEnabled = true
        settings.sponsorBlockActions = [.selfPromo: action]
        vm.updateSettings(settings)
        vm.duration = 60
        vm.sponsorSegments = segments
        vm.lastSetVideoVolume = initialVolume
        return vm
    }

    private func makeIsolatedDefaults() throws -> (UserDefaults, String) {
        let suite = "ShortsSponsorBlockMuteTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, suite)
    }

    @Test("a mute segment zeroes the embed volume without seeking or toasting")
    func enterMutes() {
        let vm = makeVM()

        vm.checkSponsorSkip(at: 15)

        #expect(vm.lastSetVideoVolume == 0)
        #expect(vm.isMutedBySponsorBlock)
        #expect(vm.activeSkipEnd == nil)
        #expect(vm.currentToastSegment == nil)
    }

    @Test("repeated ticks inside the segment restore the ORIGINAL pre-mute volume")
    func repeatedTicksPreservePreMuteVolume() {
        let vm = makeVM()
        vm.checkSponsorSkip(at: 15)
        vm.checkSponsorSkip(at: 20)
        vm.checkSponsorSkip(at: 29.9)
        #expect(vm.lastSetVideoVolume == 0)
        #expect(vm.isMutedBySponsorBlock)

        vm.checkSponsorSkip(at: 30)

        #expect(vm.lastSetVideoVolume == 0.8)
        #expect(!vm.isMutedBySponsorBlock)
    }

    @Test("adjacent mute segments keep the mute held until the last one ends")
    func adjacentMuteSegmentsHoldUntilEnd() {
        let vm = makeVM(segments: [
            SponsorSegment(start: 10, end: 30, category: .selfPromo),
            SponsorSegment(start: 30, end: 50, category: .selfPromo),
        ])
        vm.checkSponsorSkip(at: 15)
        #expect(vm.lastSetVideoVolume == 0)

        // Second segment: `enter` is a no-op, the original pre-mute volume survives.
        vm.checkSponsorSkip(at: 30)
        #expect(vm.lastSetVideoVolume == 0)
        #expect(vm.isMutedBySponsorBlock)

        vm.checkSponsorSkip(at: 50)
        #expect(vm.lastSetVideoVolume == 0.8)
        #expect(!vm.isMutedBySponsorBlock)
    }

    @Test("seeking out of the segment restores the volume")
    func seekOutRestores() {
        let vm = makeVM()
        vm.checkSponsorSkip(at: 15)
        #expect(vm.lastSetVideoVolume == 0)

        vm.checkSponsorSkip(at: 5)

        #expect(vm.lastSetVideoVolume == 0.8)
        #expect(!vm.isMutedBySponsorBlock)
    }

    @Test("a volume change mid-segment wins on exit")
    func userVolumeChangeWins() {
        let vm = makeVM()
        vm.checkSponsorSkip(at: 15)
        vm.setVideoVolume(0.5)  // e.g. another volume owner changed it meanwhile

        vm.checkSponsorSkip(at: 30)

        #expect(vm.lastSetVideoVolume == 0.5)
        #expect(!vm.isMutedBySponsorBlock)
    }

    @Test("flipping the action mid-segment restores on the next tick")
    func settingsFlipRestores() {
        let vm = makeVM()
        vm.checkSponsorSkip(at: 15)
        var settings = vm.settings
        settings.sponsorBlockActions[.selfPromo] = .nothing
        vm.updateSettings(settings)

        vm.checkSponsorSkip(at: 16)

        #expect(vm.lastSetVideoVolume == 0.8)
        #expect(!vm.isMutedBySponsorBlock)
    }

    @Test("disabling SponsorBlock mid-segment restores on the next tick")
    func disablingSponsorBlockRestores() {
        let vm = makeVM()
        vm.checkSponsorSkip(at: 15)
        var settings = vm.settings
        settings.sponsorBlockEnabled = false
        vm.updateSettings(settings)

        vm.checkSponsorSkip(at: 16)

        #expect(vm.lastSetVideoVolume == 0.8)
        #expect(!vm.isMutedBySponsorBlock)
    }

    @Test("page change (loadShort) restores synchronously before the next Short")
    func pageChangeRestores() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let vm = ShortsEmbedPlayerViewModel(
            api: InnerTubeAPI(),
            mutePreferenceStore: ShortsMutePreferenceStore(defaults: defaults),
            historyStore: LocalWatchHistoryStore(defaults: defaults)
        )
        var settings = AppSettings()
        settings.sponsorBlockEnabled = true
        settings.sponsorBlockActions = [.selfPromo: .mute]
        vm.updateSettings(settings)
        vm.duration = 60
        vm.sponsorSegments = [SponsorSegment(start: 10, end: 30, category: .selfPromo)]
        vm.lastSetVideoVolume = 0.8
        vm.checkSponsorSkip(at: 15)
        #expect(vm.isMutedBySponsorBlock)

        vm.loadShort(video: Video(id: "nextShort", title: "Next", channelTitle: "Channel"))

        #expect(vm.lastSetVideoVolume == 0.8)
        #expect(!vm.isMutedBySponsorBlock)
        vm.stop()
    }

    @Test("the ready hook (fetchSponsorSegments) restores as a backstop")
    func readyHookRestores() async {
        let vm = makeVM()
        vm.checkSponsorSkip(at: 15)
        var settings = vm.settings
        settings.sponsorBlockEnabled = false  // returns right after the restore
        vm.updateSettings(settings)

        await vm.fetchSponsorSegments()

        #expect(vm.lastSetVideoVolume == 0.8)
        #expect(!vm.isMutedBySponsorBlock)
    }

    @Test("undoAutoSkip restores a held mute before seeking back")
    func undoRestores() {
        let vm = makeVM()
        vm.checkSponsorSkip(at: 15)
        vm.recentAutoSkip = SponsorSegment(start: 40, end: 55, category: .sponsor)

        vm.undoAutoSkip()

        #expect(vm.lastSetVideoVolume == 0.8)
        #expect(!vm.isMutedBySponsorBlock)
        #expect(vm.recentAutoSkip == nil)
    }

    @Test("skipToastSegment restores a held mute before seeking")
    func skipToastRestores() {
        let vm = makeVM()
        vm.checkSponsorSkip(at: 15)
        vm.currentToastSegment = SponsorSegment(start: 40, end: 55, category: .intro)

        vm.skipToastSegment()

        #expect(vm.lastSetVideoVolume == 0.8)
        #expect(!vm.isMutedBySponsorBlock)
        #expect(vm.currentToastSegment == nil)
    }
}
#endif
