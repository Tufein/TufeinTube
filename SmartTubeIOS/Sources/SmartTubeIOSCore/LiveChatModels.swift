import Foundation

// MARK: - LiveStreamInfo

/// Defensive live/upcoming metadata extracted from a `/next` response.
/// All fields are optional/derived because YouTube's WEB and TV clients emit
/// slightly different live shapes (videoPrimaryInfoRenderer, liveBroadcastDetails,
/// upcomingEventData). A `nil` `NextInfo.liveStreamInfo` means no live signal was
/// found, so callers fall back to the feed `Video.isLive` / `Video.isUpcoming` flags.
public struct LiveStreamInfo: Sendable, Codable, Equatable {
    public let isLive: Bool
    public let isUpcoming: Bool
    public let startTimestamp: Date?
    public let endTimestamp: Date?
    /// Authoritative viewer-count text from `videoViewCountRenderer` (usually
    /// "1,234 watching" for a live stream, "12K views" for a normal upload).
    public let viewerCountText: String?

    public init(
        isLive: Bool = false,
        isUpcoming: Bool = false,
        startTimestamp: Date? = nil,
        endTimestamp: Date? = nil,
        viewerCountText: String? = nil
    ) {
        self.isLive = isLive
        self.isUpcoming = isUpcoming
        self.startTimestamp = startTimestamp
        self.endTimestamp = endTimestamp
        self.viewerCountText = viewerCountText
    }
}

// MARK: - LiveChatMessage

/// A single read-only live-chat message parsed from
/// `liveChatTextMessageRenderer` or `liveChatPaidRenderer` in a
/// `live_chat/get_live_chat` continuation response.
public struct LiveChatMessage: Sendable, Identifiable, Equatable {
    public let id: String
    public let author: String
    public let authorAvatarURL: URL?
    public let text: String
    public let timestamp: Date?
    public let isPaid: Bool
    /// e.g. "$5.00" from `purchaseAmountText` on a `liveChatPaidRenderer`.
    public let paidAmountText: String?
    /// Position inside the video (`replayChatItemAction.videoOffsetTimeMsec`)
    /// for messages parsed from a VOD chat replay (W17). `nil` for live-chat
    /// messages, which arrive as plain `addChatItemAction`s with no offset.
    public let videoOffsetMs: Int?

    public init(
        id: String,
        author: String,
        authorAvatarURL: URL? = nil,
        text: String,
        timestamp: Date? = nil,
        isPaid: Bool = false,
        paidAmountText: String? = nil,
        videoOffsetMs: Int? = nil
    ) {
        self.id = id
        self.author = author
        self.authorAvatarURL = authorAvatarURL
        self.text = text
        self.timestamp = timestamp
        self.isPaid = isPaid
        self.paidAmountText = paidAmountText
        self.videoOffsetMs = videoOffsetMs
    }

    /// Copy stamped with a replay video offset (see `videoOffsetMs`); all
    /// other fields are preserved verbatim.
    func withVideoOffsetMs(_ offsetMs: Int) -> LiveChatMessage {
        LiveChatMessage(
            id: id,
            author: author,
            authorAvatarURL: authorAvatarURL,
            text: text,
            timestamp: timestamp,
            isPaid: isPaid,
            paidAmountText: paidAmountText,
            videoOffsetMs: offsetMs
        )
    }
}

// MARK: - LiveChatPage

/// One read-only page of live-chat messages. `continuation` is the token for the
/// next read and `pollIntervalMs` is the server-suggested wait before using it
/// (from `timedContinuationData`/`nextContinuationData`), clamped to
/// `minPollIntervalMs...maxPollIntervalMs`. `nil` means the server did not say;
/// callers fall back to their own default interval.
public struct LiveChatPage: Sendable, Equatable {
    public let messages: [LiveChatMessage]
    public let continuation: String?
    public let pollIntervalMs: Int?

    /// Lower/upper bounds for any server-suggested poll interval. The wide
    /// server range (some payloads suggest near-zero or multi-minute waits)
    /// is clamped so a hostile/buggy payload cannot spin or stall polling.
    public static let minPollIntervalMs = 1_000
    public static let maxPollIntervalMs = 30_000

    /// Clamps an optional interval into `minPollIntervalMs...maxPollIntervalMs`,
    /// preserving `nil` (no server suggestion).
    public static func clampedPollIntervalMs(_ value: Int?) -> Int? {
        value.map { min(max($0, minPollIntervalMs), maxPollIntervalMs) }
    }

    public init(messages: [LiveChatMessage], continuation: String?, pollIntervalMs: Int? = nil) {
        self.messages = messages
        self.continuation = continuation
        self.pollIntervalMs = Self.clampedPollIntervalMs(pollIntervalMs)
    }
}

// MARK: - LiveChatContinuationInfo

/// A live-chat continuation token from a `/next` response plus whether the
/// `liveChatRenderer` it came from is a chat *replay* (`isReplay`, W17).
/// The token alone cannot distinguish the two: live streams and finished
/// streams with recorded chat both carry a `reloadContinuationData` token,
/// but only the replay renderer sets `isReplay`, and only replays may be
/// fetched from `live_chat/get_live_chat_replay` (see
/// `InnerTubeAPI+LiveChat.swift` evidence block).
public struct LiveChatContinuationInfo: Sendable, Equatable {
    public let token: String
    public let isReplay: Bool

    public init(token: String, isReplay: Bool) {
        self.token = token
        self.isReplay = isReplay
    }
}

// MARK: - LiveChatSectionMode

/// Which chat (if any) the watch-page chat section should show for a video.
/// Pure selection logic so the live/replay/unavailable decision is unit
/// testable without views: a token is required for either mode, live wins
/// for live videos, and a non-live video only gets the replay when the
/// renderer actually flagged `isReplay` — a plain VOD (or a premiere that
/// has not started) never shows a chat section.
public enum LiveChatSectionMode: Sendable, Equatable {
    case live
    case replay
    case unavailable

    public static func resolve(
        isLive: Bool,
        isReplay: Bool,
        continuation: String?
    ) -> LiveChatSectionMode {
        guard let token = continuation?.trimmingCharacters(in: .whitespacesAndNewlines),
            !token.isEmpty
        else { return .unavailable }
        if isLive { return .live }
        return isReplay ? .replay : .unavailable
    }
}
