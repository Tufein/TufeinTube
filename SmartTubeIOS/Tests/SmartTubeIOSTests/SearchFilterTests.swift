import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - SearchFilterTests
//
// Tests the SearchFilter model that directly drives the search filter sheet UI:
//   • The filter badge (active indicator) shows when !filter.isDefault
//   • Each option cell shows its .label string
//   • Resetting restores the default state (badge disappears)
//   • Active filters produce a non-nil encodedParams() sent with the request

@Suite("Search Filter UI")
struct SearchFilterTests {

    // MARK: Badge visibility

    @Test("Default filter shows no badge")
    func defaultFilterIsDefault() {
        #expect(SearchFilter.default.isDefault)
    }

    @Test("Changing sort order activates the filter badge")
    func sortOrderActivatesBadge() {
        var filter = SearchFilter()
        filter.sortOrder = .viewCount
        #expect(!filter.isDefault)
    }

    @Test("Changing upload date activates the filter badge")
    func uploadDateActivatesBadge() {
        var filter = SearchFilter()
        filter.uploadDate = .thisWeek
        #expect(!filter.isDefault)
    }

    @Test("Changing video type activates the filter badge")
    func videoTypeActivatesBadge() {
        var filter = SearchFilter()
        filter.type = .playlist
        #expect(!filter.isDefault)
    }

    @Test("Changing duration activates the filter badge")
    func durationActivatesBadge() {
        var filter = SearchFilter()
        filter.duration = .long
        #expect(!filter.isDefault)
    }

    @Test("Resetting all fields hides the badge")
    func resetHidesBadge() {
        var filter = SearchFilter()
        filter.sortOrder = .uploadDate
        filter.uploadDate = .today
        filter.type = .video
        filter.duration = .short
        #expect(!filter.isDefault)

        filter = .default
        #expect(filter.isDefault)
    }

    // MARK: Params encoding (sent with search request)

    @Test("Default filter encodes to nil — no extra param sent")
    func defaultFilterEncodesNil() {
        #expect(SearchFilter.default.encodedParams() == nil)
    }

    @Test("Active filter encodes to a non-nil, non-empty string")
    func activeFilterEncodesParams() {
        var filter = SearchFilter()
        filter.sortOrder = .rating
        let params = filter.encodedParams()
        #expect(params != nil)
        #expect(params?.isEmpty == false)
    }

    @Test("Two different filters produce different encoded params")
    func distinctFiltersProduceDifferentParams() {
        var f1 = SearchFilter()
        f1.sortOrder = .rating

        var f2 = SearchFilter()
        f2.sortOrder = .viewCount

        #expect(f1.encodedParams() != f2.encodedParams())
    }

    // MARK: Display labels (shown in filter sheet cells)

    @Test("All SortOrder options have non-empty labels")
    func sortOrderLabels() {
        for option in SearchFilter.SortOrder.allCases {
            #expect(!option.label.isEmpty, "SortOrder.\(option) has an empty label")
        }
    }

    @Test("All UploadDate options have non-empty labels")
    func uploadDateLabels() {
        for option in SearchFilter.UploadDate.allCases {
            #expect(!option.label.isEmpty, "UploadDate.\(option) has an empty label")
        }
    }

    @Test("All VideoType options have non-empty labels")
    func videoTypeLabels() {
        for option in SearchFilter.VideoType.allCases {
            #expect(!option.label.isEmpty, "VideoType.\(option) has an empty label")
        }
    }

    @Test("All Duration options have non-empty labels")
    func durationLabels() {
        for option in SearchFilter.Duration.allCases {
            #expect(!option.label.isEmpty, "Duration.\(option) has an empty label")
        }
    }
}

// MARK: - SearchFilterCombinedParamsTests

@Suite("Search Filter Combined Params")
struct SearchFilterCombinedParamsTests {

    @Test("Setting all fields produces non-nil params")
    func allFieldsSetProducesParams() {
        var filter = SearchFilter()
        filter.sortOrder = .viewCount
        filter.uploadDate = .thisWeek
        filter.type = .video
        filter.duration = .long
        #expect(filter.encodedParams() != nil)
    }

