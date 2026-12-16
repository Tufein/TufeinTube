import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - PlaybackSpeedPolicyTests (VX-06)

@Suite("Custom speeds, per-channel speed & quality (VX-06)")
struct PlaybackSpeedPolicyTests {

    @Test("allAvailableSpeeds merges valid custom speeds sorted and deduplicated")
    func allAvailableSpeeds() {
        var settings = AppSettings()
        settings.customPlaybackSpeeds = [2.0, 1.3, 0.1, 4.0, 1.25, 1.3]
        let speeds = settings.allAvailableSpeeds
        #expect(speeds == speeds.sorted())
        #expect(Set(speeds).count == speeds.count)
        #expect(speeds.contains(1.3))
        #expect(speeds.contains(2.0))
        #expect(!speeds.contains(0.1))
        #expect(!speeds.contains(4.0))
        #expect(speeds.contains(1.0))
    }

    @Test("addCustomPlaybackSpeed validates range, rounds and deduplicates")
    func addCustomSpeed() {
        var settings = AppSettings()
        let addedFirst = settings.addCustomPlaybackSpeed(1.333)
        #expect(addedFirst)
        #expect(settings.customPlaybackSpeeds == [1.33])
        let duplicate = settings.addCustomPlaybackSpeed(1.33)
        #expect(duplicate == false)
        let builtIn = settings.addCustomPlaybackSpeed(1.0)
        #expect(builtIn == false)
        let tooLow = settings.addCustomPlaybackSpeed(0.2)
        #expect(tooLow == false)
        let tooHigh = settings.addCustomPlaybackSpeed(3.1)
        #expect(tooHigh == false)
        let nanResult = settings.addCustomPlaybackSpeed(.nan)
        #expect(nanResult == false)
        let addedSecond = settings.addCustomPlaybackSpeed(2.5)
        #expect(addedSecond)
        #expect(settings.customPlaybackSpeeds == [1.33, 2.5])
    }

    @Test("removeCustomPlaybackSpeed removes only the matching speed")
    func removeCustomSpeed() {
        var settings = AppSettings()
        settings.customPlaybackSpeeds = [1.33, 2.5]
        let removed = settings.removeCustomPlaybackSpeed(1.33)
        #expect(removed)
        #expect(settings.customPlaybackSpeeds == [2.5])
        let removedAgain = settings.removeCustomPlaybackSpeed(1.33)
        #expect(removedAgain == false)
        #expect(settings.isBuiltInPlaybackSpeed(1.5))
        #expect(!settings.isBuiltInPlaybackSpeed(2.5))
    }

    @Test("Speed labels format normal and custom rates")
    func speedLabels() {
        #expect(PlaybackSpeedFormatter.label(for: 1.0) == "Normal (1×)")
        #expect(PlaybackSpeedFormatter.label(for: 1.25) == "1.25×")
        #expect(PlaybackSpeedFormatter.label(for: 2.0) == "2×")
        #expect(PlaybackSpeedFormatter.shortLabel(for: 1.0) == "Normal")
        #expect(PlaybackSpeedFormatter.shortLabel(for: 1.5) == "1.5×")
    }

    @Test("Per-channel playback speed overrides global preference")
    func perChannelSpeed() {
        var settings = AppSettings()
        settings.playbackSpeed = 1.25
        #expect(settings.playbackSpeed(forChannelId: "ch1") == 1.25)
        settings.setPlaybackSpeed(1.75, forChannelId: "ch1")
        #expect(settings.playbackSpeed == 1.75)
        #expect(settings.playbackSpeed(forChannelId: "ch1") == 1.75)
        // Manual per-channel override survives a different global value.
        settings.playbackSpeed = 0.75
        #expect(settings.playbackSpeed(forChannelId: "ch1") == 1.75)
        #expect(settings.playbackSpeed(forChannelId: "ch2") == 0.75)
        // An invalid stored speed falls back to global.
        settings.channelPlaybackSpeeds["ch3"] = 9.0
        #expect(settings.playbackSpeed(forChannelId: "ch3") == 0.75)
    }

    @Test("Per-channel quality memory only applies when enabled")
    func perChannelQuality() {
        var settings = AppSettings()
        settings.preferredQuality = .q480
        settings.channelPreferredQualities["ch1"] = AppSettings.VideoQuality.q720.rawValue
        #expect(settings.preferredQuality(forChannelId: "ch1") == .q480)
        settings.rememberQualityPerChannel = true
        #expect(settings.preferredQuality(forChannelId: "ch1") == .q720)
        #expect(settings.preferredQuality(forChannelId: "ch2") == .q480)
        settings.rememberQuality(.q1080, forChannelId: "ch2")
        #expect(settings.channelPreferredQualities["ch2"] == "1080p")
        #expect(settings.preferredQuality(forChannelId: "ch2") == .q1080)
        settings.rememberQualityPerChannel = false
        settings.rememberQuality(.q360, forChannelId: "ch2")
        #expect(settings.channelPreferredQualities["ch2"] == "1080p")
    }
}
