import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Social interaction endpoints (like/dislike, next, comments)

extension InnerTubeAPI {

    // MARK: - Like / Dislike

    /// Sends a like for the given video (requires authentication).
    /// Mirrors Android's `LikeDislikePresenter` → `PostVideoAction.LIKE`.
    public func like(videoId: String) async throws {
        var body = makeBody(client: tvClientContext)
        body["target"] = ["videoId": videoId]
        _ = try await postTV(endpoint: "like/like", body: body)
    }

    /// Sends a dislike for the given video (requires authentication).
    /// Mirrors Android's `LikeDislikePresenter` → `PostVideoAction.DISLIKE`.
    public func dislike(videoId: String) async throws {
        var body = makeBody(client: tvClientContext)
        body["target"] = ["videoId": videoId]
        _ = try await postTV(endpoint: "like/dislike", body: body)
    }

    /// Removes any existing like or dislike for the given video (requires authentication).
    /// Mirrors Android's `LikeDislikePresenter` → `PostVideoAction.REMOVE_LIKE`.
    public func removeLike(videoId: String) async throws {
        var body = makeBody(client: tvClientContext)
        body["target"] = ["videoId": videoId]
        _ = try await postTV(endpoint: "like/removelike", body: body)
    }

    /// Subscribes to a channel (requires authentication).
    /// Mirrors Android's SubscribePresenter → `subscription/subscribe`.
    /// Verified request shape (YouTube.js SubscribeEndpoint, 2026): `{ channelIds: [UC…] }`.
    public func subscribe(channelId: String) async throws {
        var body = makeBody(client: tvClientContext)
        body["channelIds"] = [channelId]
        _ = try await postTV(endpoint: "subscription/subscribe", body: body)
        tubeLog.notice("subscribe channelId=\(channelId, privacy: .public)")
    }

    /// Unsubscribes from a channel (requires authentication).
    /// Mirrors Android's SubscribePresenter → `subscription/unsubscribe`.
    public func unsubscribe(channelId: String) async throws {
        var body = makeBody(client: tvClientContext)
        body["channelIds"] = [channelId]
        _ = try await postTV(endpoint: "subscription/unsubscribe", body: body)
        tubeLog.notice("unsubscribe channelId=\(channelId, privacy: .public)")
    }

    /// Adds a video to the authenticated user's Watch Later playlist (id "WL").
    /// Uses the TVHTML5 client's `browse_edit_playlist` endpoint with ACTION_ADD_VIDEO,
    /// mirroring the Android SmartTube `PlaylistPresenter` → `ACTION_ADD_VIDEO` flow.
    /// Requires authentication.
    ///
    /// Returns the new entry's `setVideoId` when the response carries one
    /// (`playlistEditResults[].playlistEditVideoAddedResultData.setVideoId`), so a video shown
    /// in the Watch Later list before YouTube's index catches up can still be removed (#157).
    @discardableResult
    public func addToWatchLater(videoId: String) async throws -> String? {
        var body = makeBody(client: tvClientContext)
        body["playlistId"] = "WL"
        body["actions"] = [["addedVideoId": videoId, "action": "ACTION_ADD_VIDEO"]]
        let response = try await postTV(endpoint: "browse/edit_playlist", body: body)
        let setVideoId = Self.findPlaylistEntryToken(in: response)
        tubeLog.notice(
            "addToWatchLater videoId=\(videoId, privacy: .public) setVideoId=\(setVideoId ?? "nil", privacy: .public)")
        return setVideoId
    }

    /// Removes a video from the authenticated user's Watch Later playlist (id \"WL\").
    ///
    /// Unlike `addToWatchLater` (which only needs the video ID), removal is keyed by
    /// `setVideoId` — the playlist-entry token from that video's `playlistVideoRenderer`
    /// (see `parsePlaylistVideoRenderer` in InnerTubeAPI+VideoRenderers.swift). A playlist
    /// can hold the same video more than once, so InnerTube's `ACTION_REMOVE_VIDEO` removes
    /// a specific *entry*, not "any entry with this video ID" — sending the raw video ID
    /// under a `removedVideoId` key (the previous behavior, #122) is not a field this action
    /// recognizes and the removal silently fails.
    /// Requires authentication.
    public func removeFromWatchLater(setVideoId: String) async throws {
        var body = makeBody(client: tvClientContext)
        body["playlistId"] = "WL"
        body["actions"] = [["setVideoId": setVideoId, "action": "ACTION_REMOVE_VIDEO"]]
        _ = try await postTV(endpoint: "browse/edit_playlist", body: body)
        tubeLog.notice("removeFromWatchLater setVideoId=\(setVideoId, privacy: .public)")
    }

    /// Adds a video to an arbitrary user playlist (#8). Same mechanics as `addToWatchLater`,
    /// generalized to any `playlistId` from `fetchUserPlaylists()`.
    /// Requires authentication.
    public func addToPlaylist(playlistId: String, videoId: String) async throws {
        var body = makeBody(client: tvClientContext)
        body["playlistId"] = playlistId
        body["actions"] = [["addedVideoId": videoId, "action": "ACTION_ADD_VIDEO"]]
        _ = try await postTV(endpoint: "browse/edit_playlist", body: body)
        tubeLog.notice("addToPlaylist playlistId=\(playlistId, privacy: .public) videoId=\(videoId, privacy: .public)")
    }

    /// Adds multiple videos to a user playlist in one `browse/edit_playlist` request
    /// carrying one `ACTION_ADD_VIDEO` action per video (order preserved, duplicates
    /// dropped). Used by multi-video playlist pickers and "Save queue as playlist"-style
    /// flows. Requires authentication.
    public func addToPlaylist(playlistId: String, videoIds: [String]) async throws {
        let uniqueIds = PlaylistDraftBuilder.deduplicatedVideoIds(videoIds)
        guard !uniqueIds.isEmpty else { return }
        var body = makeBody(client: tvClientContext)
        body["playlistId"] = playlistId
        body["actions"] = uniqueIds.map { ["addedVideoId": $0, "action": "ACTION_ADD_VIDEO"] }
        _ = try await postTV(endpoint: "browse/edit_playlist", body: body)
        tubeLog.notice(
            "addToPlaylist playlistId=\(playlistId, privacy: .public) videoIds=\(uniqueIds.count, privacy: .public)"
        )
    }

    /// Removes a video from an arbitrary user playlist (#8). Same mechanics as
    /// `removeFromWatchLater` — keyed by `setVideoId`, not the raw video ID (see that
    /// function's doc comment for why).
    /// Requires authentication.
    public func removeFromPlaylist(playlistId: String, setVideoId: String) async throws {
        var body = makeBody(client: tvClientContext)
        body["playlistId"] = playlistId
        body["actions"] = [["setVideoId": setVideoId, "action": "ACTION_REMOVE_VIDEO"]]
        _ = try await postTV(endpoint: "browse/edit_playlist", body: body)
        tubeLog.notice(
            "removeFromPlaylist playlistId=\(playlistId, privacy: .public) setVideoId=\(setVideoId, privacy: .public)"
        )
    }

