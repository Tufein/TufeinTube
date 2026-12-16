import Foundation

// MARK: - Playback speed & per-channel quality helpers (VX-06)

public enum PlaybackSpeedFormatter {
    public static func label(for speed: Double) -> String {
        if abs(speed - 1.0) < 0.001 { return "Normal (1×)" }
        return "\(number(speed))×"
    }

    public static func shortLabel(for speed: Double) -> String {
        if abs(speed - 1.0) < 0.001 { return "Normal" }
        return "\(number(speed))×"
    }

    private static func number(_ speed: Double) -> String {
        let rounded = (speed * 100).rounded() / 100
        if abs(rounded - rounded.rounded()) < 0.001 {
            return String(format: "%.0f", rounded)
        }
        if abs(rounded * 10 - (rounded * 10).rounded()) < 0.001 {
            return String(format: "%.1f", rounded)
        }
        return String(format: "%.2f", rounded)
    }
}

public extension AppSettings {
    /// Adds a user-defined speed after validating the 0.25×...3.0× range and
    /// deduplicating against built-ins and existing custom speeds.
    @discardableResult
    mutating func addCustomPlaybackSpeed(_ speed: Double) -> Bool {
        guard speed.isFinite, speed >= 0.25, speed <= 3.0 else { return false }
        let rounded = (speed * 100).rounded() / 100
        guard !Self.availableSpeeds.contains(where: { abs($0 - rounded) < 0.001 }) else { return false }
        guard !customPlaybackSpeeds.contains(where: { abs($0 - rounded) < 0.001 }) else { return false }
        customPlaybackSpeeds.append(rounded)
        customPlaybackSpeeds.sort()
        return true
    }

    @discardableResult
    mutating func removeCustomPlaybackSpeed(_ speed: Double) -> Bool {
        let before = customPlaybackSpeeds.count
        customPlaybackSpeeds.removeAll { abs($0 - speed) < 0.001 }
        return customPlaybackSpeeds.count != before
    }

    func isBuiltInPlaybackSpeed(_ speed: Double) -> Bool {
        Self.availableSpeeds.contains { abs($0 - speed) < 0.001 }
    }

    /// Effective preferred quality for a channel. Per-channel memory is only
    /// honoured when `rememberQualityPerChannel` is enabled.
    func preferredQuality(forChannelId channelId: String?) -> VideoQuality {
        guard rememberQualityPerChannel,
            let channelId, !channelId.isEmpty,
            let raw = channelPreferredQualities[channelId],
            let quality = VideoQuality(rawValue: raw)
        else { return preferredQuality }
        return quality
    }

    /// Records a per-channel quality override, keeping the dictionary clean.
    mutating func rememberQuality(_ quality: VideoQuality, forChannelId channelId: String?) {
        guard rememberQualityPerChannel, let channelId, !channelId.isEmpty else { return }
        channelPreferredQualities[channelId] = quality.rawValue
    }
}
