import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Search 2.0 endpoint + parser

extension InnerTubeAPI {

    /// Searches YouTube and returns a typed page with videos, channels, playlists,
    /// continuation token and did-you-mean correction.
    /// The legacy `search(query:continuationToken:filter:)` remains unchanged for
    /// callers that only need videos.
    public func searchAll(
        query: String,
        continuationToken: String? = nil,
        filter: SearchFilter = .default
    ) async throws -> SearchResultsPage {
        var body = makeBody(client: webClientContext, continuationToken: continuationToken)
        if continuationToken == nil {
            body["query"] = query
            if let params = filter.encodedParams() {
                body["params"] = params
            }
        }
        let data = try await post(endpoint: "search", body: body)
        return try parseSearchResults(from: data, title: "Search: \(query)")
    }

    // MARK: - Testing hooks

    func parseSearchResultsForTesting(_ json: [String: Any], title: String? = nil) throws -> SearchResultsPage {
        try parseSearchResults(from: json, title: title)
    }

    func parseDidYouMeanForTesting(_ json: [String: Any]) -> String? {
        parseDidYouMean(from: json)
    }

    func parseSearchContinuationTokenForTesting(_ json: [String: Any]) -> String? {
        parseSearchContinuationToken(from: json)
    }

    // MARK: - Parser

