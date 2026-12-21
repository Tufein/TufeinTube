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

    // MARK: Comment writes with server-issued tokens (W10 verified shapes)
    //
    // Delete replays the server-issued `performCommentActionEndpoint` action
    // token verbatim in `actions` (Koda CommentParsers/CommentThreads,
    // limusic comment_write.rs delete_of, youtubei.js
    // PerformCommentActionEndpoint.buildRequest); edit replays the server's
    // update-dialog params to `comment/update_comment(_reply)`
    // (limusic EDIT_SHAPES, StreamTube YouTubeWeb.editComment, YMusicV4
    // yt/comment/edit). No protobuf is built locally for either. Pin has no
    // such verified shape in any public source found — it stays unsent.
    //
    // V3 re-verification (2026-12-20, pin-privacy-verify): still no public
    // pin/unpin send shape. youtubei.js `CommentView` exposes only
    // like/dislike/unlike/undislike/reply/translate and parses no comment
    // menu at all (its `PerformCommentActionEndpoint.buildRequest` replay
    // of `actions`/`action` to `comment/perform_comment_action` is generic
    // and never shown carrying a Pin token; its locally built action
    // protobuf type is a bare int32, only type 22 = translate is used).
    //
    // W17 re-verification (2026-12-20, comment-translate): translate is the
    // one type-22 action with a fully verified *locally built* shape, so —
    // unlike pin — it is implemented below. youtubei.js
    // `CommentView.translate(target_language)` strips characters outside
    // `\p{L}\p{N}\p{P}\p{Z}` from the comment text (emojis otherwise earn a
    // 400), builds the action with `encodeCommentActionParams(22,
    // {text, target_language})` — no comment_id/video_id, so the proto
    // comment/video/channel fields stay `" "` and `unkNum` 2 is kept — and
    // executes `{action}` (singular) on `comment/perform_comment_action`;
    // the answer text is
    // `frameworkUpdates.entityBatchUpdate.mutations[0].payload
    // .commentEntityPayload.translatedContent.content`. Sources:
    // `src/parser/classes/comments/CommentView.ts`,
    // `src/utils/ProtoUtils.ts`, `protos/misc/params.proto`
    // (`PeformCommentActionParams.translate_comment_params`, field 31)
    // and `src/parser/classes/endpoints/PerformCommentActionEndpoint.ts`
    // in LuanRT/YouTube.js. Criterion (a) of the W17 brief does NOT hold
    // as worded: `CommentView` parses no comment menu and surfaces no
    // translate token, our probes classify only Edit/Delete/Pin/Unpin
    // labels, and NewPipeExtractor/LibreTube contain no comment-translate
    // send at all (read-only pinned state only) — there is no server
    // token to probe or gate on. The sendable inputs are the comment
    // text our payloads already carry (`properties.content.content` /
    // legacy `contentText`), exactly like the locally built like/dislike
    // `commentActionParams` below, so translate is gated on non-empty
    // (sanitized) text instead of a token.
    // NewPipeExtractor, LibreTube (Piped `Comment.pinned`), yt-dlp and
    // SmartTube (Android) only READ pinned state (`pinnedText` /
    // `pinnedCommentBadge` / `is_pinned`); none sends pin/unpin. Unblock
    // capture (signed-in channel owner, own video, WEB client context):
    // (1) the `/next` subtree holding the creator "Pin" menu item for
    // another user's comment — exact renderer + endpoint keys;
    // (2) the outbound request made on tapping Pin (endpoint path, body,
    // whether the confirm button is a `performCommentActionEndpoint`
    // token replayed like delete or a locally built protobuf — if the
    // latter, decode its action type/fields from the capture, never
    // guess them); (3) the same for "Unpin" on a pinned comment, plus
    // the `actionResults[0].status` answer shape. Until then `pinToken`/
    // `unpinToken` are capture-only (see `parseCommentActionTokens`) and
    // `CommentWriteAPI` deliberately has no pin method.
    //
    // W18 re-verification (2026-12-21, pin-privacy-reverify, fresh sweep):
    // still no public pin/unpin send shape. youtubei.js `CommentView` is
    // unchanged (no pin method, no comment-menu parse; `is_pinned` reads
    // `pinnedText`), `PeformCommentActionParams` still has no pin field
    // (type/comment_id/video_id/unk_num/channel_id/translate_comment_params
    // only), and no public code calls `encodeCommentActionParams` with a pin
    // type. NewPipeExtractor still reads `pinnedCommentBadge`/`pinnedText`;
    // LibreTube `Comment.pinned` is a read flag; yt-dlp reads
    // `pinnedCommentBadge`/`pinnedText`; FreeTube only displays
    // `comment.isPinned`; Invidious only emits `isPinned`; SmartTube
    // (Android) pinning is sidebar pinning, not comments. Our probes already
    // scan every menu surface we receive for Pin/Unpin-labelled items and
    // for `pinCommand`/`pinCommentEndpoint` values, so no known public
    // payload field is being missed. The capture must also state which field
    // carries the token: our parser reads `action`/`actions` (the verified
    // delete shape); a `params`-carried pin token would need a new branch.

    /// Deletes an own comment by replaying its captured action token.
    /// A 404 means the comment is already gone, which is the goal state
    /// (limusic endpoints.rs a_delete_succeeds_on_a_404), so it succeeds.
    public func deleteComment(actionToken: String) async throws {
        guard !actionToken.isEmpty else {
            throw APIError.unavailable("YouTube refused the comment delete (no action token).")
        }
        var body = makeBody(client: tvClientContext)
        body["actions"] = [actionToken]
        let data: [String: Any]
        do {
            data = try await postTV(endpoint: "comment/perform_comment_action", body: body)
        } catch APIError.httpError(let code) where code == 404 {
            tubeLog.notice("deleteComment: already gone (404) — treated as deleted")
            return
        }
        try Self.checkCommentWriteAccepted(data, kind: "delete")
        tubeLog.notice("deleteComment: sent captured action token")
    }

    /// Edits a comment by replaying its captured update params: top-level
    /// comments post `{updateCommentParams, commentText}` to
    /// `comment/update_comment`; replies post `{updateReplyParams,
    /// replyText}` to `comment/update_comment_reply`.
    public func editComment(token: String, isReply: Bool, text: String) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, !trimmed.isEmpty else {
            throw APIError.unavailable("Enter an edited comment first.")
        }
        var body = makeBody(client: tvClientContext)
        let endpoint: String
        if isReply {
            body["updateReplyParams"] = token
            body["replyText"] = trimmed
            endpoint = "comment/update_comment_reply"
        } else {
            body["updateCommentParams"] = token
            body["commentText"] = trimmed
            endpoint = "comment/update_comment"
        }
        let data = try await postTV(endpoint: endpoint, body: body)
        try Self.checkCommentWriteAccepted(data, kind: isReply ? "edit_reply" : "edit")
        tubeLog.notice(
            "editComment endpoint=\(endpoint, privacy: .public) chars=\(trimmed.count, privacy: .public)")
    }

    /// Translates comment text to `targetLanguage` (e.g. `"en"`, `"nl"`)
    /// and returns the translated text. W17: mirrors youtubei.js
    /// `CommentView.translate` exactly — the type-22 action is built
    /// locally (`translateCommentActionParam`), sent as `{action}` to
    /// `comment/perform_comment_action` on the same TV context delete/
    /// like use, and the answer is read from
    /// `commentEntityPayload.translatedContent.content` in the first
    /// entity mutation. Throws when nothing translatable is sent or
    /// YouTube returns no translated text, so callers keep the original.
    public func translateComment(text: String, targetLanguage: String) async throws -> String {
        let target = targetLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitized = Self.sanitizedCommentTextForTranslation(text)
        guard !target.isEmpty, !sanitized.isEmpty else {
            throw APIError.unavailable("YouTube refused the comment translation (nothing to translate).")
        }
        var body = makeBody(client: tvClientContext)
        body["action"] = Self.translateCommentActionParam(text: sanitized, targetLanguage: target)
        let data = try await postTV(endpoint: "comment/perform_comment_action", body: body)
        try Self.checkCommentWriteAccepted(data, kind: "translation")
        guard let translated = Self.translatedCommentText(from: data),
            !translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            throw APIError.unavailable("YouTube returned no translation for this comment.")
        }
        tubeLog.notice(
            "translateComment target=\(target, privacy: .public) chars=\(sanitized.count, privacy: .public) → \(translated.count, privacy: .public)"
        )
        return translated
    }

    /// Write-answer verdict (limusic answer_verdict / StreamTube
    /// checkAccepted): a top-level `error`, or a present-but-not-succeeded
    /// status in `actionResults[0]`/`actionResult`, is a refusal; an answer
    /// with no status (a delete's `removeCommentAction` answer) is accepted.
    nonisolated static func checkCommentWriteAccepted(_ data: [String: Any], kind: String) throws {
        if data["error"] != nil {
            throw APIError.unavailable("YouTube refused the comment \(kind).")
        }
        let status =
            ((data["actionResults"] as? [[String: Any]])?.first?["status"] as? String)
            ?? ((data["actionResult"] as? [String: Any])?["status"] as? String)
        if let status, status != "STATUS_SUCCEEDED" {
            throw APIError.unavailable("YouTube refused the comment \(kind) (\(status)).")
        }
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

    /// Strips characters youtubei.js removes before translating
    /// (`/[^\p{L}\p{N}\p{P}\p{Z}]/gu` in `CommentView.translate`;
    /// emojis otherwise earn a 400). Foundation character sets stand in
    /// for the Unicode categories: letters, decimal digits, punctuation
    /// and whitespace/separators are kept, everything else (emoji and
    /// other symbols) is dropped.
    nonisolated static func sanitizedCommentTextForTranslation(_ text: String) -> String {
        let kept =
            CharacterSet.letters
            .union(.decimalDigits)
            .union(.punctuationCharacters)
            .union(.whitespacesAndNewlines)
        var result = ""
        result.unicodeScalars.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars where kept.contains(scalar) {
            result.unicodeScalars.append(scalar)
        }
        return result
    }

    /// Builds the youtubei.js type-22 translate action parameter:
    /// `encodeCommentActionParams(22, {text, target_language})` from
    /// `ProtoUtils.ts`, whose caller passes no comment/video id. Proto
    /// (`PeformCommentActionParams`, fields in ts-proto encode order):
    /// `{1: 22, 3: " ", 5: " ", 2: 2, 23: " ", 31: {3: {1: {1: text}},
    /// 2: " ", 4: targetLanguage}}`, base64 with `encodeURIComponent`
    /// escaping (`+`→`%2B`, `/`→`%2F`, `=`→`%3D`). `text` is expected
    /// already sanitized by `sanitizedCommentTextForTranslation`, the
    /// same split as youtubei.js (sanitize in `CommentView`, encode in
    /// `ProtoUtils`).
    nonisolated static func translateCommentActionParam(text: String, targetLanguage: String) -> String {
        func appendVarint(_ value: UInt64, to data: inout Data) {
            var remaining = value
            while remaining >= 0x80 {
                data.append(UInt8((remaining & 0x7f) | 0x80))
                remaining >>= 7
            }
            data.append(UInt8(remaining))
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
        func appendMessageField(_ field: Int, _ message: Data, to data: inout Data) {
            appendVarint((UInt64(field) << 3) | 2, to: &data)
            appendVarint(UInt64(message.count), to: &data)
            data.append(message)
        }
        var comment = Data()
        if !text.isEmpty {
            appendStringField(1, text, to: &comment)
        }
        var params = Data()
        appendMessageField(1, comment, to: &params)
        var translateParams = Data()
        appendMessageField(3, params, to: &translateParams)
        appendStringField(2, " ", to: &translateParams)
        if !targetLanguage.isEmpty {
            appendStringField(4, targetLanguage, to: &translateParams)
        }
        var data = Data()
        appendVarintField(1, 22, to: &data)
        appendStringField(3, " ", to: &data)
        appendStringField(5, " ", to: &data)
        appendVarintField(2, 2, to: &data)
        appendStringField(23, " ", to: &data)
        appendMessageField(31, translateParams, to: &data)
        return data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "%2B")
            .replacingOccurrences(of: "/", with: "%2F")
            .replacingOccurrences(of: "=", with: "%3D")
    }

    /// Reads the translated text from a translate answer: the first
    /// mutation's `commentEntityPayload.translatedContent.content`
    /// (youtubei.js `CommentView.translate`). Scans all mutations for
    /// the first non-empty string; anything else is not a translation.
    nonisolated static func translatedCommentText(from data: [String: Any]) -> String? {
        guard let frameworkUpdates = data["frameworkUpdates"] as? [String: Any],
            let entityBatch = frameworkUpdates["entityBatchUpdate"] as? [String: Any],
            let mutations = entityBatch["mutations"] as? [[String: Any]]
        else { return nil }
        for mutation in mutations {
            guard let payload = mutation["payload"] as? [String: Any],
                let cep = payload["commentEntityPayload"] as? [String: Any],
                let translated = cep["translatedContent"] as? [String: Any]
            else { continue }
            if let content = translated["content"] as? String, !content.isEmpty {
                return content
            }
            if let content = translated["content"] as? [String: Any],
                let text = content["content"] as? String, !text.isEmpty
            {
                return text
            }
        }
        return nil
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
            var toolbarSurfaces: [String: [String: Any]] = [:]
            for mutation in mutations {
                guard let payload = mutation["payload"] as? [String: Any] else { continue }
                if let state = payload["engagementToolbarStateEntityPayload"] as? [String: Any],
                    let key = state["key"] as? String
                {
                    toolbarStates[key] = state
                }
                if let surface = payload["engagementToolbarSurfaceEntityPayload"] as? [String: Any],
                    let key = surface["key"] as? String
                {
                    toolbarSurfaces[key] = surface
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

                // YT-06: tokens may sit on the comment entity, its comment
                // surface, or the engagement toolbar surface keyed by
                // `toolbarSurfaceKey` (the same surface that carries
                // `replyCommand`); menu subtrees are searched for classified
                // Edit/Delete/Pin/Unpin items. All absent by default.
                let toolbarSurface =
                    (properties?["toolbarSurfaceKey"] as? String).flatMap { toolbarSurfaces[$0] }
                    ?? (cep["toolbarSurfaceKey"] as? String).flatMap { toolbarSurfaces[$0] }
                let tokens = parseCommentActionTokens(
                    sources: flagSources + [toolbarSurface],
                    menuSources: [
                        cep["actionMenu"], cep["menu"], cep["menuEndpoint"],
                        properties?["actionMenu"], properties?["menu"], properties?["menuEndpoint"],
                        surface, toolbarSurface,
                    ],
                    isReplyEdit: replyLevel > 0)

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
                        isOwn: isOwn,
                        editToken: tokens.edit,
                        deleteToken: tokens.delete,
                        pinToken: tokens.pin,
                        unpinToken: tokens.unpin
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
                    // YT-06: plain token fields, `…Endpoint` values, and
                    // classified items inside `actionMenu`/`menuEndpoint`/
                    // `menu` subtrees; absent by default.
                    // Legacy walk does not track reply level, so reply-edit
                    // params are not captured here (isReplyEdit == false):
                    // a reply token must never be sent as a top-level edit.
                    let tokens = parseCommentActionTokens(
                        sources: [cr],
                        menuSources: [
                            cr["actionMenu"], cr["menuEndpoint"], cr["menu"], cr["menuRenderer"],
                        ],
                        isReplyEdit: false)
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
                            isOwn: isOwn,
                            editToken: tokens.edit,
                            deleteToken: tokens.delete,
                            pinToken: tokens.pin,
                            unpinToken: tokens.unpin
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
    // swiftlint:disable function_body_length
    /// YT-06 token resolution for one comment; see the capture note in
    /// `parseComments`. Returns only non-empty server-supplied tokens.
    private func parseCommentActionTokens(
        sources: [[String: Any]?], menuSources: [Any?], isReplyEdit: Bool
    ) -> CommentActionTokens {
        // MARK: YT-06/W10 action-token capture
        //
        // Verified shapes (W10): a Delete menu item's confirm button carries
        // a `performCommentActionEndpoint` token (`action`/`actions[0]`),
        // replayed verbatim to `comment/perform_comment_action`; an Edit
        // menu item opens an update dialog whose submit endpoint carries
        // `updateCommentParams` (top-level) or `updateReplyParams` (reply).
        // Pin/unpin capture stays defensive only — no verified send shape
        // exists in public sources, so pin tokens are never transmitted.
        // Translate is deliberately NOT label-probed here: no public
        // source surfaces a server translate token (youtubei.js builds
        // type 22 locally — see the W17 note at the writes MARK), so
        // classifying a hypothetical "Translate" menu label would be
        // guessing a shape pin's lesson already warns against.
        // Only non-empty strings are kept; unknown shapes are ignored.
        // V3 (2026-12-20): re-checked NewPipeExtractor
        // (`YoutubeCommentsInfoItemExtractor.isPinned` reads
        // `pinnedCommentBadge`; EUVM extractor reads `pinnedText`),
        // youtubei.js (`CommentView` has no pin method/menu parse;
        // `protos/misc/params.proto` `PeformCommentActionParams.type` is
        // a bare int32 with no pin value assigned in any checked source),
        // and LibreTube (`Comment.pinned` is a read flag; no comment
        // writes). The label→`performCommentActionEndpoint` capture below
        // is therefore a hypothesis to confirm against a real
        // creator-context capture (spec in the Comment writes MARK above),
        // not a verified pin shape; the plain `pinToken`/`pinParams` keys
        // have never been observed in a real payload. A real capture must
        // show the Pin/Unpin item's exact subtree and outbound request
        // before either branch may be treated as sendable.
        // Edit-kind gating: a reply's params must never be captured as a
        // top-level edit token (and vice versa), so the update-params key
        // is chosen by the comment's reply level.
        let editTokenKeys: [String] =
            isReplyEdit
            ? ["updateReplyParams", "editToken", "editCommentToken", "editParams", "editCommentParams"]
            : ["updateCommentParams", "editToken", "editCommentToken", "editParams", "editCommentParams"]
        let editEndpointFragments: [String] =
            isReplyEdit
            ? ["updatecommentreplyendpoint", "editcommentendpoint", "editendpoint", "editcommand"]
            : ["updatecommentendpoint", "editcommentendpoint", "editendpoint", "editcommand"]
        let deleteTokenKeys = ["deleteToken", "deleteCommentToken", "deleteParams", "deleteCommentParams"]
        let pinTokenKeys = ["pinToken", "pinCommentToken", "pinParams", "pinCommentParams"]
        let unpinTokenKeys = ["unpinToken", "unpinCommentToken", "unpinParams", "unpinCommentParams"]
        let genericTokenKeys = [
            "token", "params", "actionParams", "performCommentActionParams", "actionToken",
            "endpointToken",
        ]

        func nonEmptyToken(_ value: Any?) -> String? {
            guard let string = value as? String, !string.isEmpty else { return nil }
            return string
        }

        func deepToken(_ object: Any?, keys: [String], depth: Int = 0) -> String? {
            guard depth < 16, let object else { return nil }
            if let dict = object as? [String: Any] {
                for key in keys {
                    if let found = nonEmptyToken(dict[key]) { return found }
                }
                for value in dict.values {
                    if let found = deepToken(value, keys: keys, depth: depth + 1) { return found }
                }
            } else if let array = object as? [Any] {
                for item in array {
                    if let found = deepToken(item, keys: keys, depth: depth + 1) { return found }
                }
            }
            return nil
        }

        func directToken(_ sources: [[String: Any]?], keys: [String]) -> String? {
            for source in sources {
                for key in keys {
                    if let found = nonEmptyToken(source?[key]) { return found }
                }
            }
            return nil
        }

        /// Token carried by one endpoint/command value: either the string
        /// itself, or a non-empty token-ish string nested anywhere inside it.
        func endpointValueToken(_ value: Any?, keys: [String]) -> String? {
            guard let value else { return nil }
            if let found = nonEmptyToken(value) { return found }
            return deepToken(value, keys: keys + genericTokenKeys)
        }

        /// The `performCommentActionEndpoint` token under a labelled menu
        /// item: its `action` string, else the first `actions` entry
        /// (limusic action_token / youtubei.js PerformCommentActionEndpoint).
        func performActionToken(in object: Any?, depth: Int = 0) -> String? {
            guard depth < 16, let object else { return nil }
            if let dict = object as? [String: Any] {
                for (key, value) in dict where key.lowercased() == "performcommentactionendpoint" {
                    guard let endpoint = value as? [String: Any] else { continue }
                    if let found = nonEmptyToken(endpoint["action"]) { return found }
                    if let actions = endpoint["actions"] as? [Any] {
                        for action in actions {
                            if let found = nonEmptyToken(action) { return found }
                        }
                    }
                }
                for value in dict.values {
                    if let found = performActionToken(in: value, depth: depth + 1) { return found }
                }
            } else if let array = object as? [Any] {
                for item in array {
                    if let found = performActionToken(in: item, depth: depth + 1) { return found }
                }
            }
            return nil
        }

        /// Finds e.g. `editCommentEndpoint` / `editCommand` fields (any casing,
        /// anywhere in the given dicts) and extracts their token, if present.
        /// Pin lookups deliberately skip `unpin…` fields.
        func endpointFieldToken(
            _ sources: [[String: Any]?], fragments: [String], keys: [String], skipUnpin: Bool = false
        ) -> String? {
            for source in sources {
                guard let source else { continue }
                for (key, value) in source {
                    let lower = key.lowercased()
                    if skipUnpin && lower.contains("unpin") { continue }
                    guard fragments.contains(where: { lower.contains($0) }) else { continue }
                    if let found = endpointValueToken(value, keys: keys) { return found }
                }
            }
            return nil
        }

        /// Label classifying a menu-item dict, from an explicit action string
        /// (`Edit`/`DELETE`/`pin`…) or a title/text run.
        func menuItemLabel(_ dict: [String: Any]) -> String? {
            for key in ["action", "actionType", "type", "kind"] {
                if let label = dict[key] as? String, !label.isEmpty { return label }
            }
            for key in ["title", "text", "label"] {
                if let label = dict[key] as? String, !label.isEmpty { return label }
                if let textDict = dict[key] as? [String: Any],
                    let label = extractText(textDict), !label.isEmpty
                {
                    return label
                }
            }
            return nil
        }

        /// Extracts tokens from classified menu items (`Edit`/`Delete`/`Pin`/
        /// `Unpin`) and `…Endpoint`/`…Command` fields inside menu subtrees
        /// (`actionMenu`, `menu`, `menuEndpoint`, toolbar surfaces…).
        func menuTokens(
            in object: Any?
        ) -> CommentActionTokens {
            var result = CommentActionTokens()
            func walk(_ obj: Any, depth: Int) {
                guard depth < 16 else { return }
                if let dict = obj as? [String: Any] {
                    if result.unpin == nil,
                        let found = endpointFieldToken(
                            [dict], fragments: ["unpincommentendpoint", "unpinendpoint", "unpincommand"],
                            keys: unpinTokenKeys)
                    {
                        result.unpin = found
                    }
                    if result.pin == nil,
                        let found = endpointFieldToken(
                            [dict], fragments: ["pincommentendpoint", "pinendpoint", "pincommand"],
                            keys: pinTokenKeys, skipUnpin: true)
                    {
                        result.pin = found
                    }
                    if result.edit == nil,
                        let found = endpointFieldToken(
                            [dict], fragments: editEndpointFragments,
                            keys: editTokenKeys)
                    {
                        result.edit = found
                    }
                    if result.delete == nil,
                        let found = endpointFieldToken(
                            [dict],
                            fragments: ["deletecommentendpoint", "deleteendpoint", "deletecommand"],
                            keys: deleteTokenKeys)
                    {
                        result.delete = found
                    }
                    if let label = menuItemLabel(dict) {
                        let lower = label.lowercased()
                        if lower.contains("unpin"), result.unpin == nil {
                            result.unpin =
                                performActionToken(in: dict)
                                ?? deepToken(dict, keys: unpinTokenKeys + genericTokenKeys)
                        } else if lower.contains("pin"), result.pin == nil {
                            result.pin =
                                performActionToken(in: dict)
                                ?? deepToken(dict, keys: pinTokenKeys + genericTokenKeys)
                        } else if lower.contains("edit"), result.edit == nil {
                            result.edit = deepToken(dict, keys: editTokenKeys + genericTokenKeys)
                        } else if lower.contains("delete"), result.delete == nil {
                            result.delete =
                                performActionToken(in: dict)
                                ?? deepToken(dict, keys: deleteTokenKeys + genericTokenKeys)
                        }
                    }
                    for value in dict.values { walk(value, depth: depth + 1) }
                } else if let array = obj as? [Any] {
                    for item in array { walk(item, depth: depth + 1) }
                }
            }
            if let object { walk(object, depth: 0) }
            return result
        }

        /// Full token resolution for one comment from its candidate dicts:
        /// plain fields, then `…Endpoint`/`…Command` fields, then exact token
        /// keys at any depth, then classified menu items in the menu subtrees.
        func actionTokens(
            sources: [[String: Any]?], menuSources: [Any?]
        ) -> CommentActionTokens {
            var edit = directToken(sources, keys: editTokenKeys)
            var delete = directToken(sources, keys: deleteTokenKeys)
            var pin = directToken(sources, keys: pinTokenKeys)
            var unpin = directToken(sources, keys: unpinTokenKeys)
            if unpin == nil {
                unpin = endpointFieldToken(
                    sources, fragments: ["unpincommentendpoint", "unpinendpoint", "unpincommand"],
                    keys: unpinTokenKeys)
            }
            if pin == nil {
                pin = endpointFieldToken(
                    sources, fragments: ["pincommentendpoint", "pinendpoint", "pincommand"],
                    keys: pinTokenKeys, skipUnpin: true)
            }
            if edit == nil {
                edit = endpointFieldToken(
                    sources, fragments: editEndpointFragments,
                    keys: editTokenKeys)
            }
            if delete == nil {
                delete = endpointFieldToken(
                    sources, fragments: ["deletecommentendpoint", "deleteendpoint", "deletecommand"],
                    keys: deleteTokenKeys)
            }
            if edit == nil { edit = sources.lazy.compactMap { deepToken($0, keys: editTokenKeys) }.first }
            if delete == nil {
                delete = sources.lazy.compactMap { deepToken($0, keys: deleteTokenKeys) }.first
            }
            if pin == nil { pin = sources.lazy.compactMap { deepToken($0, keys: pinTokenKeys) }.first }
            if unpin == nil {
                unpin = sources.lazy.compactMap { deepToken($0, keys: unpinTokenKeys) }.first
            }
            if edit == nil || delete == nil || pin == nil || unpin == nil {
                for menuSource in menuSources {
                    let found = menuTokens(in: menuSource)
                    if edit == nil { edit = found.edit }
                    if delete == nil { delete = found.delete }
                    if pin == nil { pin = found.pin }
                    if unpin == nil { unpin = found.unpin }
                }
            }
            return CommentActionTokens(edit: edit, delete: delete, pin: pin, unpin: unpin)
        }

        return actionTokens(sources: sources, menuSources: menuSources)
    }

    // swiftlint:enable function_body_length
}

/// YT-06 tokens captured from one comment's payload; every field is nil
/// unless the server actually supplied a non-empty token string.
private struct CommentActionTokens {
    var edit: String?
    var delete: String?
    var pin: String?
    var unpin: String?
}

// MARK: - CommentWriteAPI (W10)

/// Server-token comment writes (delete/edit) behind a narrow seam so
/// `CommentsController` can gate and roll back without depending on the
/// concrete transport. Defined here rather than in `InnerTubeAPIProtocol`
/// to stay inside this task's file ownership; fold into that protocol when
/// the integrator next touches it. Pin is deliberately absent: no verified
/// public endpoint shape for it was found (W10 research, re-verified V3
/// 2026-12-20 and W18 2026-12-21 against youtubei.js/NewPipeExtractor/
/// LibreTube/yt-dlp/FreeTube/Invidious/SmartTube — see the
/// Comment writes MARK above for the exact capture that would unblock a
/// `pinComment(actionToken:)` method mirroring `deleteComment`).
/// Translate (W17) is present because its send shape IS verified —
/// youtubei.js builds the type-22 action locally from the comment text;
/// it needs no captured token.
public protocol CommentWriteAPI: AnyObject, Sendable {
    /// Replays a captured `performCommentActionEndpoint` delete token.
    func deleteComment(actionToken: String) async throws
    /// Replays captured update params (`comment/update_comment` for a
    /// top-level comment, `comment/update_comment_reply` for a reply).
    func editComment(token: String, isReply: Bool, text: String) async throws
    /// Translates comment text to a target language (e.g. `"en"`) by
    /// sending the locally built type-22 action, returning YouTube's
    /// translated text (`translatedContent.content`).
    func translateComment(text: String, targetLanguage: String) async throws -> String
}

extension InnerTubeAPI: CommentWriteAPI {}
