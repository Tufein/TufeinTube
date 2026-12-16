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
