import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - SleepTimerControllerTests (PL-10)

@MainActor
private final class FakeSleepClock {
    var date: Date
    init(_ date: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.date = date
    }
    func advance(_ seconds: TimeInterval) {
        date = date.addingTimeInterval(seconds)
    }
}

@Suite("SleepTimerController (PL-10)")
@MainActor
struct SleepTimerControllerTests {

    @Test("Minutes timer counts down, fades in the final window, and fires at deadline")
    func minutesCountdownAndFade() {
        let clock = FakeSleepClock()
        let controller = SleepTimerController(now: { clock.date })
        var fadeValues: [Double] = []
        var fireCount = 0

        controller.setTimer(
            mode: .minutes(2),
            fadeOutEnabled: true,
            onFade: { fadeValues.append($0) },
            onFire: { fireCount += 1 }
        )

        #expect(controller.sleepTimerMinutes == 2)
        #expect(controller.remainingSeconds == 120)
        #expect(controller.countdownLabel == "2:00")

        clock.advance(60)
        controller.refresh()
        #expect(controller.remainingSeconds == 60)
        #expect(fadeValues.isEmpty)

        clock.advance(56)  // remaining 4s of 5s fade window
        controller.refresh()
        #expect(controller.remainingSeconds == 4)
        #expect(fadeValues.count == 1)
        #expect(abs((fadeValues.last ?? 0) - 0.8) < 0.01)

        clock.advance(5)  // past deadline
        controller.refresh()
        #expect(fireCount == 1)
        #expect(controller.mode == nil)
        #expect(controller.remainingSeconds == nil)
        #expect(controller.countdownLabel == nil)
    }

    @Test("Cancelling clears the deadline and never fires")
    func cancellation() {
        let clock = FakeSleepClock()
        let controller = SleepTimerController(now: { clock.date })
        var fireCount = 0

        controller.setTimer(mode: .minutes(1), onFire: { fireCount += 1 })
        controller.setTimer(mode: nil)
        #expect(controller.mode == nil)
        #expect(controller.remainingSeconds == nil)

        clock.advance(120)
        controller.refresh()
        #expect(fireCount == 0)
    }

    @Test("End-of-video mode arms without a countdown and is consumed once")
    func endOfVideoMode() {
        let controller = SleepTimerController()
        controller.setTimer(mode: .endOfVideo)
        #expect(controller.isEndOfVideoMode)
        #expect(controller.remainingSeconds == nil)
        #expect(controller.countdownLabel == "End of Video")
        #expect(controller.sleepTimerMinutes == nil)

        #expect(controller.consumeEndOfVideoMode())
        #expect(controller.mode == nil)
        #expect(!controller.consumeEndOfVideoMode())
    }

    @Test("Compatibility setSleepTimer(minutes:) still works")
    func compatibilityWrapper() {
        let clock = FakeSleepClock()
        let controller = SleepTimerController(now: { clock.date })
        var fired = false
        controller.setSleepTimer(minutes: 1) { fired = true }
        #expect(controller.sleepTimerMinutes == 1)
        clock.advance(61)
        controller.refresh()
        #expect(fired)
        #expect(controller.sleepTimerMinutes == nil)
    }

    @Test("AVPlayer handlePlaybackEnd stops instead of autoplaying for end-of-video timer")
    func avPlayerEndOfVideoStops() {
        let vm = PlaybackViewModel()
        let current = Video(id: "current", title: "Current", channelTitle: "Ch")
        let next = Video(id: "next", title: "Next", channelTitle: "Ch")
        vm.currentVideo = current
        vm.relatedVideos = [next]
        vm.settings.autoplayEnabled = true
        vm.settings.loopEnabled = false

        vm.setSleepTimer(mode: .endOfVideo)
        #expect(vm.sleepTimerMode == .endOfVideo)
        vm.handlePlaybackEnd()

        #expect(vm.sleepTimerMode == nil)
        #expect(vm.videoEnded == true)
        #expect(vm.currentVideo?.id == current.id)
    }

    #if !os(tvOS)
    @Test("TOS handlePlaybackEnd stops instead of advancing for end-of-video timer")
    func tosEndOfVideoStops() {
        let vm = TOSPlayerViewModel(videoId: "tos-end", api: InnerTubeAPI())
        var settings = AppSettings()
        settings.autoplayEnabled = true
        settings.loopEnabled = false
        vm.updateSettings(settings)
        vm.relatedVideos = [Video(id: "suggestion", title: "Suggested", channelTitle: "Ch")]
        var advanced = false
        vm.onPlayNext = { _ in advanced = true }

        vm.setSleepTimer(mode: .endOfVideo)
        #expect(vm.sleepTimerMode == .endOfVideo)
        vm.handlePlaybackEnd()

        #expect(!advanced)
        #expect(vm.sleepTimerMode == nil)
    }
    #endif

    @Test("PlaybackViewModel syncs per-channel speed and remembered quality")
    func playbackViewModelPerChannelSettings() {
        let vm = PlaybackViewModel()
        var settings = AppSettings()
        settings.playbackSpeed = 1.0
        settings.channelPlaybackSpeeds["chan-a"] = 1.5
        settings.rememberQualityPerChannel = true
        settings.preferredQuality = .q480
        settings.channelPreferredQualities["chan-a"] = AppSettings.VideoQuality.q720.rawValue

        vm.currentVideo = Video(id: "v1", title: "One", channelTitle: "Ch", channelId: "chan-a")
        vm.updateSettings(settings)
        #expect(vm.settings.playbackSpeed == 1.5)
        #expect(vm.settings.preferredQuality == .q720)

        vm.currentVideo = Video(id: "v2", title: "Two", channelTitle: "Ch", channelId: "chan-b")
        vm.syncEffectiveSettings()
        #expect(vm.settings.playbackSpeed == 1.0)
        #expect(vm.settings.preferredQuality == .q480)
    }
}