    /// Sends a feed feedback signal to YouTube.
    /// Used for "Not interested", "Don't like this video", and "Don't recommend channel" —
    /// all three actions share this endpoint and differ only in their `feedbackToken`.
    /// Tokens are parsed from `videoRenderer.menu.menuRenderer.items` in the feed response.
    /// Requires authentication.
    public func sendFeedback(token: String) async throws {
        var body = makeBody(client: tvClientContext)
        body["feedbackTokens"] = [token]
        _ = try await postTV(endpoint: "feedback", body: body)
        tubeLog.notice("sendFeedback token=\(token.prefix(20), privacy: .public)…")
    }

    /// Sends a feed feedback signal when no pre-fetched token is available.
    ///
    /// The TV client home feed omits per-video feedback menu items, so
    /// `Video.notInterestedToken` / `dontLikeToken` / `hideChannelToken` are `nil`
    /// for authenticated home-feed results. This method fetches the token on-demand
    /// via a WEB client `/next` request for the given video, then calls `sendFeedback`.
    ///
    /// - Parameters:
    ///   - videoId: The YouTube video ID to act on.
    ///   - iconType: The InnerTube icon type string identifying the action:
    ///     `"NOT_INTERESTED"`, `"DISLIKE"`, or `"BLOCK_CHANNEL"`.
    ///
    /// If YouTube's response does not include a matching token, the method returns
    /// silently (it logs a warning but does not throw) so the caller's hide-from-feed
    /// notification can still be posted.
    public func sendFeedbackForVideo(videoId: String, iconType: String) async throws {
        var body = makeBody(client: webClientContext)
        body["videoId"] = videoId
        let nextData = try await post(endpoint: "next", body: body)
        guard let token = parseFeedbackToken(iconType: iconType, from: nextData) else {
            tubeLog.warning(
                "sendFeedbackForVideo: no \(iconType, privacy: .public) token in /next for videoId=\(videoId, privacy: .public)"
            )
            return
        }
        try await sendFeedback(token: token)
    }

    /// Walks a `/next` (WEB) response and returns the first `feedbackEndpoint` token
    /// whose `menuServiceItemRenderer.icon.iconType` matches `iconType`.
    private func parseFeedbackToken(iconType: String, from json: [String: Any]) -> String? {
        var found: String? = nil
        func walk(_ obj: Any, depth: Int = 0) {
            guard found == nil, depth < 50 else { return }
            if let dict = obj as? [String: Any] {
                if let svc = dict["menuServiceItemRenderer"] as? [String: Any],
                    let endpoint = svc["serviceEndpoint"] as? [String: Any],
                    let token = (endpoint["feedbackEndpoint"] as? [String: Any])?["feedbackToken"] as? String,
                    let type = (svc["icon"] as? [String: Any])?["iconType"] as? String,
                    type == iconType
                {
                    found = token
                    return
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }
        walk(json)
        return found
    }

    // MARK: - Next (related videos / SuggestionsController equivalent)

    /// Fetches related/suggested videos and the current like status for a video.
    /// When authenticated, uses TVHTML5 on youtubei.googleapis.com so the Bearer
    /// token is accepted and the response includes the user's current like state.
    /// Without auth, falls back to the WEB client (like status will be .none).
    /// Mirrors Android's SuggestionsController + LikeDislikePresenter.
    public func fetchNextInfo(videoId: String) async throws -> NextInfo {
        let isAuth = authToken != nil
        var tvBody = makeBody(client: isAuth ? tvClientContext : webClientContext)
        tvBody["videoId"] = videoId

        if isAuth {
            // TV client (/next) returns like status + related but omits
            // engagementPanels (where chapters live). Make a second sequential
            // WEB /next call to extract chapters — no auth needed.
            // (async let cannot be used here: [String:Any] is not Sendable in Swift 6.)
            var webBody = makeBody(client: webClientContext)
            webBody["videoId"] = videoId
            let tvData = try await postTV(endpoint: "next", body: tvBody)
            let webData = try await post(endpoint: "next", body: webBody)
            let videos = parseRelatedVideos(from: webData)  // WEB client has compactVideoRenderer; TV client does not
            let status = parseLikeStatus(from: tvData)
            let chapters = parseChapters(from: webData)
            let meta = parseWatchMetadata(from: webData)
            let liveInfo = parseLiveStreamInfo(from: webData) ?? parseLiveStreamInfo(from: tvData)
            let liveChatContinuation =
                parseLiveChatContinuation(from: webData) ?? parseLiveChatContinuation(from: tvData)
            tubeLog.notice(
                "fetchNextInfo (auth) → related=\(videos.count, privacy: .public) chapters=\(chapters.count, privacy: .public) live=\(liveInfo?.isLive ?? false, privacy: .public) chat=\(liveChatContinuation != nil, privacy: .public)"
            )
            return NextInfo(
                relatedVideos: videos, likeStatus: status, chapters: chapters,
                viewCountText: meta.viewCountText, shortDescription: meta.shortDescription,
                publishedTimeText: meta.publishedTimeText, ownerAvatarURL: meta.ownerAvatarURL,
                likeCountText: meta.likeCountText, ownerSubscriberCountText: meta.ownerSubscriberCountText,
                isChannelSubscribed: meta.isChannelSubscribed,
                liveStreamInfo: liveInfo, liveChatContinuation: liveChatContinuation
            )
        } else {
            let data = try await post(endpoint: "next", body: tvBody)
            let videos = parseRelatedVideos(from: data)
            let chapters = parseChapters(from: data)
            let meta = parseWatchMetadata(from: data)
            let liveInfo = parseLiveStreamInfo(from: data)
            let liveChatContinuation = parseLiveChatContinuation(from: data)
            tubeLog.notice(
                "fetchNextInfo (anon) → related=\(videos.count, privacy: .public) chapters=\(chapters.count, privacy: .public) live=\(liveInfo?.isLive ?? false, privacy: .public) chat=\(liveChatContinuation != nil, privacy: .public)"
            )
            return NextInfo(
                relatedVideos: videos, likeStatus: .none, chapters: chapters,
                viewCountText: meta.viewCountText, shortDescription: meta.shortDescription,
                publishedTimeText: meta.publishedTimeText, ownerAvatarURL: meta.ownerAvatarURL,
                likeCountText: meta.likeCountText, ownerSubscriberCountText: meta.ownerSubscriberCountText,
                isChannelSubscribed: meta.isChannelSubscribed,
                liveStreamInfo: liveInfo, liveChatContinuation: liveChatContinuation
            )
        }
    }

    // MARK: - Comments

    // MARK: - Watch metadata value

    /// Verified fields from the live `/next` response (see parseWatchMetadata).
    private struct WatchMetadata {
        var viewCountText: String?
        var shortDescription: String?
        var publishedTimeText: String?
        var ownerAvatarURL: URL?
        var ownerSubscriberCountText: String?
        var likeCountText: String?
        var isChannelSubscribed: Bool?
    }

    /// Extracts the like count title ("19M") from a WEB `/next` like button view model.
    /// Shape (verified live 2026): `segmentedLikeDislikeButtonViewModel.likeButtonViewModel.
    /// likeButtonViewModel.toggleButtonViewModel.toggleButtonViewModel.defaultButtonViewModel.
    /// buttonViewModel.{iconName: "LIKE", title: "19M"}`. Depth-capped search tolerates the
    /// redundant nesting and returns only a title containing digits (never "Like").
    private func extractLikeButtonTitle(from json: [String: Any]) -> String? {
        var found: String? = nil
        func search(_ obj: Any, depth: Int) {
            guard found == nil, depth < 16 else { return }
            if let dict = obj as? [String: Any] {
                if let button = dict["buttonViewModel"] as? [String: Any],
                    let icon = button["iconName"] as? String, icon.hasPrefix("LIKE"),
                    let title = button["title"] as? String,
                    title.rangeOfCharacter(from: .decimalDigits) != nil
                {
                    found = title
                    return
                }
                for value in dict.values { search(value, depth: depth + 1) }
            } else if let array = obj as? [Any] {
                for item in array { search(item, depth: depth + 1) }
            }
        }
        if let segmented = json["segmentedLikeDislikeButtonViewModel"] {
            search(segmented, depth: 0)
        }
        if found == nil { search(json, depth: 0) }
        return found
    }

    /// Fetches the first page of top-level comments for a video.
    /// Uses the WEB client: calls `/next` with the videoId to extract the comments
    /// continuation token (and the Top/Newest sort tokens) from `engagementPanels`,
    /// then fetches comments. Returns an empty page when comments are disabled.
    public func fetchCommentsPage(videoId: String, sort: CommentSort? = nil) async throws -> CommentsPage {
        var body = makeBody(client: webClientContext)
        body["videoId"] = videoId
        let nextData = try await post(endpoint: "next", body: body)
        let sortTokens = parseCommentSortTokens(from: nextData)
        let availableSorts = CommentSort.allCases.filter { sortTokens[$0] != nil }
        let requested = sort ?? .top
        let token =
            sortTokens[requested]
            ?? sortTokens[.top]
            ?? parseCommentsContinuationToken(from: nextData)
        guard let token else {
            tubeLog.notice("fetchCommentsPage: no comments token for videoId=\(videoId, privacy: .public)")
            return CommentsPage(comments: [], nextPageToken: nil, availableSorts: availableSorts)
        }
        let page = try await fetchCommentsPage(continuationToken: token)
        tubeLog.notice(
            "fetchCommentsPage videoId=\(videoId, privacy: .public) sort=\(requested.rawValue, privacy: .public) → \(page.comments.count, privacy: .public) comments, more=\(page.nextPageToken != nil, privacy: .public)"
        )
        return CommentsPage(
            comments: page.comments, nextPageToken: page.nextPageToken, availableSorts: availableSorts)
    }

    /// Fetches the next page of top-level comments using a token returned by the
    /// previous page. Works with both `reloadContinuationItemsCommand` and
    /// `appendContinuationItemsAction` response shapes.
    public func fetchCommentsPage(continuationToken: String) async throws -> CommentsPage {
        let body = makeBody(client: webClientContext, continuationToken: continuationToken)
        let data = try await post(endpoint: "next", body: body)
        let replyTokens = parseCommentReplyTokens(from: data)
        let replyParams = parseCommentReplyParams(from: data)
        let comments = parseComments(from: data, replyTokens: replyTokens, replyParams: replyParams)
        let commentsWithVotes = await applyingTVCommentVotes(to: comments, continuationToken: continuationToken)
        let nextToken = parseCommentsNextPageToken(from: data)
        return CommentsPage(comments: commentsWithVotes, nextPageToken: nextToken)
    }

    /// Posts a top-level comment (requires authentication).
    /// `createCommentParams` is built locally as protobuf
    /// `{2: videoId, 5: {1: 0}, 10: 7}` — the same shape YouTube's composer sends.
    public func postComment(videoId: String, text: String) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw APIError.unavailable("Enter a comment first.") }
        var body = makeBody(client: tvClientContext)
        body["createCommentParams"] = Self.createCommentParams(videoId: videoId, commentId: nil)
        body["commentText"] = trimmed
        let data = try await postTV(endpoint: "comment/create_comment", body: body)
        if data["error"] != nil { throw APIError.unavailable("YouTube refused the comment.") }
        tubeLog.notice("postComment videoId=\(videoId, privacy: .public) chars=\(trimmed.count, privacy: .public)")
    }

