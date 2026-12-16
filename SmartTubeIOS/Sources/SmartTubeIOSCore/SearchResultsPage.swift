import Foundation

// MARK: - SearchResultsPage

/// One page of YouTube search results split by result type.
///
/// The legacy `search(query:continuationToken:filter:)` API still returns a flat
/// `VideoGroup` for existing callers. New callers (Search 2.0) use
/// `searchAll(query:continuationToken:filter:)` to get videos, channels, playlists,
/// a continuation token and a did-you-mean correction together.
public struct SearchResultsPage: Sendable {
    public var videos: [Video]
    public var channels: [Channel]
    public var playlists: [PlaylistInfo]
    public var nextPageToken: String?
    public var didYouMean: String?

    public init(
        videos: [Video] = [],
        channels: [Channel] = [],
        playlists: [PlaylistInfo] = [],
        nextPageToken: String? = nil,
        didYouMean: String? = nil
    ) {
        self.videos = videos
        self.channels = channels
        self.playlists = playlists
        self.nextPageToken = nextPageToken
        self.didYouMean = didYouMean
    }
}
