import Foundation
import os

private let liveLog = Logger(subsystem: appSubsystem, category: "InnerTubeLiveChat")

// MARK: - Live stream metadata + read-only live chat

/// Accumulator for the defensive `/next` live-info walk. YouTube spreads live
/// signals across `videoPrimaryInfoRenderer`, `microformat.liveBroadcastDetails`,
/// and `upcomingEventData` depending on client/locale, so every field is optional.
private struct LiveInfoAccumulator {
    var isLive = false
    var isUpcoming = false
    var startTimestamp: Date?
    var endTimestamp: Date?
    var viewerCountText: String?

    mutating func makeInfo() -> LiveStreamInfo? {
        if let text = viewerCountText, text.lowercased().contains("watching") {
            isLive = true
        }
        guard isLive || isUpcoming || startTimestamp != nil || endTimestamp != nil else { return nil }
        if isLive { isUpcoming = false }
        return LiveStreamInfo(
            isLive: isLive,
            isUpcoming: isUpcoming,
            startTimestamp: startTimestamp,
            endTimestamp: endTimestamp,
            viewerCountText: viewerCountText
        )
    }
}

extension InnerTubeAPI {

    // MARK: - Read-only live chat endpoint

    /// Fetches one page of live chat for a continuation token from `/next`.
    /// Uses the WEB client context (the TV client's chat shape is undocumented
    /// and unverified), mirroring `post(endpoint:body:)` used by comments.
    ///
    /// NOTE: YouTube's live-chat endpoints are undocumented and can change shape;
    /// the parser is deliberately tolerant and throws `APIError.unavailable` when
    /// the response has no recognisable `liveChatContinuation`, so the UI can show
    /// its graceful "Chat unavailable" state instead of crashing.
    public func fetchLiveChatPage(continuation: String) async throws -> LiveChatPage {
        let token = continuation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            throw APIError.unavailable("Live chat is unavailable.")
        }
        let body = makeBody(client: webClientContext, continuationToken: token)
        let data = try await post(endpoint: "live_chat/get_live_chat", body: body)
        if data["error"] != nil {
            throw APIError.unavailable("Live chat is unavailable.")
        }
        return try parseLiveChatPage(from: data)
    }

    /// Convenience for callers without a cached `/next`: fetches `/next` for
    /// `videoId`, extracts the live-chat continuation, then requests the first page.
    /// Returns `nil` when chat is off or `/next` has no live-chat token.
    public func fetchLiveChatPage(videoId: String) async throws -> LiveChatPage? {
        guard let token = try await fetchLiveChatContinuation(videoId: videoId) else { return nil }
        return try await fetchLiveChatPage(continuation: token)
    }

    /// Fetches `/next` for `videoId` and returns only the live-chat continuation
    /// token (nil when the video has no live chat panel).
    public func fetchLiveChatContinuation(videoId: String) async throws -> String? {
        var body = makeBody(client: webClientContext)
        body["videoId"] = videoId
        let data = try await post(endpoint: "next", body: body)
        return parseLiveChatContinuation(from: data)
    }

    // MARK: - VOD chat replay (W17, verified shape)
    //
    // Evidence (public sources, checked 2026-12-20):
    //  - Initial token + replay flag: the `/next` `liveChatRenderer` carries
    //    `continuations[0].reloadContinuationData.continuation` and, for a
    //    finished stream's recorded chat, `isReplay: true` — LuanRT/YouTube.js
    //    `src/parser/classes/LiveChat.ts` (`data.isReplay`,
    //    `continuations[0].reloadContinuationData.continuation`), reached via
    //    `conversationBar.liveChatRenderer` in yt-dlp's `_video.py` initial-data
    //    walk. Our `parseLiveChatContinuation` already extracted that token
    //    (it is stored on `NextInfo.liveChatContinuation` for VODs too); only
    //    the `isReplay` flag was discarded, which `parseLiveChatContinuationInfo`
    //    now also returns.
    //  - Page endpoint: `POST live_chat/get_live_chat_replay` with body
    //    `{context, continuation}` on the WEB client — YouTube.js
    //    `src/parser/youtube/LiveChat.ts` `#pollLivechat` selects exactly this
    //    endpoint when `is_replay` (vs `live_chat/get_live_chat` when live),
    //    and yt-dlp `yt_dlp/downloader/youtube_live_chat.py` posts
    //    `{context: <WEB innertube_context>, continuation}` to
    //    `https://www.youtube.com/youtubei/v1/live_chat/get_live_chat_replay?key=<apiKey>`
    //    — byte-for-byte the transport of `post(endpoint:body:)` below
    //    (`baseURL` is that same `www.youtube.com/youtubei/v1` + WEB context).
    //    YouTube.js sends no `currentPlayerState`; yt-dlp additionally sends
    //    `currentPlayerState.playerOffsetMs` (last offset − 5 s) for download
    //    pacing/seek sync. We follow YouTube.js: sequential paging from the
    //    start is driven purely by the continuation token.
    //  - Page shape: `continuationContents.liveChatContinuation` (identical
    //    wrapper to live), whose `actions` wrap each item as
    //    `replayChatItemAction {actions: [addChatItemAction…], videoOffsetTimeMsec}`
    //    and whose next token is
    //    `continuations[0].liveChatReplayContinuationData.continuation` —
    //    YouTube.js `src/parser/continuations.ts` (`LiveChatContinuation`,
    //    replay branch) + `src/parser/classes/livechat/ReplayChatItemAction.ts`;
    //    yt-dlp `parse_actions_replay` reads the same two fields. The nested
    //    `addChatItemAction` items are the same `liveChatTextMessageRenderer` /
    //    `liveChatPaidRenderer` shapes the live parser already handles.
    //  - First page: YouTube.js notes the header only exists in the first
    //    response and re-polls immediately with its continuation; yt-dlp
    //    instead seeds from the `live_chat_replay?continuation=…` HTML page.
    //    We follow YouTube.js (API-first): a header-only first page parses to
    //    zero messages plus the next continuation, and the replay section
    //    fetches one more page instead of showing an empty chat.
    //  - NewPipeExtractor: no live-chat extractor shape was taken from it —
    //    the current `dev` tree (and checked tags v0.22.1…v0.27.2) contains no
    //    `YoutubeLiveChatExtractor` (tree search finds only
    //    `YoutubeLiveChatInfoItemExtractor`), so the two sources above are the
    //    verification basis. No continuation params beyond `{context,
    //    continuation}` are sent; nothing here is guessed.

    /// Fetches one page of VOD chat replay for a continuation token.
    /// Mirrors `fetchLiveChatPage(continuation:)` (same WEB transport and
    /// tolerant parser) but posts to `live_chat/get_live_chat_replay`, the
    /// only endpoint that serves recorded chat (see evidence block above).
    public func fetchLiveChatReplayPage(continuation: String) async throws -> LiveChatPage {
        let token = continuation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            throw APIError.unavailable("Live chat replay is unavailable.")
        }
        let body = makeBody(client: webClientContext, continuationToken: token)
        let data = try await post(endpoint: "live_chat/get_live_chat_replay", body: body)
        if data["error"] != nil {
            throw APIError.unavailable("Live chat replay is unavailable.")
        }
        return try parseLiveChatPage(from: data)
    }

    /// Fetches `/next` for `videoId` and returns the replay continuation token,
    /// or `nil` when the video is live, has no chat panel, or its chat panel
    /// is not flagged `isReplay` (i.e. there is no recorded chat to replay).
    public func fetchLiveChatReplayContinuation(videoId: String) async throws -> String? {
        var body = makeBody(client: webClientContext)
        body["videoId"] = videoId
        let data = try await post(endpoint: "next", body: body)
        guard let info = parseLiveChatContinuationInfo(from: data), info.isReplay else { return nil }
        return info.token
    }

    /// Convenience mirroring `fetchLiveChatPage(videoId:)`: extracts the replay
    /// token from `/next`, then requests the first replay page. Returns `nil`
    /// when the video has no chat replay.
    public func fetchLiveChatReplayPage(videoId: String) async throws -> LiveChatPage? {
        guard let token = try await fetchLiveChatReplayContinuation(videoId: videoId) else { return nil }
        return try await fetchLiveChatReplayPage(continuation: token)
    }

    /// Like `parseLiveChatContinuation`, but also reports the renderer's
    /// `isReplay` flag (absent/false for live chat). Preference order mirrors
    /// `parseLiveChatContinuation`: any `liveChatRenderer` token first, then
    /// the live-chat engagement panel. Never returns a comments token.
    func parseLiveChatContinuationInfo(from json: [String: Any]) -> LiveChatContinuationInfo? {
        if let info = findLiveChatRendererInfo(in: json, depth: 0) {
            return info
        }
        guard let panels = json["engagementPanels"] as? [[String: Any]] else { return nil }
        for panel in panels {
            guard let pslr = panel["engagementPanelSectionListRenderer"] as? [String: Any] else { continue }
            guard isLiveChatPanel(pslr) else { continue }
            let content = pslr["content"] ?? pslr
            if let info = findLiveChatRendererInfo(in: content, depth: 0) { return info }
            if let token = findLiveChatToken(in: content, depth: 0) {
                return LiveChatContinuationInfo(token: token, isReplay: false)
            }
        }
        return nil
    }

    /// Depth-limited mirror of `findLiveChatRendererToken` that keeps the
    /// `isReplay` flag of the renderer the token was found in.
    private func findLiveChatRendererInfo(in obj: Any, depth: Int) -> LiveChatContinuationInfo? {
        guard depth < 30 else { return nil }
        if let dict = obj as? [String: Any] {
            if let renderer = dict["liveChatRenderer"] as? [String: Any],
                let token = findLiveChatToken(in: renderer, depth: 0)
            {
                return LiveChatContinuationInfo(
                    token: token, isReplay: (renderer["isReplay"] as? Bool) == true)
            }
            for value in dict.values {
                if let info = findLiveChatRendererInfo(in: value, depth: depth + 1) { return info }
            }
        } else if let array = obj as? [Any] {
            for item in array {
                if let info = findLiveChatRendererInfo(in: item, depth: depth + 1) { return info }
            }
        }
        return nil
    }

    // MARK: - Live chat send (W12 verified shape)
    //
    // Evidence (public sources, checked 2026-12-19):
    //  - Endpoint/body: `POST live_chat/send_message` with
    //    `{context, params, richMessage: {textSegments: [{text}]},
    //    clientMessageId: <uuid>}` — LuanRT/YouTube.js
    //    `src/parser/youtube/LiveChat.ts` `LiveChat.sendMessage(text:)`,
    //    sigvt/masterchat `src/masterchat.ts` `sendMessage(_:)`, Koda
    //    `data/youtube/LiveChat.kt` `sendLiveChatMessage(params:text:)`
    //    ("verified against the live API, August 2026"), and
    //    Stream-Tube-Desktop `src/api/auth.rs` `send_live_chat`.
    //  - `params` is replayed verbatim from the server (never built locally):
    //    Koda reads it from the first poll's
    //    `liveChatContinuation.actionPanel...sendLiveChatMessageEndpoint.params`;
    //    StreamTube deep-finds `sendLiveChatMessageEndpoint` in the `/next`
    //    liveChatRenderer, else in the first poll. Local construction
    //    (YouTube.js `LiveMessageParams` in `protos/misc/params.proto`;
    //    StreamTube `built_chat_params`) needs the channel id and the sources
    //    disagree on field 2 (1 vs masterchat's 2), and StreamTube documents
    //    hand-built/TV params failing with "Precondition check failed" (#481)
    //    — so the server token on the WEB transport is the proven path.
    //  - Auth: WEB client + SAPISIDHASH (masterchat `buildAuthHeaders`, Koda
    //    `WebApi.postWatchApi` `authenticate(...)`). The TV Bearer context is
    //    not used for sending; without a SAPISID this throws
    //    `APIError.notAuthenticated` and nothing is posted.
    //  - Response: success echoes the accepted message back as
    //    `actions[0].addChatItemAction` (Koda, masterchat, YouTube.js);
    //    `timeoutDurationUsec` means the account is timed out (masterchat);
    //    otherwise an `errorMessage`/restricted-participation renderer (or a
    //    toast action, masterchat's invalid-params note) carries the reason
    //    (Koda, StreamTube). yt-dlp implements no send at all (read-only
    //    `yt_dlp/downloader/youtube_live_chat.py`) — the shape above is from
    //    the four clients that do send.

    /// Sends one live-chat message and returns the echoed message(s) from the
    /// accepted response (the same `addChatItemAction` items a later poll
    /// returns, so callers can append + dedupe by id). Throws
    /// `APIError.notAuthenticated` without a SAPISID session, and
    /// `APIError.unavailable` when chat has no sendable input (not live,
    /// chat off, or restricted), the account is timed out, or YouTube
    /// rejects the message with a reason. No request is posted in the
    /// no-SAPISID / no-send-params cases.
    public func sendLiveChatMessage(videoId: String, text: String) async throws -> [LiveChatMessage] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedVideoId = videoId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmedVideoId.isEmpty else {
            throw APIError.unavailable("Live chat is unavailable.")
        }
        guard let sid = sapisid, !sid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw APIError.notAuthenticated
        }
        guard let params = try await fetchLiveChatSendParams(videoId: trimmedVideoId) else {
            throw APIError.unavailable("Live chat is unavailable.")
        }
        var body = makeBody(client: webClientContext)
        body["params"] = params
        body["richMessage"] = ["textSegments": [["text": trimmed]]]
        body["clientMessageId"] = UUID().uuidString.lowercased()
        let data = try await postLiveChatSendMessage(body: body, videoId: trimmedVideoId)
        let echo = try parseLiveChatSendResponse(from: data)
        liveLog.notice(
            "sendLiveChatMessage videoId=\(trimmedVideoId, privacy: .public) chars=\(trimmed.count, privacy: .public) echo=\(echo.count, privacy: .public)"
        )
        return echo
    }

    /// Derives the server-issued send params for `videoId`: deep-find under
    /// the `/next` liveChatRenderer first (StreamTube `web_chat_params`),
    /// else the first `get_live_chat` poll's actionPanel (Koda
    /// `pollLiveChat`). `nil` when neither carries a send button (chat off,
    /// not live, or participation restricted — the input renderer is then
    /// absent per Koda's poll parser).
    private func fetchLiveChatSendParams(videoId: String) async throws -> String? {
        var nextBody = makeBody(client: webClientContext)
        nextBody["videoId"] = videoId
        let nextData = try await post(endpoint: "next", body: nextBody)
        if let renderer = findLiveChatRendererDict(in: nextData, depth: 0),
            let params = findSendLiveChatMessageParams(in: renderer, depth: 0)
        {
            return params
        }
        guard let token = parseLiveChatContinuation(from: nextData) else { return nil }
        let pollBody = makeBody(client: webClientContext, continuationToken: token)
        let pollData = try await post(endpoint: "live_chat/get_live_chat", body: pollBody)
        return parseLiveChatSendParams(from: pollData)
    }

    /// Extracts send params from a `get_live_chat` poll response: the exact
    /// Koda actionPanel path first, then a deep find inside the
    /// `liveChatContinuation` (StreamTube `find_params` on the poll).
    func parseLiveChatSendParams(from json: [String: Any]) -> String? {
        guard let live = findLiveChatContinuation(in: json, depth: 0) else { return nil }
        if let params = sendParamsFromActionPanel(in: live) { return params }
        return findSendLiveChatMessageParams(in: live, depth: 0)
    }

    private func sendParamsFromActionPanel(in live: [String: Any]) -> String? {
        let input = ((live["actionPanel"] as? [String: Any])?["liveChatMessageInputRenderer"] as? [String: Any])
        let button = (input?["sendButton"] as? [String: Any])?["buttonRenderer"] as? [String: Any]
        let endpoint = (button?["serviceEndpoint"] as? [String: Any])?["sendLiveChatMessageEndpoint"] as? [String: Any]
        let raw = (endpoint?["params"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? nil : raw
    }

    /// Depth-limited search for a `sendLiveChatMessageEndpoint` dict's
    /// `params` string inside a known live-chat subtree.
    private func findSendLiveChatMessageParams(in obj: Any, depth: Int) -> String? {
        guard depth < 30 else { return nil }
        if let dict = obj as? [String: Any] {
            if let endpoint = dict["sendLiveChatMessageEndpoint"] as? [String: Any],
                let raw = (endpoint["params"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                !raw.isEmpty
            {
                return raw
            }
            for value in dict.values {
                if let found = findSendLiveChatMessageParams(in: value, depth: depth + 1) { return found }
            }
        } else if let array = obj as? [Any] {
            for item in array {
                if let found = findSendLiveChatMessageParams(in: item, depth: depth + 1) { return found }
            }
        }
        return nil
    }

    private func findLiveChatRendererDict(in obj: Any, depth: Int) -> [String: Any]? {
        guard depth < 30 else { return nil }
        if let dict = obj as? [String: Any] {
            if let renderer = dict["liveChatRenderer"] as? [String: Any] { return renderer }
            for value in dict.values {
                if let found = findLiveChatRendererDict(in: value, depth: depth + 1) { return found }
            }
        } else if let array = obj as? [Any] {
            for item in array {
                if let found = findLiveChatRendererDict(in: item, depth: depth + 1) { return found }
            }
        }
        return nil
    }

    /// Parses a `live_chat/send_message` response. Returns the echoed
    /// messages on acceptance; throws `APIError.unavailable` with the
    /// server's reason on timeout/rejection, or a generic refusal when the
    /// response carries no recognisable echo (e.g. attestation-only).
    private func parseLiveChatSendResponse(from json: [String: Any]) throws -> [LiveChatMessage] {
        if json["error"] != nil {
            throw APIError.unavailable("Message not sent.")
        }
        if json["timeoutDurationUsec"] != nil {
            throw APIError.unavailable("You are timed out from this chat.")
        }
        var echo: [LiveChatMessage] = []
        if let actions = json["actions"] as? [[String: Any]] {
            for action in actions {
                echo.append(contentsOf: parseLiveChatAction(action))
            }
        }
        if !echo.isEmpty { return echo }
        if let reason = liveChatSendRejectionReason(in: json, depth: 0) {
            throw APIError.unavailable(reason)
        }
        throw APIError.unavailable("Message not sent.")
    }

    /// Rejection reason from a refused send response, depth-limited: an
    /// `errorMessage` renderer (Koda/StreamTube), a restricted-participation
    /// renderer, or the invalid-params toast action (masterchat note).
    private func liveChatSendRejectionReason(in obj: Any, depth: Int) -> String? {
        guard depth < 30 else { return nil }
        if let dict = obj as? [String: Any] {
            for key in ["errorMessage", "liveChatRestrictedParticipationRenderer"] {
                if let renderer = dict[key] as? [String: Any],
                    let reason = rejectionReasonText(in: renderer)
                {
                    return reason
                }
            }
            if let toast = dict["liveChatAddToToastAction"] as? [String: Any],
                let item = toast["item"] as? [String: Any],
                let textRenderer = item["notificationTextRenderer"] as? [String: Any],
                let successText = textRenderer["successResponseText"] as? [String: Any],
                let reason = extractText(successText)?.trimmingCharacters(in: .whitespacesAndNewlines),
                !reason.isEmpty
            {
                return reason
            }
            for value in dict.values {
                if let found = liveChatSendRejectionReason(in: value, depth: depth + 1) { return found }
            }
        } else if let array = obj as? [Any] {
            for item in array {
                if let found = liveChatSendRejectionReason(in: item, depth: depth + 1) { return found }
            }
        }
        return nil
    }

    private func rejectionReasonText(in renderer: [String: Any]) -> String? {
        let candidates: [[String: Any]] = [
            (renderer["message"] as? [String: Any]) ?? [:],
            renderer,
        ]
        for candidate in candidates {
            if let text = extractText(candidate)?.trimmingCharacters(in: .whitespacesAndNewlines),
                !text.isEmpty
            {
                return text
            }
        }
        return nil
    }

    /// WEB `live_chat/send_message` transport: www.youtube.com + api key with
    /// SAPISIDHASH auth, mirroring `postWebCreator`'s WEB auth pattern
    /// (the WEB client rejects the TV Bearer token). Throws
    /// `APIError.notAuthenticated` when no SAPISID session is present.
    private func postLiveChatSendMessage(body: [String: Any], videoId: String) async throws -> [String: Any] {
        guard let sid = sapisid, !sid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw APIError.notAuthenticated
        }
        guard
            var comps = URLComponents(
                url: baseURL.appendingPathComponent("live_chat/send_message"), resolvingAgainstBaseURL: false)
        else {
            throw APIError.invalidURL("live_chat/send_message")
        }
        comps.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        guard let url = comps.url else { throw APIError.invalidURL("live_chat/send_message") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue(InnerTubeClients.Web.nameID, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(InnerTubeClients.Web.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue(Self.sapisidhash(sapisid: sid), forHTTPHeaderField: "Authorization")
        request.setValue("1", forHTTPHeaderField: "X-Origin")
        activeChannel.apply(to: &request)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        liveLog.notice("POST /live_chat/send_message [WEB+SAPISIDHASH]")
        let (data, response) = try await performInnerTubeRequest(request, videoId: videoId)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            liveLog.error("❌ HTTP \(statusCode, privacy: .public) for /live_chat/send_message")
            throw APIError.httpError(statusCode)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.decodingError("Root JSON is not a dictionary")
        }
        return json
    }

    // MARK: - Testing hooks

    func parseLiveChatPageForTesting(_ json: [String: Any]) throws -> LiveChatPage {
        try parseLiveChatPage(from: json)
    }

    func parseLiveStreamInfoForTesting(_ json: [String: Any]) -> LiveStreamInfo? {
        parseLiveStreamInfo(from: json)
    }

    func parseLiveChatContinuationForTesting(_ json: [String: Any]) -> String? {
        parseLiveChatContinuation(from: json)
    }

    func parseLiveChatContinuationInfoForTesting(_ json: [String: Any]) -> LiveChatContinuationInfo? {
        parseLiveChatContinuationInfo(from: json)
    }

    func parseLiveChatSendParamsForTesting(_ json: [String: Any]) -> String? {
        parseLiveChatSendParams(from: json)
    }

    func parseLiveChatSendResponseForTesting(_ json: [String: Any]) throws -> [LiveChatMessage] {
        try parseLiveChatSendResponse(from: json)
    }

    // MARK: - /next live info parser

    /// Extracts live/upcoming metadata defensively from a `/next` payload.
    /// Recognises:
    ///  - `videoViewCountRenderer.{isLive, shortViewCount, viewCount}`
    ///  - `videoPrimaryInfoRenderer.isLive`
    ///  - `liveBroadcastDetails.{isLiveNow, startTimestamp, endTimestamp}`
    ///  - `upcomingEventData.{startTime, upcomingEventText}`
    func parseLiveStreamInfo(from json: [String: Any]) -> LiveStreamInfo? {
        var accumulator = LiveInfoAccumulator()
        func walk(_ obj: Any, depth: Int = 0) {
            guard depth < 40 else { return }
            if let dict = obj as? [String: Any] {
                if let countRenderer = dict["videoViewCountRenderer"] as? [String: Any] {
                    if accumulator.viewerCountText == nil {
                        accumulator.viewerCountText = viewerCountText(from: countRenderer)
                    }
                    if (countRenderer["isLive"] as? Bool) == true { accumulator.isLive = true }
                }
                if let primary = dict["videoPrimaryInfoRenderer"] as? [String: Any] {
                    if (primary["isLive"] as? Bool) == true { accumulator.isLive = true }
                    if let countRenderer =
                        (primary["viewCount"] as? [String: Any])?["videoViewCountRenderer"] as? [String: Any]
                    {
                        if accumulator.viewerCountText == nil {
                            accumulator.viewerCountText = viewerCountText(from: countRenderer)
                        }
                        if (countRenderer["isLive"] as? Bool) == true { accumulator.isLive = true }
                    }
                }
                if let details = dict["liveBroadcastDetails"] as? [String: Any] {
                    mergeLiveBroadcastDetails(details, into: &accumulator)
                }
                if let upcoming = dict["upcomingEventData"] as? [String: Any] {
                    mergeUpcomingEventData(upcoming, into: &accumulator)
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let array = obj as? [Any] {
                for item in array { walk(item, depth: depth + 1) }
            }
        }
        walk(json)
        return accumulator.makeInfo()
    }

    private func viewerCountText(from renderer: [String: Any]) -> String? {
        let short = (renderer["shortViewCount"] as? [String: Any]).flatMap { extractText($0) }
        let full = (renderer["viewCount"] as? [String: Any]).flatMap { extractText($0) }
        return [short, full]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    private func mergeLiveBroadcastDetails(
        _ details: [String: Any], into accumulator: inout LiveInfoAccumulator
    ) {
        let liveNow = details["isLiveNow"] as? Bool
        if liveNow == true { accumulator.isLive = true }
        if (details["isUpcoming"] as? Bool) == true { accumulator.isUpcoming = true }
        if let start = parseLiveTimestamp(details["startTimestamp"]) {
            accumulator.startTimestamp = accumulator.startTimestamp ?? start
        }
        if let end = parseLiveTimestamp(details["endTimestamp"]) {
            accumulator.endTimestamp = accumulator.endTimestamp ?? end
        }
        // Some WEB responses omit an explicit upcoming flag but expose a future
        // startTimestamp with no endTimestamp and isLiveNow == false.
        if liveNow == false, accumulator.endTimestamp == nil,
            let start = accumulator.startTimestamp, start > Date()
        {
            accumulator.isUpcoming = true
        }
    }

    private func mergeUpcomingEventData(
        _ upcoming: [String: Any], into accumulator: inout LiveInfoAccumulator
    ) {
        guard !upcoming.isEmpty else { return }
        accumulator.isUpcoming = true
        if let start = parseLiveTimestamp(upcoming["startTime"]) {
            accumulator.startTimestamp = accumulator.startTimestamp ?? start
        }
    }

    /// Parses an epoch-seconds timestamp (String or number) or ISO-8601 string.
    private func parseLiveTimestamp(_ raw: Any?) -> Date? {
        guard let raw else { return nil }
        if let string = raw as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if let seconds = TimeInterval(trimmed), seconds > 0 {
                return Date(timeIntervalSince1970: seconds)
            }
            return ISO8601DateFormatter().date(from: trimmed)
        }
        if let number = raw as? NSNumber {
            let seconds = number.doubleValue
            return seconds > 0 ? Date(timeIntervalSince1970: seconds) : nil
        }
        if let value = raw as? Double {
            return value > 0 ? Date(timeIntervalSince1970: value) : nil
        }
        if let value = raw as? Int {
            return value > 0 ? Date(timeIntervalSince1970: TimeInterval(value)) : nil
        }
        return nil
    }

    // MARK: - Live chat continuation extraction (/next)

    /// Finds the live-chat continuation in a `/next` response. Handles both a
    /// top-level `liveChatRenderer` (e.g. `conversationBar`) and an engagement
    /// panel whose id/header identifies it as live chat. Never returns the
    /// comments panel's continuation.
    func parseLiveChatContinuation(from json: [String: Any]) -> String? {
        if let rendererToken = findLiveChatRendererToken(in: json, depth: 0) {
            return rendererToken
        }
        guard let panels = json["engagementPanels"] as? [[String: Any]] else { return nil }
        for panel in panels {
            guard let pslr = panel["engagementPanelSectionListRenderer"] as? [String: Any] else { continue }
            guard isLiveChatPanel(pslr) else { continue }
            let content = pslr["content"] ?? pslr
            if let token = findLiveChatToken(in: content, depth: 0) { return token }
        }
        return nil
    }

    private func findLiveChatRendererToken(in obj: Any, depth: Int) -> String? {
        guard depth < 30 else { return nil }
        if let dict = obj as? [String: Any] {
            if let renderer = dict["liveChatRenderer"] as? [String: Any],
                let token = findLiveChatToken(in: renderer, depth: 0)
            {
                return token
            }
            for value in dict.values {
                if let token = findLiveChatRendererToken(in: value, depth: depth + 1) { return token }
            }
        } else if let array = obj as? [Any] {
            for item in array {
                if let token = findLiveChatRendererToken(in: item, depth: depth + 1) { return token }
            }
        }
        return nil
    }

    private func isLiveChatPanel(_ pslr: [String: Any]) -> Bool {
        let panelId = (pslr["panelIdentifier"] as? String ?? "").lowercased()
        if panelId.contains("live-chat") || panelId.contains("live_chat") || panelId.contains("livechat") {
            return true
        }
        let header = pslr["header"] as? [String: Any]
        let titleRenderer = header?["engagementPanelTitleHeaderRenderer"] as? [String: Any]
        let title = ((titleRenderer?["title"] as? [String: Any]).flatMap { extractText($0) } ?? "").lowercased()
        return title.contains("live chat") || title.contains("livechat") || title == "chat"
    }

    /// Depth-limited search for a continuation token inside a known live-chat
    /// container (renderer or panel content). Prefers the live-chat continuation
    /// shapes before walking arbitrary nested dictionaries.
    private func findLiveChatToken(in obj: Any, depth: Int) -> String? {
        guard depth < 30 else { return nil }
        if let dict = obj as? [String: Any] {
            if let continuations = dict["continuations"] as? [[String: Any]],
                let token = continuationToken(in: continuations)
            {
                return token
            }
            if let token = directContinuationToken(in: dict) { return token }
            if let command = dict["continuationCommand"] as? [String: Any],
                let token = command["token"] as? String, !token.isEmpty
            {
                return token
            }
            for value in dict.values {
                if let token = findLiveChatToken(in: value, depth: depth + 1) { return token }
            }
        } else if let array = obj as? [Any] {
            for item in array {
                if let token = findLiveChatToken(in: item, depth: depth + 1) { return token }
            }
        }
        return nil
    }

    private func directContinuationToken(in dict: [String: Any]) -> String? {
        // `liveChatReplayContinuationData` is the replay-page next token
        // (YouTube.js `LiveChatContinuation` replay branch; W17 evidence
        // above). Listed last so live shapes keep their existing precedence.
        for key in [
            "reloadContinuationData", "invalidationContinuationData",
            "timedContinuationData", "nextContinuationData",
            "liveChatReplayContinuationData",
        ] {
            if let token = (dict[key] as? [String: Any])?["continuation"] as? String, !token.isEmpty {
                return token
            }
        }
        return nil
    }

    private func continuationToken(in continuations: [[String: Any]]) -> String? {
        for entry in continuations {
            if let token = directContinuationToken(in: entry) { return token }
            if let token = entry["continuation"] as? String, !token.isEmpty { return token }
        }
        return nil
    }

    /// Server-suggested wait before the next poll, from
    /// `timedContinuationData.timeoutMs` (preferred) or
    /// `nextContinuationData.timeoutMs` inside the page's `continuations`
    /// array, or directly on the `liveChatContinuation` dict. Defensive:
    /// accepts numbers and numeric strings; result clamped by `LiveChatPage`.
    /// Returns `nil` when no usable value is present.
    private func pollIntervalMs(in live: [String: Any]) -> Int? {
        let continuations = live["continuations"] as? [[String: Any]] ?? []
        for key in ["timedContinuationData", "nextContinuationData"] {
            for entry in continuations {
                if let data = entry[key] as? [String: Any],
                    let value = parsePollTimeoutMs(data["timeoutMs"] ?? data["timeout"])
                {
                    return value
                }
            }
            if let data = live[key] as? [String: Any],
                let value = parsePollTimeoutMs(data["timeoutMs"] ?? data["timeout"])
            {
                return value
            }
        }
        return nil
    }

    private func parsePollTimeoutMs(_ raw: Any?) -> Int? {
        guard let raw else { return nil }
        let value: Double?
        if let string = raw as? String {
            value = Double(string.trimmingCharacters(in: .whitespacesAndNewlines))
        } else if let number = raw as? NSNumber {
            value = number.doubleValue
        } else if let double = raw as? Double {
            value = double
        } else if let int = raw as? Int {
            value = Double(int)
        } else {
            value = nil
        }
        guard let value, value.isFinite, value > 0 else { return nil }
        return LiveChatPage.clampedPollIntervalMs(Int(value.rounded()))
    }

    // MARK: - Live chat page parser

    private func parseLiveChatPage(from json: [String: Any]) throws -> LiveChatPage {
        guard let live = findLiveChatContinuation(in: json, depth: 0) else {
            throw APIError.unavailable("Live chat is unavailable.")
        }
        var messages: [LiveChatMessage] = []
        if let actions = live["actions"] as? [[String: Any]] {
            for action in actions {
                messages.append(contentsOf: parseLiveChatAction(action))
            }
        } else if live["actions"] != nil {
            messages = parseMessageRenderers(in: live, depth: 0)
        }
        let continuation =
            (live["continuations"] as? [[String: Any]]).flatMap { continuationToken(in: $0) }
            ?? findLiveChatToken(in: live, depth: 0)
        let pollIntervalMs = pollIntervalMs(in: live)
        liveLog.debug(
            "parseLiveChatPage messages=\(messages.count, privacy: .public) continuation=\(continuation != nil, privacy: .public) pollIntervalMs=\(pollIntervalMs != nil, privacy: .public)"
        )
        return LiveChatPage(messages: messages, continuation: continuation, pollIntervalMs: pollIntervalMs)
    }

    private func findLiveChatContinuation(
        in obj: Any, depth: Int
    ) -> [String: Any]? {
        guard depth < 8 else { return nil }
        if let dict = obj as? [String: Any] {
            if let contents = dict["continuationContents"] as? [String: Any],
                let live = contents["liveChatContinuation"] as? [String: Any]
            {
                return live
            }
            if let live = dict["liveChatContinuation"] as? [String: Any] { return live }
            for value in dict.values {
                if let found = findLiveChatContinuation(in: value, depth: depth + 1) { return found }
            }
        } else if let array = obj as? [Any] {
            for item in array {
                if let found = findLiveChatContinuation(in: item, depth: depth + 1) { return found }
            }
        }
        return nil
    }

    private func parseLiveChatAction(_ action: [String: Any]) -> [LiveChatMessage] {
        // Replay pages wrap each item as
        // `replayChatItemAction {actions: [addChatItemAction…], videoOffsetTimeMsec}`
        // (W17 evidence above). Unwrap and stamp the video offset; the nested
        // actions parse through the unchanged live path below.
        if let replay = action["replayChatItemAction"] as? [String: Any] {
            var messages: [LiveChatMessage] = []
            if let nested = replay["actions"] as? [[String: Any]] {
                for subAction in nested {
                    messages.append(contentsOf: parseLiveChatAction(subAction))
                }
            }
            guard let offsetMs = parseReplayVideoOffsetMs(replay["videoOffsetTimeMsec"]) else {
                return messages
            }
            return messages.map { $0.withVideoOffsetMs(offsetMs) }
        }
        let item = (action["addChatItemAction"] as? [String: Any])?["item"] ?? action
        return parseMessageRenderers(in: item, depth: 0)
    }

    /// `videoOffsetTimeMsec` is a milliseconds-since-video-start string in
    /// replay responses; accepts numbers defensively. `nil` when absent or
    /// not a finite non-negative value.
    private func parseReplayVideoOffsetMs(_ raw: Any?) -> Int? {
        guard let raw else { return nil }
        let value: Double?
        if let string = raw as? String {
            value = Double(string.trimmingCharacters(in: .whitespacesAndNewlines))
        } else if let number = raw as? NSNumber {
            value = number.doubleValue
        } else if let double = raw as? Double {
            value = double
        } else if let int = raw as? Int {
            value = Double(int)
        } else {
            value = nil
        }
        guard let value, value.isFinite, value >= 0 else { return nil }
        return Int(value.rounded())
    }

    /// Depth-limited search for `liveChatTextMessageRenderer` /
    /// `liveChatPaidRenderer` inside one action's item. Unknown renderers are
    /// ignored cleanly.
    private func parseMessageRenderers(in obj: Any, depth: Int) -> [LiveChatMessage] {
        guard depth < 8 else { return [] }
        if let dict = obj as? [String: Any] {
            if let renderer = dict["liveChatTextMessageRenderer"] as? [String: Any] {
                return parseLiveChatMessage(renderer, isPaid: false).map { [$0] } ?? []
            }
            if let renderer = dict["liveChatPaidRenderer"] as? [String: Any] {
                return parseLiveChatMessage(renderer, isPaid: true).map { [$0] } ?? []
            }
            var result: [LiveChatMessage] = []
            for value in dict.values {
                result.append(contentsOf: parseMessageRenderers(in: value, depth: depth + 1))
            }
            return result
        } else if let array = obj as? [Any] {
            var result: [LiveChatMessage] = []
            for item in array {
                result.append(contentsOf: parseMessageRenderers(in: item, depth: depth + 1))
            }
            return result
        }
        return []
    }

    private func parseLiveChatMessage(_ renderer: [String: Any], isPaid: Bool) -> LiveChatMessage? {
        let rawText =
            (renderer["message"] as? [String: Any]).flatMap { extractText($0) }
            ?? (renderer["message"] as? String) ?? ""
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawAuthor =
            (renderer["authorName"] as? [String: Any]).flatMap { extractText($0) }
            ?? (renderer["authorName"] as? String) ?? ""
        let author = rawAuthor.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawAmount =
            (renderer["purchaseAmountText"] as? [String: Any]).flatMap { extractText($0) }
            ?? (renderer["purchaseAmountText"] as? String) ?? ""
        let amount = rawAmount.trimmingCharacters(in: .whitespacesAndNewlines)
        let timestamp =
            parseLiveChatTimestamp(renderer["timestampUsec"])
            ?? parseLiveChatTimestamp(renderer["timestamp"])
        guard !text.isEmpty || !amount.isEmpty else { return nil }
        let rawID = (renderer["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fallbackID =
            "\(Int((timestamp?.timeIntervalSince1970 ?? 0) * 1_000_000))-\(author)-\(text.prefix(24))"
        let avatarURL: URL? = {
            let thumbs = (renderer["authorPhoto"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
            guard let raw = thumbs?.last?["url"] as? String, !raw.isEmpty else { return nil }
            return URL(string: raw.hasPrefix("//") ? "https:\(raw)" : raw)
        }()
        return LiveChatMessage(
            id: rawID.isEmpty ? fallbackID : rawID,
            author: author,
            authorAvatarURL: avatarURL,
            text: text,
            timestamp: timestamp,
            isPaid: isPaid,
            paidAmountText: amount.isEmpty ? nil : amount
        )
    }

    /// `timestampUsec` is a microseconds-since-epoch string in WEB live chat.
    /// Also accepts seconds/milliseconds defensively.
    private func parseLiveChatTimestamp(_ raw: Any?) -> Date? {
        guard let raw else { return nil }
        let value: Double?
        if let string = raw as? String {
            value = Double(string.trimmingCharacters(in: .whitespacesAndNewlines))
        } else if let number = raw as? NSNumber {
            value = number.doubleValue
        } else if let double = raw as? Double {
            value = double
        } else if let int = raw as? Int {
            value = Double(int)
        } else {
            value = nil
        }
        guard let value, value > 0, value.isFinite else { return nil }
        if value > 100_000_000_000_000 {
            return Date(timeIntervalSince1970: value / 1_000_000)
        }
        if value > 100_000_000_000 {
            return Date(timeIntervalSince1970: value / 1_000)
        }
        return Date(timeIntervalSince1970: value)
    }
}
