import Testing

@testable import SmartTubeIOS

// MARK: - Settings search coverage (UX-04)
//
// Regression tests for the W10 settings-search audit: every literal passed to
// `filter.includes(section, row:)` in Views/Settings must also be present in
// that section's `rows` index, otherwise `isSectionVisible` hides the whole
// section when the user searches for the row's full label. The audit found
// three such gaps — "Focus Mode" and "Watched threshold" (Interface) and
// "Service Health" (Return YouTube Dislike) — pinned here with full-label
// queries (fragment queries such as "watched" already matched via keywords).

@Suite("Settings search coverage")
struct SettingsSearchCoverageTests {

    @Test("Interface rows added to the index are findable by their full labels")
    func interfaceRowsFindableByFullLabel() {
        for row in ["Focus Mode", "Watched threshold"] {
            let filter = SettingsSearchFilter(query: row)
            #expect(SettingsFormSection.interface.rows.contains(row))
            #expect(filter.isSectionVisible(.interface))
            #expect(filter.includes(.interface, row: row))
            #expect(!filter.isSectionVisible(.player))
        }
    }

    @Test("Return YouTube Dislike row added to the index is findable by its full label")
    func serviceHealthRowFindableByFullLabel() {
        let filter = SettingsSearchFilter(query: "Service Health")
        #expect(SettingsFormSection.returnYouTubeDislike.rows.contains("Service Health"))
        #expect(filter.isSectionVisible(.returnYouTubeDislike))
        #expect(filter.includes(.returnYouTubeDislike, row: "Service Health"))
        #expect(!filter.isSectionVisible(.interface))
    }

    @Test("Fragment searches still match the newly indexed rows")
    func newlyIndexedRowsMatchFragments() {
        let focusFilter = SettingsSearchFilter(query: "focus")
        #expect(focusFilter.isSectionVisible(.interface))
        #expect(focusFilter.includes(.interface, row: "Focus Mode"))

        let thresholdFilter = SettingsSearchFilter(query: "watched threshold")
        #expect(thresholdFilter.isSectionVisible(.interface))
        #expect(thresholdFilter.includes(.interface, row: "Watched threshold"))
    }

    @Test("Search keyword and row lists contain no duplicates")
    func searchIndexListsHaveNoDuplicates() {
        for section in SettingsFormSection.allCases {
            let keywords = section.searchKeywords.map { $0.lowercased() }
            #expect(Set(keywords).count == keywords.count, "duplicate searchKeywords in \(section.rawValue)")

            let rows = section.rows.map { $0.lowercased() }
            #expect(Set(rows).count == rows.count, "duplicate rows in \(section.rawValue)")
        }
    }
}
