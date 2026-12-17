import Foundation

// MARK: - Now Playing metadata helpers
//
// Pure Core values used by the iOS lock-screen / Control Center integration in
// PlaybackViewModel+NowPlaying.swift and TOSPlayerViewModel+NowPlaying.swift.
// Keeping the sanitisation and interval derivation here makes them testable
// without MediaPlayer or AVFoundation.

public struct NowPlayingSkipIntervals: Equatable, Sendable {
    public static let defaultBack: TimeInterval = 10
    public static let defaultForward: TimeInterval = 30
    public static let maximum: TimeInterval = 600

    public let backward: TimeInterval
    public let forward: TimeInterval

    public init(backward: TimeInterval, forward: TimeInterval) {
        self.backward = Self.sanitized(backward, fallback: Self.defaultBack)
        self.forward = Self.sanitized(forward, fallback: Self.defaultForward)
    }

    public init(settings: AppSettings) {
        self.init(
            backward: TimeInterval(settings.seekBackSeconds),
            forward: TimeInterval(settings.seekForwardSeconds))
    }

    private static func sanitized(_ value: TimeInterval, fallback: TimeInterval) -> TimeInterval {
        guard value.isFinite, value >= 1 else { return fallback }
        return min(value, maximum)
    }
}

public struct NowPlayingMetadata: Equatable, Sendable {
    public let title: String
    public let artist: String
    public let duration: TimeInterval?
    public let elapsed: TimeInterval
    public let playbackRate: Double
    public let defaultPlaybackRate: Double
    public let isLive: Bool
    public let assetURL: URL?
    public let externalContentIdentifier: String?

    public init(
        title: String,
        artist: String,
        duration: TimeInterval?,
        elapsed: TimeInterval,
        playbackRate: Double,
        defaultPlaybackRate: Double = 1.0,
        isLive: Bool,
        assetURL: URL? = nil,
        externalContentIdentifier: String? = nil
    ) {
        self.title = title
        self.artist = artist
        if let duration, duration.isFinite, duration > 0 {
            self.duration = duration
        } else {
            self.duration = nil
        }
        self.elapsed = elapsed.isFinite ? max(0, elapsed) : 0
        self.playbackRate = playbackRate.isFinite ? max(0, playbackRate) : 0
        self.defaultPlaybackRate =
            defaultPlaybackRate.isFinite && defaultPlaybackRate > 0 ? defaultPlaybackRate : 1.0
        self.isLive = isLive
        self.assetURL = assetURL
        self.externalContentIdentifier = externalContentIdentifier
    }

    /// Canonical watch URL for a video ID, used as the Now Playing asset URL.
    public static func watchURL(forVideoID videoID: String) -> URL? {
        guard !videoID.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.youtube.com"
        components.path = "/watch"
        components.queryItems = [URLQueryItem(name: "v", value: videoID)]
        return components.url
    }
}

// MARK: - Now Playing info dictionary

/// String keys of the dictionary produced by `NowPlayingMetadata.makeInfoDictionary()`.
///
/// Values mirror MediaPlayer's `MPMediaItemProperty*` / `MPNowPlayingInfoProperty*`
/// constants exactly; declaring them here keeps Core Foundation-only (no MediaPlayer
/// import) while letting both player extensions share one dictionary assembly and
/// hand the result to `MPNowPlayingInfoCenter` unchanged. Artwork is deliberately
/// absent: it needs UIKit (`MPMediaItemArtwork`) and stays in the player extensions,
/// which insert it under `MPMediaItemPropertyArtwork` themselves.
public enum NowPlayingInfoKey {
    public static let title = "title"
    public static let artist = "artist"
    public static let playbackDuration = "playbackDuration"
    public static let mediaType = "MPNowPlayingInfoPropertyMediaType"
    public static let isLiveStream = "MPNowPlayingInfoPropertyIsLiveStream"
    public static let elapsedPlaybackTime = "MPNowPlayingInfoPropertyElapsedPlaybackTime"
    public static let playbackRate = "MPNowPlayingInfoPropertyPlaybackRate"
    public static let defaultPlaybackRate = "MPNowPlayingInfoPropertyDefaultPlaybackRate"
    public static let assetURL = "MPNowPlayingInfoPropertyAssetURL"
    public static let externalContentIdentifier = "MPNowPlayingInfoPropertyExternalContentIdentifier"

    /// Raw value of `MPNowPlayingInfoMediaType.video` (none = 0, audio = 1, video = 2).
    public static let mediaTypeVideoRawValue = 2
}

extension NowPlayingMetadata {

    /// Builds the `MPNowPlayingInfoCenter` info dictionary for this metadata.
    ///
    /// Reproduces the dictionary both player extensions used to assemble inline:
    /// title/artist/media-type/live/elapsed/rate/default-rate always present, plus
    /// playback duration, asset URL and external content identifier only when set.
    /// Artwork is not included (platform-side, see `NowPlayingInfoKey`).
    public func makeInfoDictionary() -> [String: Any] {
        var info: [String: Any] = [
            NowPlayingInfoKey.title: title,
            NowPlayingInfoKey.artist: artist,
            NowPlayingInfoKey.mediaType: NSNumber(value: NowPlayingInfoKey.mediaTypeVideoRawValue),
            NowPlayingInfoKey.isLiveStream: NSNumber(value: isLive),
            NowPlayingInfoKey.elapsedPlaybackTime: NSNumber(value: elapsed),
            NowPlayingInfoKey.playbackRate: NSNumber(value: playbackRate),
            NowPlayingInfoKey.defaultPlaybackRate: NSNumber(value: defaultPlaybackRate),
        ]
        if let duration {
            info[NowPlayingInfoKey.playbackDuration] = NSNumber(value: duration)
        }
        if let assetURL {
            info[NowPlayingInfoKey.assetURL] = assetURL as NSURL
        }
        if let externalContentIdentifier {
            info[NowPlayingInfoKey.externalContentIdentifier] = externalContentIdentifier
        }
        return info
    }

    /// Patches the playback-state values into an existing info dictionary, matching
    /// the `updateNowPlayingPlayback()` behaviour both extensions previously inlined:
    /// elapsed clamped to zero or above, rate stored as given (callers pass 0 while
    /// paused), default rate 1.0. Other keys (including artwork) are left untouched.
    public static func applyPlaybackInfo(
        elapsed: TimeInterval,
        playbackRate: Double,
        to info: inout [String: Any]
    ) {
        info[NowPlayingInfoKey.elapsedPlaybackTime] = NSNumber(value: max(0, elapsed))
        info[NowPlayingInfoKey.playbackRate] = NSNumber(value: playbackRate)
        info[NowPlayingInfoKey.defaultPlaybackRate] = NSNumber(value: 1.0)
    }
}
