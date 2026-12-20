import Foundation

// MARK: - SearchFilter
//
// Mirrors Android SearchPresenter's filter options:
//   uploadDate | duration | type | features | sorting
//
// The `params` field sent to InnerTube search is a base64-encoded
// protobuf (manually encoded — no proto dependency required).
//
// Outer message:
//   field 1 (sort):   varint — SortOrder raw value
//   field 2 (filter): LEN    — nested Filter message
//
// Inner Filter message:
//   field 1 (uploadDate): varint — UploadDate raw value (0 = omit)
//   field 2 (type):       varint — VideoType raw value  (0 = omit)
//   field 3 (duration):   varint — Duration raw value   (0 = omit)
//
// Verified 2026-12-20 (V4-search-filters) against public clients sending
// the same WEB-client `search` params:
//   • Invidious encoder + spec strings captured from youtube.com devtools
//     (outer f1 sort / f2 embedded, inner f1 date / f2 type / f3 duration):
//     https://github.com/iv-org/invidious/blob/master/src/invidious/search/filters.cr
//     https://github.com/iv-org/invidious/blob/master/spec/invidious/search/yt_filters_spec.cr
//   • SmartTube upstream (MediaServiceCore) captured `sp` table — its Java
//     DURATION_* constants are table indices, the wire values are in the
//     strings (e.g. between-4-20 = "EgQQARgD" → inner f3=3):
//     https://github.com/yuliskov/MediaServiceCore/blob/master/youtubeapi/src/main/java/com/liskovsoft/youtubeapi/search/SearchFilterHelper.java
//   • yt-dlp `_SEARCH_PARAMS = 'EgIQAfABAQ=='` (videos) and its test URL
//     `sp=EgQIBBgB` = inner {f1=4 month, f3=1 short} — clean composition
//     with unset fields omitted:
//     https://github.com/yt-dlp/yt-dlp/blob/master/yt_dlp/extractor/youtube/_search.py
//   • NewPipeExtractor type strings ("EgIQAfABAQ==" videos etc.):
//     https://github.com/TeamNewPipe/NewPipeExtractor/blob/dev/extractor/src/main/java/org/schabi/newpipe/extractor/services/youtube/linkHandler/YoutubeSearchQueryHandlerFactory.java
//
// All four agree on the field numbers above. Enum wire values:
//   date:     hour 1, today 2, week 3, month 4, year 5
//   type:     video 1, channel 2, playlist 3, movie 4
//   duration: short 1, long 2, medium 3   ← NOT ordinal (see Duration)
//   sort:     relevance 0, rating 1, uploadDate 2, viewCount 3
//
// Composition: date/type/duration merge into the single inner field-2
// message (unset = omitted); sort stays outer field 1. SmartTube's table
// captures for date/duration alone include inner f2=1 (video) because
// they were captured with a video-type search — we omit unset fields
// instead, as Invidious' encoder does and yt-dlp's `EgQIBBgB` shows.
//
// Boundary (deliberately not added): Invidious/NewPipe append outer
// field 30 varint=1 (Invidious: avoids self-harm-topic censoring). It is
// absent from SmartTube's table, yt-dlp's `EgQIBBgB`, and our live
// shorts/channel params, and it carries no date/duration/type semantics,
// so `encodedParams()` omits it and stays byte-identical for the
// already-shipping type/shorts paths.
//
// Persistence note: `SearchFilterStore` persists these enums by raw Int.
// Pre-fix builds stored medium=2 / long=3; values 2/3 now decode as
// long/medium — i.e. the case the server was actually applying all along
// (wire 2 = long, 3 = medium), so stored filters keep their effective
// server-side meaning across the fix.

public struct SearchFilter: Sendable, Equatable, Codable {

    // MARK: - Nested enums (mirror Android Constants)

    public enum SortOrder: Int, CaseIterable, Codable, Sendable {
        case relevance = 0  // default — no param emitted
        case rating = 1
        case uploadDate = 2
        case viewCount = 3

        public var label: String {
            switch self {
            case .relevance: return "Relevance"
            case .rating: return "Rating"
            case .uploadDate: return "Upload date"
            case .viewCount: return "View count"
            }
        }
    }

    public enum UploadDate: Int, CaseIterable, Codable, Sendable {
        case anytime = 0  // default — no param emitted
        case lastHour = 1
        case today = 2
        case thisWeek = 3
        case thisMonth = 4
        case thisYear = 5