    @Test("Encoded params are valid base64")
    func encodedParamsAreBase64() throws {
        var filter = SearchFilter()
        filter.sortOrder = .rating
        let params = try #require(filter.encodedParams())
        let data = Data(base64Encoded: params, options: .ignoreUnknownCharacters)
        #expect(data != nil, "encodedParams() must produce a valid base64 string")
    }

    @Test("Only uploadDate set changes params relative to default")
    func uploadDateOnlyChangesParams() {
        var filter = SearchFilter()
        filter.uploadDate = .today
        #expect(filter.encodedParams() != SearchFilter.default.encodedParams())
    }

    @Test("Only duration set produces non-nil params")
    func durationOnlyProducesParams() {
        var filter = SearchFilter()
        filter.duration = .short
        #expect(filter.encodedParams() != nil)
    }

    @Test("Only type set produces non-nil params")
    func typeOnlyProducesParams() {
        var filter = SearchFilter()
        filter.type = .channel
        #expect(filter.encodedParams() != nil)
    }

    @Test("Each non-default SortOrder produces different params")
    func sortOrdersProduceDifferentParams() {
        let nonDefault = SearchFilter.SortOrder.allCases.filter { $0 != .relevance }
        var seen: Set<String> = []
        for order in nonDefault {
            var filter = SearchFilter()
            filter.sortOrder = order
            if let parameters = filter.encodedParams() {
                seen.insert(parameters)
            }
        }
        #expect(seen.count == nonDefault.count, "Each sort order should produce unique params")
    }
}

// MARK: - SearchFilterGoldenParamsTests (V4-search-filters)
//
// Exact base64 goldens for `encodedParams()` (clean-omission encoding: unset
// inner fields omitted, outer field 30 omitted — see SearchFilter.swift).
// Sources, all WEB-client `search` params:
//   • Invidious spec strings (captured from youtube.com devtools; same inner
//     bytes plus trailing outer f30=1): iv-org/invidious
//     spec/invidious/search/yt_filters_spec.cr
//   • SmartTube upstream captured table (MediaServiceCore SearchFilterHelper):
//     type singles exact; `video+today+medium/long` exact
//     ("EgYIAhABGAM=" / "EgYIAhABGAI="); sort views+video exact ("CAMSAhAB").
//   • yt-dlp test URL sp=EgQIBBgB (month+short, clean) — exact match below.
// Regression pinned here: duration wire values are short=1, long=2,
// medium=3 — medium/long were previously swapped (2/3).

@Suite("Search Filter Golden Params")
struct SearchFilterGoldenParamsTests {

    // MARK: Duration wire values (the V4 fix)

    @Test("Duration raw values match the proto enum (short 1, long 2, medium 3)")
    func durationRawValues() {
        #expect(SearchFilter.Duration.any.rawValue == 0)
        #expect(SearchFilter.Duration.short.rawValue == 1)
        #expect(SearchFilter.Duration.long.rawValue == 2)
        #expect(SearchFilter.Duration.medium.rawValue == 3)
    }

    @Test("Duration singles encode to golden sp values")
    func durationGolden() {
        #expect(SearchFilter(duration: .short).encodedParams() == "EgIYAQ==")
        #expect(SearchFilter(duration: .long).encodedParams() == "EgIYAg==")
        #expect(SearchFilter(duration: .medium).encodedParams() == "EgIYAw==")
    }

    // MARK: Upload-date singles (inner f1 = 1...5)

    @Test("Upload-date singles encode to golden sp values")
    func uploadDateGolden() {
        #expect(SearchFilter(uploadDate: .lastHour).encodedParams() == "EgIIAQ==")
        #expect(SearchFilter(uploadDate: .today).encodedParams() == "EgIIAg==")
        #expect(SearchFilter(uploadDate: .thisWeek).encodedParams() == "EgIIAw==")
        #expect(SearchFilter(uploadDate: .thisMonth).encodedParams() == "EgIIBA==")
        #expect(SearchFilter(uploadDate: .thisYear).encodedParams() == "EgIIBQ==")
    }

