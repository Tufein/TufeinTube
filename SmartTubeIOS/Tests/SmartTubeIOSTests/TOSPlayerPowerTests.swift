#if !os(tvOS)
import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - TOSPlayerPowerTests
//
// W2 coverage for TOS custom speed propagation (VX-06) and cache-backed
// DeArrow display metadata.

@MainActor
@Suite("TOS player power-user settings")
struct TOSPlayerPowerTests {

    private func makeVM(
        videoId: String = "tos-power-video",
        title: String = "Raw Title",
        channelId: String? = "UC-power",
        thumbnailURL: URL? = nil
    ) -> TOSPlayerViewModel {
        TOSPlayerViewModel(
            videoId: videoId, title: title, channelId: channelId, channelTitle: "Channel",
            thumbnailURL: thumbnailURL, api: InnerTubeAPI())
    }

    @Test("updateSettings applies effective channel speed while paused")
    func appliesSpeedWhilePaused() {
        let vm = makeVM()
        vm.playerState = .paused
        var settings = AppSettings()
        settings.setPlaybackSpeed(1.5, forChannelId: "UC-power")
        vm.updateSettings(settings)

        #expect(vm.settings.playbackSpeed == 1.5)
        #expect(vm.lastRequestedPlaybackRate == 1.5)
    }

    @Test("updateSettings applies effective speed before playback starts (ready/unstarted)")
    func appliesSpeedWhenUnstarted() {
        let vm = makeVM()
        vm.playerState = .unstarted
        var settings = AppSettings()
        settings.playbackSpeed = 1.25
        vm.updateSettings(settings)

        #expect(vm.lastRequestedPlaybackRate == 1.25)
    }

    @Test("updateSettings does not push a rate after the video ended")
    func skipsRateWhenEnded() {
        let vm = makeVM()
        vm.playerState = .ended
        var settings = AppSettings()
        settings.playbackSpeed = 1.75
        vm.updateSettings(settings)

        #expect(vm.settings.playbackSpeed == 1.75)
        #expect(vm.lastRequestedPlaybackRate == nil)
    }

    @Test("custom speed round-trips through Core helper and applies on TOS")
    func customSpeedApplies() {
        let vm = makeVM()
        vm.playerState = .paused
        var settings = AppSettings()
        let added = settings.addCustomPlaybackSpeed(1.333)
        #expect(added)
        #expect(settings.customPlaybackSpeeds == [1.33])
        settings.setPlaybackSpeed(1.33, forChannelId: "UC-power")
        vm.updateSettings(settings)

        #expect(vm.settings.playbackSpeed == 1.33)
        #expect(vm.lastRequestedPlaybackRate == 1.33)

        vm.applyPlaybackSpeed(1.33)
        #expect(vm.settings.playbackSpeed == 1.33)
        #expect(vm.lastRequestedPlaybackRate == 1.33)
    }

    @Test("DeArrow display title/thumbnail honor live deArrowEnabled toggle")
    func deArrowDisplayHonorsToggle() {
        let thumb = URL(string: "https://example.com/thumb.jpg")
        let vm = makeVM(videoId: "vid-de", title: "Raw Title", thumbnailURL: thumb)
        var settings = AppSettings()
        settings.deArrowEnabled = true
        vm.updateSettings(settings)
        vm.applyDeArrowBranding(
            DeArrowService.BrandingInfo(title: "Community Title", thumbnailTimestamp: 42.9))

        #expect(vm.displayTitle == "Community Title")
        #expect(vm.displayThumbnailURL?.absoluteString == "https://i.ytimg.com/vi/vid-de/42.jpg")

        settings.deArrowEnabled = false
        vm.updateSettings(settings)
        #expect(vm.displayTitle == "Raw Title")
        #expect(vm.displayThumbnailURL == thumb)
    }

    @Test("fatal TOS errors expose a user-facing message; non-fatal do not")
    func fatalErrorMessages() {
        #expect(TOSPlayerError.embeddingDisabled.fatalMessage != nil)
        #expect(TOSPlayerError.notFound.fatalMessage != nil)
        #expect(TOSPlayerError.webViewLoadFailed.fatalMessage != nil)
        #expect(TOSPlayerError.signInRequired.fatalMessage != nil)
        #expect(TOSPlayerError.iframeError(153).fatalMessage != nil)
        #expect(TOSPlayerError.iframeError(2).fatalMessage == nil)
    }
}
#endif