        public var label: String {
            switch self {
            case .anytime: return "Anytime"
            case .lastHour: return "Last hour"
            case .today: return "Today"
            case .thisWeek: return "This week"
            case .thisMonth: return "This month"
            case .thisYear: return "This year"
            }
        }
    }

    public enum VideoType: Int, CaseIterable, Codable, Sendable {
        case any = 0  // default — no param emitted
        case video = 1
        case channel = 2
        case playlist = 3
        case movie = 4

        public var label: String {
            switch self {
            case .any: return "Any type"
            case .video: return "Video"
            case .channel: return "Channel"
            case .playlist: return "Playlist"
            case .movie: return "Movie"
            }
        }
    }

    public enum Duration: Int, CaseIterable, Codable, Sendable {
        // Wire values are the proto enum, NOT UI ordinals: long (2) sorts
        // before medium (3). Verified in Invidious `filters.cr`
        // (`Long = 2 # "Over 20 minutes"`, `Medium = 3 # "4 - 20 minutes"`,
        // spec strings EgIYAvABAQ== / EgIYA_ABAQ==) and SmartTube's captured
        // table ("EgQQARgC" over-20 → f3=2, "EgQQARgD" 4-20 → f3=3). Case
        // declaration order stays any/short/medium/long for picker order.
        case any = 0  // default — no param emitted
        case short = 1  // < 4 min
        case medium = 3  // 4 – 20 min
        case long = 2  // > 20 min

        public var label: String {
            switch self {
            case .any: return "Any duration"
            case .short: return "Under 4 minutes"
            case .medium: return "4 – 20 minutes"
            case .long: return "Over 20 minutes"
            }
        }
    }

    // MARK: - Properties

    public var sortOrder: SortOrder = .relevance
    public var uploadDate: UploadDate = .anytime
    public var type: VideoType = .any
    public var duration: Duration = .any

    public static let `default` = SearchFilter()

    public var isDefault: Bool {
        self == .default
    }

    // MARK: - Init

    public init(
        sortOrder: SortOrder = .relevance,
        uploadDate: UploadDate = .anytime,
        type: VideoType = .any,
        duration: Duration = .any
    ) {
        self.sortOrder = sortOrder
        self.uploadDate = uploadDate
        self.type = type
        self.duration = duration
    }

    // MARK: - Params encoding
    //
    // Produces the base64-encoded protobuf string consumed by
    // InnerTube's `params` search field.
    // Returns nil when no filters are active (avoids sending an empty param).

    public func encodedParams() -> String? {
        var outer = Data()

        // field 1 — sort order (varint), only when non-default
        if sortOrder != .relevance {
            outer.appendVarintField(fieldNumber: 1, value: sortOrder.rawValue)
        }

        // field 2 — inner filter message (length-delimited)
        var inner = Data()
        if uploadDate != .anytime {
            inner.appendVarintField(fieldNumber: 1, value: uploadDate.rawValue)
        }
        if type != .any {
            inner.appendVarintField(fieldNumber: 2, value: type.rawValue)
        }
        if duration != .any {
            inner.appendVarintField(fieldNumber: 3, value: duration.rawValue)
        }

        if !inner.isEmpty {
            outer.appendLenField(fieldNumber: 2, value: inner)
        }

        guard !outer.isEmpty else { return nil }
        return outer.base64EncodedString()
    }
}

// MARK: - Protobuf encoding helpers (minimal, private to this file)

private extension Data {
    /// Encode a varint tag + varint value: `(fieldNumber << 3) | 0`, then the value.
    mutating func appendVarintField(fieldNumber: Int, value: Int) {
        appendVarint(UInt64((fieldNumber << 3) | 0))  // wire type 0 = varint
        appendVarint(UInt64(value))
    }

    /// Encode a length-delimited tag + embedded bytes: `(fieldNumber << 3) | 2`, length, bytes.
    mutating func appendLenField(fieldNumber: Int, value: Data) {
        appendVarint(UInt64((fieldNumber << 3) | 2))  // wire type 2 = length-delimited
        appendVarint(UInt64(value.count))
        append(value)
    }

    /// Append a base-128 (LEB128) varint.
    mutating func appendVarint(_ value: UInt64) {
        var v = value
        repeat {
            var byte = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            append(byte)
        } while v != 0
    }
}