    /// Posts a reply (requires authentication). Prefers the server-supplied
    /// `createReplyParams` (`comment/create_comment_reply`); falls back to locally
    /// built params (`{2: videoId, 4: parentId, 5: {1: 0}, 10: 7}`) sent to
    /// `comment/create_comment`, mirroring youtube.com's older reply box.
    public func postReply(
        videoId: String, parentCommentId: String, text: String, replyParams: String?
    ) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw APIError.unavailable("Enter a reply first.") }
        var body = makeBody(client: tvClientContext)
        body["commentText"] = trimmed
        let endpoint: String
        if let replyParams, !replyParams.isEmpty {
            body["createReplyParams"] = replyParams
            endpoint = "comment/create_comment_reply"
        } else {
            body["createCommentParams"] = Self.createCommentParams(videoId: videoId, commentId: parentCommentId)
            endpoint = "comment/create_comment"
        }
        let data = try await postTV(endpoint: endpoint, body: body)
        if data["error"] != nil { throw APIError.unavailable("YouTube refused the reply.") }
        tubeLog.notice(
            "postReply parent=\(parentCommentId, privacy: .public) endpoint=\(endpoint, privacy: .public)"
        )
    }

    /// Builds the protobuf `createCommentParams` token: `{2: videoId, [4: commentId],
    /// 5: {1: 0}, 10: 7}`, base64-encoded with `=` → `%3D` (verified against the
    /// composer command shape used by youtube.com / OmegaTube).
    nonisolated static func createCommentParams(videoId: String, commentId: String?) -> String {
        func appendVarint(_ value: UInt64, to data: inout Data) {
            var v = value
            while v >= 0x80 {
                data.append(UInt8((v & 0x7f) | 0x80))
                v >>= 7
            }
            data.append(UInt8(v))
        }
        func appendVarintField(_ field: Int, _ value: UInt64, to data: inout Data) {
            appendVarint(UInt64(field) << 3, to: &data)
            appendVarint(value, to: &data)
        }
        func appendStringField(_ field: Int, _ value: String, to data: inout Data) {
            let bytes = Array(value.utf8)
            appendVarint((UInt64(field) << 3) | 2, to: &data)
            appendVarint(UInt64(bytes.count), to: &data)
            data.append(contentsOf: bytes)
        }
        var data = Data()
        appendStringField(2, videoId, to: &data)
        if let commentId, !commentId.isEmpty {
            appendStringField(4, commentId, to: &data)
        }
        var inner = Data()
        appendVarintField(1, 0, to: &inner)
        appendVarint((5 << 3) | 2, to: &data)
        appendVarint(UInt64(inner.count), to: &data)
        data.append(inner)
        appendVarintField(10, 7, to: &data)
        return data.base64EncodedString().replacingOccurrences(of: "=", with: "%3D")
    }

    /// Likes or unlikes a comment (requires authentication).
    /// YouTube's comment toolbar uses `comment/perform_comment_action` with an opaque
    /// protobuf action string: `{1: type (5=like), 2: 2, 3: commentId, 5: videoId,
    /// 6: 0, 7: undo, 23: " "}`, base64 encoded with `=` → `%3D`. Shape mirrored from
    /// the WEB toolbar command (also used by OmegaTube's account client).
    public func setCommentLiked(videoId: String, commentId: String, liked: Bool) async throws {
        try await performCommentAction(videoId: videoId, commentId: commentId, actionType: 5, undo: !liked)
        tubeLog.notice(
            "setCommentLiked commentId=\(commentId, privacy: .public) liked=\(liked, privacy: .public)")
    }

    /// Dislikes or undislike a comment (requires authentication). Same
    /// `perform_comment_action` channel with action type 4 (toolbar dislike).
    public func setCommentDisliked(videoId: String, commentId: String, disliked: Bool) async throws {
        try await performCommentAction(videoId: videoId, commentId: commentId, actionType: 4, undo: !disliked)
        tubeLog.notice(
            "setCommentDisliked commentId=\(commentId, privacy: .public) disliked=\(disliked, privacy: .public)")
    }

    private func performCommentAction(
        videoId: String, commentId: String, actionType: Int, undo: Bool
    ) async throws {
        let actionParam = Self.commentActionParams(
            actionType: actionType, undo: undo, videoId: videoId, commentId: commentId)
        var body = makeBody(client: tvClientContext)
        body["actions"] = [actionParam]
        let data = try await postTV(endpoint: "comment/perform_comment_action", body: body)
        if let results = data["actionResults"] as? [[String: Any]],
            let status = results.first?["status"] as? String,
            status != "STATUS_SUCCEEDED"
        {
            throw APIError.unavailable("YouTube refused the comment action (\(status)).")
        }
    }

    /// Builds the protobuf action parameter for `comment/perform_comment_action`.
    nonisolated static func commentActionParams(
        actionType: Int, undo: Bool, videoId: String, commentId: String
    ) -> String {
        func appendVarint(_ value: UInt64, to data: inout Data) {
            var v = value
            while v >= 0x80 {
                data.append(UInt8((v & 0x7f) | 0x80))
                v >>= 7
            }
            data.append(UInt8(v))
        }
        func appendVarintField(_ field: Int, _ value: UInt64, to data: inout Data) {
            appendVarint(UInt64(field) << 3, to: &data)
            appendVarint(value, to: &data)
        }
        func appendStringField(_ field: Int, _ value: String, to data: inout Data) {
            let bytes = Array(value.utf8)
            appendVarint((UInt64(field) << 3) | 2, to: &data)
            appendVarint(UInt64(bytes.count), to: &data)
            data.append(contentsOf: bytes)
        }
        var data = Data()
        appendVarintField(1, UInt64(actionType), to: &data)
        appendVarintField(2, 2, to: &data)
        appendStringField(3, commentId, to: &data)
        appendStringField(5, videoId, to: &data)
        appendVarintField(6, 0, to: &data)
        appendVarintField(7, undo ? 1 : 0, to: &data)
        appendStringField(23, " ", to: &data)
        return data.base64EncodedString().replacingOccurrences(of: "=", with: "%3D")
    }

    /// Backwards-compatible first-page fetch (used by older call sites/tests).
    public func fetchComments(videoId: String) async throws -> [Comment] {
        try await fetchCommentsPage(videoId: videoId).comments
    }

    /// Testing hook: exposes the otherwise-private pagination token parser.
    func parseCommentsNextPageTokenForTesting(_ json: [String: Any]) -> String? {
        parseCommentsNextPageToken(from: json)
    }

    /// Testing hooks for reply-token extraction and entity parsing.
    func parseCommentSortTokensForTesting(_ json: [String: Any]) -> [CommentSort: String] {
        parseCommentSortTokens(from: json)
    }

    func parseCommentReplyTokensForTesting(_ json: [String: Any]) -> [String: String] {
        parseCommentReplyTokens(from: json)
    }

    func parseCommentsForTesting(_ json: [String: Any], replyTokens: [String: String]) -> [Comment] {
        parseComments(from: json, replyTokens: replyTokens)
    }

    func parseCommentReplyParamsForTesting(_ json: [String: Any]) -> [String: String] {
        parseCommentReplyParams(from: json)
    }

    // MARK: - Watch metadata (real `/next` response)

    /// Authoritative metadata for the CURRENT video from the WEB `/next` response.
    /// Verified against a live 2026 response: `videoPrimaryInfoRenderer.viewCount.
    /// videoViewCountRenderer.{shortViewCount,viewCount}`, `dateText`,
    /// `videoSecondaryInfoRenderer.{description,owner...}`.
    private func parseWatchMetadata(from json: [String: Any]) -> WatchMetadata {
        var result = WatchMetadata()
        func walk(_ obj: Any, depth: Int = 0) {
            guard depth < 50 else { return }
            if let dict = obj as? [String: Any] {
                if result.viewCountText == nil,
                    let vc = dict["videoViewCountRenderer"] as? [String: Any]
                {
                    let short = (vc["shortViewCount"] as? [String: Any]).flatMap { extractText($0) }
                    let full = (vc["viewCount"] as? [String: Any]).flatMap { extractText($0) }
                    result.viewCountText = [short, full].compactMap { $0 }.first { !$0.isEmpty }
                }
                if result.publishedTimeText == nil,
                    let primary = dict["videoPrimaryInfoRenderer"] as? [String: Any]
                {
                    // Verified on a live 2026 response: relativeDateText.simpleText
                    // = "17 years ago", dateText.simpleText = "Oct 24, 2009".
                    let relative = (primary["relativeDateText"] as? [String: Any])
                        .flatMap { extractText($0) }
                    let absolute = (primary["dateText"] as? [String: Any])
                        .flatMap { extractText($0) }
                    result.publishedTimeText = [relative, absolute]
                        .compactMap { $0 }
                        .first { !$0.isEmpty }
                }
                if let secondary = dict["videoSecondaryInfoRenderer"] as? [String: Any] {
                    if result.shortDescription == nil {
                        let desc = (secondary["description"] as? [String: Any]).flatMap { extractText($0) }
                        let attributed =
                            (secondary["attributedDescription"] as? [String: Any])?["content"]
                            as? String
                        result.shortDescription = [desc, attributed].compactMap { $0 }.first { !$0.isEmpty }
                    }
                    if let owner = (secondary["owner"] as? [String: Any])?["videoOwnerRenderer"]
                        as? [String: Any]
                    {
                        if result.ownerAvatarURL == nil,
                            let thumbs = (owner["thumbnail"] as? [String: Any])?["thumbnails"]
                                as? [[String: Any]],
                            let raw = thumbs.last?["url"] as? String
                        {
                            result.ownerAvatarURL = URL(string: raw.hasPrefix("//") ? "https:\(raw)" : raw)
                        }
                        // Verified live 2026: videoOwnerRenderer.subscriberCountText.simpleText
                        // = "4.57M subscribers".
                        if result.ownerSubscriberCountText == nil,
                            let subs = (owner["subscriberCountText"] as? [String: Any]).flatMap({ extractText($0) }),
                            !subs.isEmpty
                        {
                            result.ownerSubscriberCountText = subs
                        }
                        if result.isChannelSubscribed == nil,
                            let subscriptionButton = owner["subscriptionButton"] as? [String: Any],
                            let subscribed = subscriptionButton["subscribed"] as? Bool
                        {
                            result.isChannelSubscribed = subscribed
                        }
                    }
                }
                if result.likeCountText == nil, let segmented = dict["segmentedLikeDislikeButtonViewModel"] {
                    result.likeCountText = extractLikeButtonTitle(from: [
                        "segmentedLikeDislikeButtonViewModel": segmented
                    ])
                }
                for child in dict.values { walk(child, depth: depth + 1) }
            } else if let array = obj as? [Any] {
                for child in array { walk(child, depth: depth + 1) }
            }
        }
        walk(json)
        if result.likeCountText == nil {
            result.likeCountText = extractLikeButtonTitle(from: json)
        }
        return result
    }

    // MARK: - Private social parsers

    /// Parses the user's current like/dislike state from a `/next` response.
    ///
    /// Handles two layouts:
    /// - WEB client: `videoPrimaryInfoRenderer.likeStatus` → string "LIKE" / "DISLIKE" / "INDIFFERENT"
    /// - TV/WEB client: `segmentedLikeDislikeButtonRenderer.{like,dislike}Button.toggleButtonRenderer.isToggled`
    private func parseLikeStatus(from json: [String: Any]) -> LikeStatus {
        var found: LikeStatus? = nil
        func walk(_ obj: Any, depth: Int = 0) {
            guard found == nil else { return }
            guard depth < 50 else { return }
            if let dict = obj as? [String: Any] {
                // Strategy 1: direct likeStatus string (videoPrimaryInfoRenderer on WEB)
                if let statusStr = dict["likeStatus"] as? String {
                    switch statusStr {
                    case "LIKE": found = .like
                    case "DISLIKE": found = .dislike
                    default: found = LikeStatus.none
                    }
                    return
                }
                // Strategy 2: segmentedLikeDislikeButtonRenderer (WEB + TV clients)
                if let seg = dict["segmentedLikeDislikeButtonRenderer"] as? [String: Any] {
                    let liked =
                        (seg["likeButton"] as? [String: Any])
                        .flatMap { $0["toggleButtonRenderer"] as? [String: Any] }
                        .flatMap { $0["isToggled"] as? Bool } ?? false
                    let disliked =
                        (seg["dislikeButton"] as? [String: Any])
                        .flatMap { $0["toggleButtonRenderer"] as? [String: Any] }
                        .flatMap { $0["isToggled"] as? Bool } ?? false
                    found = liked ? .like : disliked ? .dislike : LikeStatus.none
                    return
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }
        walk(json)
        tubeLog.notice("parseLikeStatus → \(String(describing: found ?? .none), privacy: .public)")
        return found ?? .none
    }

    /// Parses related / suggested videos from a `/next` response.
    /// Older responses use `compactVideoRenderer`; 2026 WEB `/next` delivers the
    /// related list as `lockupViewModel` (with views/relative date in its metadata
    /// rows). Supports both, plus WEB `videoRenderer` and Shorts lockups.
    private func parseRelatedVideos(from json: [String: Any]) -> [Video] {
        var videos: [Video] = []
        var rendererKeysFound: Set<String> = []
        func walk(_ obj: Any, depth: Int = 0) {
            guard depth < 50 else { return }
            if let dict = obj as? [String: Any] {
                // Collect any *Renderer keys for diagnostics
                for k in dict.keys where k.hasSuffix("Renderer") { rendererKeysFound.insert(k) }
                if let r = dict["compactVideoRenderer"] as? [String: Any],
                    let v = parseVideoRenderer(r)
                {
                    videos.append(v)
                } else if let r = dict["lockupViewModel"] as? [String: Any],
                    let v = parseLockupViewModel(r)
                {
                    videos.append(v)
                } else if let r = dict["shortsLockupViewModel"] as? [String: Any],
                    let v = parseShortsLockupViewModel(r)
                {
                    videos.append(v)
                } else if let r = dict["videoRenderer"] as? [String: Any],
                    let v = parseVideoRenderer(r)
                {
                    videos.append(v)
                } else {
                    for value in dict.values { walk(value, depth: depth + 1) }
                }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }
        walk(json)
        tubeLog.notice(
            "[parseRelatedVideos] found=\(videos.count, privacy: .public) rendererKeys=\(rendererKeysFound.sorted().joined(separator: ","), privacy: .public)"
        )
        return Array(videos.prefix(25))
    }

    /// Parses video chapters from a `/next` response.
    /// Chapters live in `engagementPanels[].engagementPanelSectionListRenderer
    ///   .content.macroMarkersListRenderer.contents[].macroMarkersListItemRenderer`.
    /// Each item carries a `title` text object and either
    ///   - `onTap.watchEndpoint.startTimeSeconds` (Int) — preferred, or
    ///   - `timeDescription` text object — fallback (parsed via `parseDuration`).
    private func parseChapters(from json: [String: Any]) -> [Chapter] {
        var chapters: [Chapter] = []
        func walk(_ obj: Any, depth: Int = 0) {
            guard depth < 50 else { return }
            if let dict = obj as? [String: Any] {
                if let renderer = dict["macroMarkersListItemRenderer"] as? [String: Any] {
                    let title = (renderer["title"] as? [String: Any]).flatMap { extractText($0) } ?? ""
                    // startTimeSeconds arrives as Int, Double, or NSNumber depending on
                    // how JSONSerialization bridges the JSON number — handle all three.
                    let startTime: TimeInterval? = {
                        if let watchEndpoint = (renderer["onTap"] as? [String: Any])
                            .flatMap({ $0["watchEndpoint"] as? [String: Any] })
                        {
                            let raw = watchEndpoint["startTimeSeconds"]
                            if let n = raw as? Int { return TimeInterval(n) }
                            if let n = raw as? Double { return n }
                            if let n = raw as? NSNumber { return n.doubleValue }
                            if let s = raw as? String { return TimeInterval(s) }
                        }
                        // Fallback: parse the visible time description (e.g. "1:23")
                        return (renderer["timeDescription"] as? [String: Any])
                            .flatMap { extractText($0) }
                            .flatMap { parseDuration($0) }
                    }()
                    if let t = startTime {
                        chapters.append(Chapter(title: title, startTime: t))
                    }
                    return
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }
        walk(json)
        return chapters.sorted { $0.startTime < $1.startTime }
    }

    /// Finds the comments continuation token inside the `engagementPanels` of a
    /// `/next` response — looks for the panel whose `panelIdentifier` or header title
    /// contains "comment".
    private func parseCommentsContinuationToken(from json: [String: Any]) -> String? {
        guard let panels = json["engagementPanels"] as? [[String: Any]] else { return nil }
        for panel in panels {
            guard let pslr = panel["engagementPanelSectionListRenderer"] as? [String: Any] else { continue }
            let panelId = pslr["panelIdentifier"] as? String ?? ""
            let headerTitle: String = {
                let header = pslr["header"] as? [String: Any]
                let thr = header?["engagementPanelTitleHeaderRenderer"] as? [String: Any]
                return (thr?["title"] as? [String: Any]).flatMap { extractText($0) } ?? ""
            }()
            guard panelId.lowercased().contains("comment") || headerTitle.lowercased().contains("comment") else {
                continue
            }
            var found: String? = nil
            func findToken(_ obj: Any, depth: Int = 0) {
                guard found == nil else { return }
                guard depth < 50 else { return }
                if let dict = obj as? [String: Any] {
                    if let contItem = dict["continuationItemRenderer"] as? [String: Any],
                        let endpoint = contItem["continuationEndpoint"] as? [String: Any],
                        let cmd = endpoint["continuationCommand"] as? [String: Any],
                        let t = cmd["token"] as? String
                    {
                        found = t
                        return
                    }
                    for v in dict.values { findToken(v, depth: depth + 1) }
                } else if let arr = obj as? [Any] {
                    for item in arr { findToken(item, depth: depth + 1) }
                }
            }
            findToken(pslr["content"] as Any)
            if let t = found { return t }
        }
        return nil
    }

    /// Extracts the next top-level comments continuation token from a comments page.
    /// The pagination token is the last `continuationItemRenderer` of the last
    /// `reloadContinuationItemsCommand`/`appendContinuationItemsAction`; earlier
    /// continuation items in the same response are per-thread reply tokens and must
    /// not be mistaken for "load more comments".
    private func parseCommentsNextPageToken(from json: [String: Any]) -> String? {
        func tokenFromItems(_ items: [[String: Any]]) -> String? {
            guard let last = items.last,
                let item = last["continuationItemRenderer"] as? [String: Any]
            else { return nil }
            // Top-level comments pages put the token in continuationEndpoint; reply
            // pages ("Show more replies") put it in button.buttonRenderer.command.
            if let endpoint = item["continuationEndpoint"] as? [String: Any],
                let command = endpoint["continuationCommand"] as? [String: Any],
                let token = command["token"] as? String,
                !token.isEmpty
            {
                return token
            }
            if let button = item["button"] as? [String: Any],
                let renderer = button["buttonRenderer"] as? [String: Any],
                let command = renderer["command"] as? [String: Any],
                let continuation = command["continuationCommand"] as? [String: Any],
                let token = continuation["token"] as? String,
                !token.isEmpty
            {
                return token
            }
            return nil
        }

        func scanEndpoints(_ endpoints: [[String: Any]]) -> String? {
            for endpoint in endpoints.reversed() {
                if let command = endpoint["reloadContinuationItemsCommand"] as? [String: Any],
                    let items = command["continuationItems"] as? [[String: Any]],
                    let token = tokenFromItems(items)
                {
                    return token
                }
                if let action = endpoint["appendContinuationItemsAction"] as? [String: Any],
                    let items = action["continuationItems"] as? [[String: Any]],
                    let token = tokenFromItems(items)
                {
                    return token
                }
            }
            return nil
        }

        if let endpoints = json["onResponseReceivedEndpoints"] as? [[String: Any]],
            let token = scanEndpoints(endpoints)
        {
            return token
        }
        if let actions = json["onResponseReceivedActions"] as? [[String: Any]],
            let token = scanEndpoints(actions)
        {
            return token
        }
        return nil
    }

    /// Maps top-level comment IDs to their first "view replies" continuation token.
    /// The token lives in `commentThreadRenderer.replies.commentRepliesRenderer.
    /// contents[].continuationItemRenderer`; reply entities themselves carry no token.
    private func parseCommentReplyTokens(from json: [String: Any]) -> [String: String] {
        var tokens: [String: String] = [:]
        func token(from replies: [String: Any]?) -> String? {
            guard let renderer = replies?["commentRepliesRenderer"] as? [String: Any],
                let contents = renderer["contents"] as? [[String: Any]]
            else { return nil }
            for item in contents {
                guard let continuation = item["continuationItemRenderer"] as? [String: Any] else { continue }
                if let endpoint = continuation["continuationEndpoint"] as? [String: Any],
                    let command = endpoint["continuationCommand"] as? [String: Any],
                    let token = command["token"] as? String,
                    !token.isEmpty
                {
                    return token
                }
                if let button = continuation["button"] as? [String: Any],
                    let renderer = button["buttonRenderer"] as? [String: Any],
                    let command = renderer["command"] as? [String: Any],
                    let cc = command["continuationCommand"] as? [String: Any],
                    let token = cc["token"] as? String,
                    !token.isEmpty
                {
                    return token
                }
            }
            return nil
        }
        func scan(items: [[String: Any]]) {
            for item in items {
                guard let thread = item["commentThreadRenderer"] as? [String: Any] else { continue }
                let viewModel = (thread["commentViewModel"] as? [String: Any])?["commentViewModel"] as? [String: Any]
                if let id = viewModel?["commentId"] as? String,
                    let token = token(from: thread["replies"] as? [String: Any])
                {
                    tokens[id] = token
                }
            }
        }
        let endpoints = json["onResponseReceivedEndpoints"] as? [[String: Any]] ?? []
        for endpoint in endpoints {
            if let command = endpoint["reloadContinuationItemsCommand"] as? [String: Any],
                let items = command["continuationItems"] as? [[String: Any]]
            {
                scan(items: items)
            }
            if let action = endpoint["appendContinuationItemsAction"] as? [String: Any],
                let items = action["continuationItems"] as? [[String: Any]]
            {
                scan(items: items)
            }
        }
        return tokens
    }

    /// Top/Newest comment-sort continuation tokens from the first `/next` response
    /// (`engagementPanels` → sortFilterSubMenuRenderer.subMenuItems[].serviceEndpoint).
    private func parseCommentSortTokens(from json: [String: Any]) -> [CommentSort: String] {
        var tokens: [CommentSort: String] = [:]
        func walk(_ obj: Any, depth: Int) {
            guard depth < 16 else { return }
            if let dict = obj as? [String: Any] {
                if let menu = dict["sortFilterSubMenuRenderer"] as? [String: Any],
                    let items = menu["subMenuItems"] as? [[String: Any]]
                {
                    for item in items {
                        let title: String = {
                            if let s = item["title"] as? String { return s }
                            if let t = item["title"] as? [String: Any] { return extractText(t) ?? "" }
                            return ""
                        }()
                        guard let endpoint = item["serviceEndpoint"] as? [String: Any],
                            let command = endpoint["continuationCommand"] as? [String: Any],
                            let token = command["token"] as? String,
                            !token.isEmpty
                        else { continue }
                        let lower = title.lowercased()
                        if lower.contains("newest") || lower.contains("recent") {
                            tokens[.newest] = token
                        } else if lower.contains("top") || lower.contains("featured") {
                            tokens[.top] = token
                        }
                    }
                    return
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }
        walk(json, depth: 0)
        return tokens
    }

    /// Signed-in like state per comment id from the TV `/next` continuation response
    /// (legacy `commentRenderer.isLiked`). The WEB comments response is fetched without
    /// auth on iOS, so this extra TV call supplies the user's own like votes.
    private func parseTVCommentLikes(from json: [String: Any]) -> [String: (liked: Bool, disliked: Bool)] {
        var votes: [String: (liked: Bool, disliked: Bool)] = [:]
        func walk(_ obj: Any, depth: Int) {
            guard depth < 30 else { return }
            if let dict = obj as? [String: Any] {
                if let renderer = dict["commentRenderer"] as? [String: Any],
                    let id = renderer["commentId"] as? String
                {
                    let status = renderer["voteStatus"] as? String
                    let liked = (renderer["isLiked"] as? Bool ?? false) || status == "LIKE"
                    let disliked = status == "DISLIKE"
                    votes[id] = (liked: liked, disliked: disliked)
                    return
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }
        walk(json, depth: 0)
        return votes
    }

    private func applyingTVCommentVotes(to comments: [Comment], continuationToken: String) async -> [Comment] {
        guard authToken != nil, !comments.isEmpty else { return comments }
        let body = makeBody(client: tvClientContext, continuationToken: continuationToken)
        guard let data = try? await postTV(endpoint: "next", body: body) else { return comments }
        let votes = parseTVCommentLikes(from: data)
        guard !votes.isEmpty else { return comments }
        return comments.map { comment in
            guard let vote = votes[comment.id] else { return comment }
            var copy = comment
            copy.isLiked = vote.liked
            copy.isDisliked = vote.disliked
            return copy
        }
    }

    /// Server-supplied `createReplyParams` per comment, found under the toolbar
    /// surface's replyCommand (signed-in responses only; the deep search tolerates
    /// the dialog endpoint nesting). Anonymous pages have sign-in modals instead.
    private func parseCommentReplyParams(from json: [String: Any]) -> [String: String] {
        func deepFindString(_ obj: Any, key: String, depth: Int) -> String? {
            guard depth < 20 else { return nil }
            if let dict = obj as? [String: Any] {
                if let value = dict[key] as? String, !value.isEmpty { return value }
                for value in dict.values {
                    if let found = deepFindString(value, key: key, depth: depth + 1) { return found }
                }
            } else if let arr = obj as? [Any] {
                for item in arr {
                    if let found = deepFindString(item, key: key, depth: depth + 1) { return found }
                }
            }
            return nil
        }

        var surfaces: [String: [String: Any]] = [:]
        var surfaceKeyByComment: [String: String] = [:]
        if let frameworkUpdates = json["frameworkUpdates"] as? [String: Any],
            let entityBatch = frameworkUpdates["entityBatchUpdate"] as? [String: Any],
            let mutations = entityBatch["mutations"] as? [[String: Any]]
        {
            for mutation in mutations {
                guard let payload = mutation["payload"] as? [String: Any],
                    let surface = payload["engagementToolbarSurfaceEntityPayload"] as? [String: Any],
                    let key = surface["key"] as? String
                else { continue }
                surfaces[key] = surface
            }
        }
        func collectSurfaceKeys(items: [[String: Any]]) {
            for item in items {
                let viewModel: [String: Any]? = {
                    if let thread = item["commentThreadRenderer"] as? [String: Any] {
                        return (thread["commentViewModel"] as? [String: Any])?["commentViewModel"] as? [String: Any]
                    }
                    return item["commentViewModel"] as? [String: Any]
                }()
                guard let viewModel,
                    let commentId = viewModel["commentId"] as? String,
                    let surfaceKey = viewModel["toolbarSurfaceKey"] as? String
                else { continue }
                surfaceKeyByComment[commentId] = surfaceKey
            }
        }
        let endpoints = json["onResponseReceivedEndpoints"] as? [[String: Any]] ?? []
        for endpoint in endpoints {
            if let command = endpoint["reloadContinuationItemsCommand"] as? [String: Any],
                let items = command["continuationItems"] as? [[String: Any]]
            {
                collectSurfaceKeys(items: items)
            }
            if let action = endpoint["appendContinuationItemsAction"] as? [String: Any],
                let items = action["continuationItems"] as? [[String: Any]]
            {
                collectSurfaceKeys(items: items)
            }
        }
        var params: [String: String] = [:]
        for (commentId, surfaceKey) in surfaceKeyByComment {
            guard let surface = surfaces[surfaceKey],
                let replyCommand = surface["replyCommand"],
                let value = deepFindString(replyCommand, key: "createReplyParams", depth: 0)
            else { continue }
            params[commentId] = value
        }
        return params
    }

    /// Parses `commentRenderer` objects from a comments continuation `/next` response.
    private func parseComments(
        from json: [String: Any], replyTokens: [String: String] = [:], replyParams: [String: String] = [:]
    ) -> [Comment] {
        var comments: [Comment] = []

        // New entity-based format (YouTube InnerTube v2):
        // frameworkUpdates.entityBatchUpdate.mutations[].payload.commentEntityPayload
        // The comment list in onResponseReceivedEndpoints now holds only `commentViewModel`
        // key-references; the actual data is in entity mutations.
        if let frameworkUpdates = json["frameworkUpdates"] as? [String: Any],
            let entityBatch = frameworkUpdates["entityBatchUpdate"] as? [String: Any],
            let mutations = entityBatch["mutations"] as? [[String: Any]]
        {
            // Toolbar like/not-liked state is a separate entity keyed by
            // properties.toolbarStateKey; counts + replyCount live on cep.toolbar.
            var toolbarStates: [String: [String: Any]] = [:]
            var surfaceStates: [String: [String: Any]] = [:]
            for mutation in mutations {
                guard let payload = mutation["payload"] as? [String: Any] else { continue }
                if let state = payload["engagementToolbarStateEntityPayload"] as? [String: Any],
                    let key = state["key"] as? String
                {
                    toolbarStates[key] = state
                }
                if let surface = payload["commentSurfaceEntityPayload"] as? [String: Any] {
                    if let commentId = surface["commentId"] as? String, !commentId.isEmpty {
                        surfaceStates[commentId] = surface
                    }
                    if let commentKey = surface["commentKey"] as? String, !commentKey.isEmpty {
                        surfaceStates["key:\(commentKey)"] = surface
                    }
                }
            }

            func boolFlag(_ sources: [[String: Any]?], keys: [String]) -> Bool {
                for source in sources {
                    guard let source else { continue }
                    for key in keys {
                        if let value = source[key] as? Bool { return value }
                        if let number = source[key] as? NSNumber { return number.boolValue }
                        if let string = source[key] as? String {
                            let lower = string.lowercased()
                            if lower == "true" || lower == "1" || lower == "yes" { return true }
                        }
                    }
                }
                return false
            }

            for mutation in mutations {
                guard let payload = mutation["payload"] as? [String: Any],
                    let cep = payload["commentEntityPayload"] as? [String: Any]
                else { continue }
                let properties = cep["properties"] as? [String: Any]
                let author = cep["author"] as? [String: Any]
                let toolbar = cep["toolbar"] as? [String: Any]

                let id = properties?["commentId"] as? String ?? UUID().uuidString
                let authorName = author?["displayName"] as? String ?? ""
                let avatarURL = (author?["avatarThumbnailUrl"] as? String).flatMap { URL(string: $0) }
                let text = (properties?["content"] as? [String: Any])?["content"] as? String ?? ""
                let publishedTime = properties?["publishedTime"] as? String ?? ""
                let legacyToolbarState = properties?["toolbarState"] as? [String: Any]
                let toolbarState =
                    (properties?["toolbarStateKey"] as? String).flatMap { toolbarStates[$0] }
                    ?? legacyToolbarState
                let likeState = toolbarState?["likeState"] as? String
                let isLiked = likeState == "TOOLBAR_LIKE_STATE_LIKED" || likeState == "LIKE_STATE_LIKED"
                let isDisliked = likeState == "TOOLBAR_LIKE_STATE_DISLIKED" || likeState == "LIKE_STATE_DISLIKED"
                let toolbarLikeCount: String? =
                    isLiked
                    ? ((toolbar?["likeCountLiked"] as? String) ?? (toolbar?["likeCountNotliked"] as? String))
                    : ((toolbar?["likeCountNotliked"] as? String) ?? (toolbar?["likeCountLiked"] as? String))
                let likeCount = toolbarLikeCount ?? (legacyToolbarState?["likeCountNotliked"] as? String) ?? ""
                let replyCount = (toolbar?["replyCount"] as? String).flatMap { extractNumber($0) }
                let replyLevel = properties?["replyLevel"] as? Int ?? 0

                // Defensive flag parsing across all plausible entity payload locations.
                let commentKey = properties?["commentKey"] as? String ?? cep["commentKey"] as? String
                let surface = surfaceStates[id] ?? commentKey.flatMap { surfaceStates["key:\($0)"] }
                let flagSources: [[String: Any]?] = [properties, cep, author, toolbar, surface]
                let isPinned = boolFlag(flagSources, keys: ["isPinned", "pinned"])
                let isHearted = boolFlag(
                    flagSources, keys: ["isHearted", "hearted", "hasCreatorHeart", "creatorHeart"])
                let isCreator = boolFlag(
                    flagSources, keys: ["isCreator", "isChannelOwner", "authorIsChannelOwner"])
                let isOwn = boolFlag(flagSources, keys: ["isOwn", "isCurrentUser", "isMine"])

                comments.append(
                    Comment(
                        id: id,
                        author: authorName,
                        authorAvatarURL: avatarURL,
                        text: text,
                        likeCount: likeCount,
                        publishedTime: publishedTime,
                        isLiked: isLiked,
                        isDisliked: isDisliked,
                        replyCount: replyCount,
                        replyLevel: replyLevel,
                        replyToken: replyLevel == 0 ? replyTokens[id] : nil,
                        replyParams: replyParams[id],
                        isPinned: isPinned,
                        isHearted: isHearted,
                        isCreator: isCreator,
                        isOwn: isOwn
                    ))
            }
            if !comments.isEmpty {
                tubeLog.notice("parseComments: entity format → \(comments.count, privacy: .public) comments")
                return comments
            }
        }

        // Legacy format: commentRenderer nested in the response tree.
        func walk(_ obj: Any, depth: Int = 0) {
            guard depth < 50 else { return }
            if let dict = obj as? [String: Any] {
                if let cr = dict["commentRenderer"] as? [String: Any] {
                    let id = cr["commentId"] as? String ?? UUID().uuidString
                    let author = (cr["authorText"] as? [String: Any]).flatMap { extractText($0) } ?? ""
                    let authorThumbnail = cr["authorThumbnail"] as? [String: Any]
                    let avatarThumbs = authorThumbnail?["thumbnails"] as? [[String: Any]]
                    let avatarURL: URL? = {
                        guard let last = avatarThumbs?.last, let urlString = last["url"] as? String else {
                            return nil
                        }
                        return URL(string: urlString)
                    }()
                    let text = (cr["contentText"] as? [String: Any]).flatMap { extractText($0) } ?? ""
                    let likeCount = (cr["voteCount"] as? [String: Any]).flatMap { extractText($0) } ?? ""
                    let publishedTime = (cr["publishedTimeText"] as? [String: Any]).flatMap { extractText($0) } ?? ""
                    let isLiked = cr["isLiked"] as? Bool ?? false
                    let isDisliked = (cr["voteStatus"] as? String) == "DISLIKE"
                    func legacyFlag(_ keys: [String]) -> Bool {
                        for key in keys {
                            if let value = cr[key] as? Bool { return value }
                            if let number = cr[key] as? NSNumber { return number.boolValue }
                            if let string = cr[key] as? String {
                                let lower = string.lowercased()
                                if lower == "true" || lower == "1" || lower == "yes" { return true }
                            }
                        }
                        return false
                    }
                    let pinnedText: String? = {
                        if let text = cr["pinnedText"] as? String { return text }
                        if let dict = cr["pinnedText"] as? [String: Any] { return extractText(dict) }
                        return nil
                    }()
                    let isPinned =
                        legacyFlag(["isPinned", "pinned"])
                        || !(pinnedText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    let isHearted = legacyFlag(
                        ["isHearted", "hearted", "hasCreatorHeart", "creatorHeart"])
                    let isCreator = legacyFlag(
                        ["isCreator", "isChannelOwner", "authorIsChannelOwner"])
                    let isOwn = legacyFlag(["isOwn", "isCurrentUser", "isMine"])
                    comments.append(
                        Comment(
                            id: id,
                            author: author,
                            authorAvatarURL: avatarURL,
                            text: text,
                            likeCount: likeCount,
                            publishedTime: publishedTime,
                            isLiked: isLiked,
                            isDisliked: isDisliked,
                            isPinned: isPinned,
                            isHearted: isHearted,
                            isCreator: isCreator,
                            isOwn: isOwn
                        ))
                    return
                }
                for v in dict.values { walk(v, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }
        walk(json)
        if !comments.isEmpty {
            tubeLog.notice(
                "parseComments: legacy commentRenderer format → \(comments.count, privacy: .public) comments")
        } else {
            let topKeys = Array(json.keys.prefix(6))
            tubeLog.notice("parseComments: 0 comments — top-level keys: \(topKeys, privacy: .public)")
        }
        return comments
    }

    // MARK: - Private: parseVideoRenderer passthrough
    // Social parsers (parseRelatedVideos) call parseVideoRenderer which lives in
    // InnerTubeAPI+VideoRenderers.swift. Because both files declare extensions on the
    // same actor, Swift resolves the call correctly at compile time.
}