    // MARK: Type singles (inner f2 = 1...4; exact SmartTube-table strings)

    @Test("Type singles encode to golden sp values")
    func typeGolden() {
        #expect(SearchFilter(type: .video).encodedParams() == "EgIQAQ==")
        #expect(SearchFilter(type: .channel).encodedParams() == "EgIQAg==")
        #expect(SearchFilter(type: .playlist).encodedParams() == "EgIQAw==")
        #expect(SearchFilter(type: .movie).encodedParams() == "EgIQBA==")
    }

    // MARK: Sort alone (outer f1); uploadDate/viewCount pins

    @Test("Sort singles encode to golden sp values")
    func sortGolden() {
        #expect(SearchFilter(sortOrder: .rating).encodedParams() == "CAE=")
        #expect(SearchFilter(sortOrder: .uploadDate).encodedParams() == "CAI=")
        #expect(SearchFilter(sortOrder: .viewCount).encodedParams() == "CAM=")
    }

    // MARK: Composition — date/type/duration merge in one inner message

    @Test("Month + short composes to yt-dlp's captured EgQIBBgB")
    func monthShortGolden() {
        let filter = SearchFilter(uploadDate: .thisMonth, duration: .short)
        #expect(filter.encodedParams() == "EgQIBBgB")
    }

    @Test("Today + each duration composes inside the single inner message")
    func todayDurationGolden() {
        #expect(SearchFilter(uploadDate: .today, duration: .short).encodedParams() == "EgQIAhgB")
        #expect(SearchFilter(uploadDate: .today, duration: .medium).encodedParams() == "EgQIAhgD")
        #expect(SearchFilter(uploadDate: .today, duration: .long).encodedParams() == "EgQIAhgC")
    }

    @Test("Video + today + medium/long match SmartTube's captured combos")
    func videoTodayDurationGolden() {
        let medium = SearchFilter(uploadDate: .today, type: .video, duration: .medium)
        #expect(medium.encodedParams() == "EgYIAhABGAM=")
        let long = SearchFilter(uploadDate: .today, type: .video, duration: .long)
        #expect(long.encodedParams() == "EgYIAhABGAI=")
    }

    @Test("Sort and type compose across outer/inner messages")
    func sortTypeGolden() {
        let filter = SearchFilter(sortOrder: .viewCount, type: .video)
        #expect(filter.encodedParams() == "CAMSAhAB")
    }

    @Test("All groups together encode one golden value")
    func allGroupsGolden() {
        let filter = SearchFilter(sortOrder: .viewCount, uploadDate: .thisYear, type: .playlist, duration: .long)
        #expect(filter.encodedParams() == "CAMSBggFEAMYAg==")
    }

    // MARK: Toggling one group preserves the others (chip/sheet semantics)

    @Test("Changing only duration preserves type and upload date")
    func toggleDurationPreservesOthers() {
        var filter = SearchFilter(uploadDate: .today, type: .video, duration: .short)
        filter.duration = .medium
        #expect(filter.uploadDate == .today)
        #expect(filter.type == .video)
        #expect(filter.encodedParams() == "EgYIAhABGAM=")
    }

    @Test("Clearing one group preserves the others")
    func clearOneGroupPreservesOthers() {
        var filter = SearchFilter(uploadDate: .today, type: .video, duration: .medium)
        filter.duration = .any
        #expect(filter.uploadDate == .today)
        #expect(filter.type == .video)
        #expect(filter.encodedParams() == "EgQIAhAB")
    }

    // MARK: Clear-all

    @Test("Default (cleared) filter encodes to nil")
    func clearAllEncodesNil() {
        #expect(SearchFilter.default.encodedParams() == nil)
        var filter = SearchFilter(sortOrder: .viewCount, uploadDate: .today, type: .video, duration: .long)
        filter = .default
        #expect(filter.isDefault)
        #expect(filter.encodedParams() == nil)
    }
}
