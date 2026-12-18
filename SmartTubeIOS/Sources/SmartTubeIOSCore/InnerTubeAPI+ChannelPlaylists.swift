import Foundation
import os

// MARK: - Channel playlists

extension InnerTubeAPI {

    /// Parses one `lockupViewModel` playlist renderer into a `PlaylistInfo`.
    /// Shared by the channel Playlists tab and Search 2.0 result parsing.
    func parsePlaylistLockup(_ lockup: [String: Any]) -> PlaylistInfo? {
        guard (lockup["contentType"] as? String) == "LOCKUP_CONTENT_TYPE_PLAYLIST" else { return nil }
        var playlistId = lockup["contentId"] as? String
        if playlistId == nil,
            let context = lockup["rendererContext"] as? [String: Any],
            let commandContext = context["commandContext"] as? [String: Any],
            let onTap = commandContext["onTap"] as? [String: Any],
            let command = onTap["innertubeCommand"] as? [String: Any],
            let browse = command["browseEndpoint"] as? [String: Any]
        {
            playlistId = browse["browseId"] as? String
        }
        guard var id = playlistId, !id.isEmpty else { return nil }
        if id.hasPrefix("VL"), id.count > 2 { id.removeFirst(2) }
        let meta = (lockup["metadata"] as? [String: Any])?["lockupMetadataViewModel"] as? [String: Any]
        let title: String = {
            guard let titleDict = meta?["title"] as? [String: Any] else { return "" }
            return titleDict["content"] as? String ?? extractText(titleDict) ?? ""
        }()
        let imageDict = lockup["contentImage"] as? [String: Any]
        let collection = imageDict?["collectionThumbnailViewModel"] as? [String: Any]
        let primary = collection?["primaryThumbnail"] as? [String: Any]
        let thumbVM =
            (primary?["thumbnailViewModel"] as? [String: Any])
            ?? (imageDict?["thumbnailViewModel"] as? [String: Any])
        let sources = (thumbVM?["image"] as? [String: Any])?["sources"] as? [[String: Any]]
        let thumbs = (thumbVM?["image"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let rawThumb = (sources?.last?["url"] as? String) ?? (thumbs?.last?["url"] as? String)
        let thumbURL = rawThumb.flatMap { URL(string: $0) }
        var videoCount: Int?
        if let overlays = thumbVM?["overlays"] as? [[String: Any]] {
            outer: for overlay in overlays {
                let badgeVM = overlay["thumbnailOverlayBadgeViewModel"] as? [String: Any]
                let badges = badgeVM?["thumbnailBadges"] as? [[String: Any]] ?? []
                for badge in badges {
                    guard let text = (badge["thumbnailBadgeViewModel"] as? [String: Any])?["text"] as? String,
                        let count = extractNumber(text)
                    else { continue }
                    videoCount = count
                    break outer
                }
            }
        }
        return PlaylistInfo(id: id, title: title, videoCount: videoCount, thumbnailURL: thumbURL)
    }
}