    func parseSearchResults(from json: [String: Any], title: String?) throws -> SearchResultsPage {
        // Reuse the battle-tested video renderer walk (videos, Shorts lockups, lockups,
        // continuation token) and fill in the additional result types Search 2.0 adds.
        let group = try parseVideoGroup(from: json, title: title)

        var channels: [Channel] = []
        var channelIDs = Set<String>()
        var playlists: [PlaylistInfo] = []
        var playlistIDs = Set<String>()

        func addChannel(_ channel: Channel) {
            if channelIDs.insert(channel.id).inserted { channels.append(channel) }
        }
        func addPlaylist(_ playlist: PlaylistInfo) {
            if playlistIDs.insert(playlist.id).inserted { playlists.append(playlist) }
        }

        let channelRendererKeys = ["channelRenderer", "gridChannelRenderer", "compactChannelRenderer"]
        let playlistRendererKeys = ["playlistRenderer", "gridPlaylistRenderer", "compactPlaylistRenderer"]

        func walk(_ obj: Any, depth: Int = 0) {
            guard depth < 50 else { return }
            if let dict = obj as? [String: Any] {
                if let key = channelRendererKeys.first(where: { dict[$0] is [String: Any] }),
                    let renderer = dict[key] as? [String: Any]
                {
                    if let channel = parseChannelRenderer(renderer) { addChannel(channel) }
                    return
                }
                if let key = playlistRendererKeys.first(where: { dict[$0] is [String: Any] }),
                    let renderer = dict[key] as? [String: Any]
                {
                    if let playlist = parsePlaylistRenderer(renderer) { addPlaylist(playlist) }
                    return
                }
                if let lockup = dict["lockupViewModel"] as? [String: Any] {
                    if let playlist = parsePlaylistLockup(lockup) {
                        addPlaylist(playlist)
                        return
                    }
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }
        walk(json)

        let didYouMean = parseDidYouMean(from: json)
        let token = parseSearchContinuationToken(from: json) ?? group.nextPageToken
        tubeLog.notice(
            "parseSearchResults → \(group.videos.count, privacy: .public) videos, \(channels.count, privacy: .public) channels, \(playlists.count, privacy: .public) playlists, didYouMean=\(didYouMean != nil, privacy: .public), more=\(token != nil, privacy: .public)"
        )
        return SearchResultsPage(
            videos: group.videos,
            channels: channels,
            playlists: playlists,
            nextPageToken: token,
            didYouMean: didYouMean
        )
    }

    /// Extracts the corrected query from `didYouMeanRenderer` or
    /// `showingResultsForRenderer`. Handles both `correctedQuery` text objects
    /// (`runs` / `simpleText`) and nested `didYouMeanText` variants.
    func parseDidYouMean(from json: [String: Any]) -> String? {
        func clean(_ value: String?) -> String? {
            guard let value else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        func stripLabel(_ value: String) -> String? {
            var result = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let labels = [
                "did you mean:", "did you mean",
                "showing results for:", "showing results for",
            ]
            for label in labels where result.lowercased().hasPrefix(label) {
                result = String(result.dropFirst(label.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
            return clean(result)
        }

        func text(from value: Any?) -> String? {
            guard let value else { return nil }
            if let string = value as? String { return stripLabel(string) }
            guard let dict = value as? [String: Any] else { return nil }
            if let content = dict["content"] as? String { return stripLabel(content) }
            if let simple = dict["simpleText"] as? String { return stripLabel(simple) }
            if let runs = dict["runs"] as? [[String: Any]] {
                let joined = runs.compactMap { $0["text"] as? String }.joined()
                return stripLabel(joined)
            }
            return nil
        }

        func textFromRenderer(_ renderer: [String: Any]) -> String? {
            for key in ["correctedQuery", "didYouMean", "query", "correctedQueryText"] {
                if let candidate = text(from: renderer[key]) { return candidate }
            }
            // Some responses put the correction in `didYouMeanText` (optionally with a
            // "Did you mean:" prefix run); strip the label and use it as a fallback.
            if let candidate = text(from: renderer["didYouMeanText"]) { return candidate }
            if let candidate = text(from: renderer["showingResultsForText"]) {
                // `showingResultsForText` is usually only a label; keep only when it carries
                // more than the label itself (stripLabel already trimmed the label).
                return candidate
            }
            return nil
        }

        var result: String?
        func walk(_ obj: Any, depth: Int = 0) {
            guard result == nil, depth < 50 else { return }
            if let dict = obj as? [String: Any] {
                if let renderer = dict["didYouMeanRenderer"] as? [String: Any],
                    let found = textFromRenderer(renderer)
                {
                    result = found
                    return
                }
                if let renderer = dict["showingResultsForRenderer"] as? [String: Any],
                    let found = textFromRenderer(renderer)
                {
                    result = found
                    return
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }
        walk(json)
        return result
    }

    /// Extracts the continuation token from any `continuationItemRenderer` in a
    /// search response, tolerating the common command wrappers.
    func parseSearchContinuationToken(from json: [String: Any]) -> String? {
        func token(in container: [String: Any], depth: Int = 0) -> String? {
            guard depth < 10 else { return nil }
            if let command = container["continuationCommand"] as? [String: Any],
                let token = command["token"] as? String, !token.isEmpty
            {
                return token
            }
            if let endpoint = container["continuationEndpoint"] as? [String: Any],
                let found = token(in: endpoint, depth: depth + 1)
            {
                return found
            }
            if let next = container["nextContinuationData"] as? [String: Any],
                let token = next["continuation"] as? String, !token.isEmpty
            {
                return token
            }
            if let button = container["button"] as? [String: Any],
                let found = token(in: button, depth: depth + 1)
            {
                return found
            }
            if let commands = container["commands"] as? [[String: Any]] {
                for command in commands {
                    if let found = token(in: command, depth: depth + 1) { return found }
                }
            }
            return nil
        }

        var result: String?
        func walk(_ obj: Any, depth: Int = 0) {
            guard result == nil, depth < 60 else { return }
            if let dict = obj as? [String: Any] {
                if let item = dict["continuationItemRenderer"] as? [String: Any],
                    let found = token(in: item)
                {
                    result = found
                    return
                }
                if let next = dict["nextContinuationData"] as? [String: Any],
                    let found = next["continuation"] as? String, !found.isEmpty
                {
                    result = found
                    return
                }
                if let command = dict["continuationCommand"] as? [String: Any],
                    let found = command["token"] as? String, !found.isEmpty
                {
                    result = found
                    return
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }
        walk(json)
        return result
    }
}
