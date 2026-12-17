import Foundation

// MARK: - ChannelContentFilter
//
// Pure client-side "Search in channel" matching over already-loaded channel
// Videos, Shorts, Live and Playlists. Foundation-only so the parser/store tests
// can cover matching without SwiftUI or network calls.

public enum ChannelContentFilter {

    /// Trims surrounding whitespace/newlines from the raw search field text.
    public static func trimmedQuery(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func filterVideos(_ videos: [Video], query: String) -> [Video] {
        let tokens = tokens(for: query)
        guard !tokens.isEmpty else { return videos }
        return videos.filter { matches(video: $0, tokens: tokens) }
    }

    public static func filterPlaylists(_ playlists: [PlaylistInfo], query: String) -> [PlaylistInfo] {
        let tokens = tokens(for: query)
        guard !tokens.isEmpty else { return playlists }
        return playlists.filter { matches(playlist: $0, tokens: tokens) }
    }

    public static func matches(video: Video, query: String) -> Bool {
        let tokens = tokens(for: query)
        guard !tokens.isEmpty else { return true }
        return matches(video: video, tokens: tokens)
    }

    public static func matches(playlist: PlaylistInfo, query: String) -> Bool {
        let tokens = tokens(for: query)
        guard !tokens.isEmpty else { return true }
        return matches(playlist: playlist, tokens: tokens)
    }

    // MARK: - Private

    private static func tokens(for query: String) -> [String] {
        let normalized = ContentFilterPolicy.normalize(query)
        guard !normalized.isEmpty else { return [] }
        return normalized.split(separator: " ").map(String.init)
    }

    private static func haystack(_ values: [String?]) -> String {
        ContentFilterPolicy.normalize(values.compactMap { $0 }.joined(separator: "\n"))
    }

    private static func matches(video: Video, tokens: [String]) -> Bool {
        let text = haystack([video.title, video.channelTitle, video.description])
        return tokens.allSatisfy { text.contains($0) }
    }

    private static func matches(playlist: PlaylistInfo, tokens: [String]) -> Bool {
        let text = haystack([playlist.title, playlist.description])
        return tokens.allSatisfy { text.contains($0) }
    }
}
