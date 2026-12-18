import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Comments

extension InnerTubeAPI {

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
}
