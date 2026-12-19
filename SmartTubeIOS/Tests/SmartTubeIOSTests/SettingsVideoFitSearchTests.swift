import Testing

@testable import SmartTubeIOS

// MARK: - Video Fit settings search (W13)
//
// Pins the Player "Video Fit" row in the settings search index: findable by
// its full label via `rows`, and by the "fill" / "fullscreen video" synonym
// keywords (the player section indexes synonyms such as "pip" and "h264").

@Suite("Settings Video Fit search")
struct SettingsVideoFitSearchTests {

    @Test("Video Fit row is findable by its full label in Player settings")
    func videoFitRowFindableByFullLabel() {
        let filter = SettingsSearchFilter(query: "Video Fit")
        #expect(SettingsFormSection.player.rows.contains("Video Fit"))
        #expect(filter.isSectionVisible(.player))
        #expect(filter.includes(.player, row: "Video Fit"))
        #expect(!filter.isSectionVisible(.interface))
    }

    @Test("Video Fit row is findable by fill synonyms in Player settings")
    func videoFitRowFindableBySynonyms() {
        for query in ["fill", "fullscreen video"] {
            let filter = SettingsSearchFilter(query: query)
            #expect(SettingsFormSection.player.searchKeywords.contains(query))
            #expect(filter.isSectionVisible(.player))
            #expect(filter.includes(.player, row: "Video Fit"))
        }
    }

    @Test("Player search index contains Video Fit exactly once after keyword additions")
    func videoFitIndexHasNoDuplicates() {
        let keywords = SettingsFormSection.player.searchKeywords.map { $0.lowercased() }
        let rows = SettingsFormSection.player.rows.map { $0.lowercased() }
        #expect(Set(keywords).count == keywords.count, "duplicate player searchKeywords")
        #expect(Set(rows).count == rows.count, "duplicate player rows")
        #expect(rows.filter { $0 == "video fit" }.count == 1)
    }
}
