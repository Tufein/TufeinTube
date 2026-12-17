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

    public init(
        id: String,
        author: String,
        authorAvatarURL: URL? = nil,
        text: String,
        timestamp: Date? = nil,
        isPaid: Bool = false,
        paidAmountText: String? = nil
    ) {
        self.id = id
        self.author = author
        self.authorAvatarURL = authorAvatarURL
        self.text = text
        self.timestamp = timestamp
        self.isPaid = isPaid
        self.paidAmountText = paidAmountText
    }
}

// MARK: - LiveChatPage

/// One read-only page of live-chat messages. `continuation` is the token for the
/// next read; this client deliberately does not auto-poll — the watch page uses
/// manual refresh / one-shot tasks only.
public struct LiveChatPage: Sendable, Equatable {
    public let messages: [LiveChatMessage]
    public let continuation: String?

    public init(messages: [LiveChatMessage], continuation: String?) {
        self.messages = messages
        self.continuation = continuation
    }
}
