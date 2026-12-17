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
        for key in [
            "reloadContinuationData", "invalidationContinuationData",
            "timedContinuationData", "nextContinuationData",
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
        let item = (action["addChatItemAction"] as? [String: Any])?["item"] ?? action
        return parseMessageRenderers(in: item, depth: 0)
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
