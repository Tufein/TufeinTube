import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - WatchPageActionOrderTests (YT-04)
//
// The watch-page action bar is user-orderable/hideable via two persisted
// fields (`watchPageActionOrder`, `watchPageHiddenActions`). These tests pin
// the migration contract: legacy JSON without the fields gets today's order,
// partial/duplicated orders normalize to a full permutation, type mismatches
// fall back per-field, and reset/export behave like neighbouring settings.

@Suite("Watch page action order (YT-04)")
struct WatchPageActionOrderTests {

    private typealias Action = AppSettings.WatchPageAction

    // MARK: Defaults

    @Test("default order is today's left-to-right action row")
    func defaultOrderMatchesLegacyRow() {
        #expect(Action.defaultOrder == [.like, .dislike, .share, .save, .queue, .playlist, .watchOnYouTube])
        #expect(AppSettings().watchPageActionOrder == Action.defaultOrder)
        #expect(AppSettings().watchPageHiddenActions.isEmpty)
        #expect(AppSettings().visibleWatchPageActions == Action.defaultOrder)
    }

    // MARK: Legacy / migration decoding

    @Test("legacy JSON without action-order fields decodes to today's order")
    func legacyJSONWithoutFieldsDecodesToDefault() throws {
        let json = Data(
            """
            {
                "preferredQuality": "1080p",
                "watchPageShowActions": false
            }
            """.utf8)

        let settings = try JSONDecoder().decode(AppSettings.self, from: json)

        #expect(settings.watchPageActionOrder == Action.defaultOrder)
        #expect(settings.watchPageHiddenActions.isEmpty)
        // Neighbouring stored values are preserved, not reset.
        #expect(settings.preferredQuality == .q1080)
        #expect(settings.watchPageShowActions == false)
    }

    @Test("partial persisted order is normalized by appending missing actions in default order")
    func partialOrderNormalizedOnDecode() throws {
        let json = Data(
            """
            {
                "watchPageActionOrder": ["share", "like"]
            }
            """.utf8)

        let settings = try JSONDecoder().decode(AppSettings.self, from: json)

        #expect(
            settings.watchPageActionOrder
                == [.share, .like, .dislike, .save, .queue, .playlist, .watchOnYouTube])
    }

    @Test("duplicated persisted order entries are dropped keeping first occurrence")
    func duplicatedOrderNormalizedOnDecode() throws {
        let json = Data(
            """
            {
                "watchPageActionOrder": ["save", "save", "like", "save"],
                "watchPageHiddenActions": ["queue", "queue"]
            }
            """.utf8)

        let settings = try JSONDecoder().decode(AppSettings.self, from: json)

        #expect(
            settings.watchPageActionOrder
                == [.save, .like, .dislike, .share, .queue, .playlist, .watchOnYouTube])
        #expect(settings.watchPageHiddenActions == [.queue])
    }

    @Test("type-mismatched action order falls back to default without losing other fields")
    func mismatchedOrderFallsBackPerField() throws {
        let json = Data(
            """
            {
                "preferredQuality": "720p",
                "watchPageActionOrder": "like,dislike",
                "watchPageHiddenActions": ["bogus-action"]
            }
            """.utf8)

        let settings = try JSONDecoder().decode(AppSettings.self, from: json)

        #expect(settings.watchPageActionOrder == Action.defaultOrder)
        #expect(settings.watchPageHiddenActions.isEmpty)
        #expect(settings.preferredQuality == .q720)
    }

    // MARK: Pure normalization / visibility / render items

    @Test("normalizedOrder dedupes and appends missing actions in default relative order")
    func normalizedOrderPure() {
        #expect(Action.normalizedOrder([]) == Action.defaultOrder)
        #expect(
            Action.normalizedOrder([.watchOnYouTube, .like, .watchOnYouTube])
                == [.watchOnYouTube, .like, .dislike, .share, .save, .queue, .playlist])
        #expect(Action.normalizedOrder(Action.defaultOrder.reversed()) == Action.defaultOrder.reversed())
    }

    @Test("visible actions honour hidden set over configured order")
    func visibleActionsFilterHidden() {
        var settings = AppSettings()
        settings.watchPageActionOrder = [.share, .like, .dislike, .save, .queue, .playlist, .watchOnYouTube]
        settings.watchPageHiddenActions = [.like, .queue]

        #expect(settings.visibleWatchPageActions == [.share, .dislike, .save, .playlist, .watchOnYouTube])
    }

    @Test("adjacent like then dislike collapse into the combined pill group")
    func renderItemsCollapseAdjacentPair() {
        #expect(
            AppSettings.renderItems(forVisibleActions: Action.defaultOrder)
                == [
                    .likeDislikeGroup, .action(.share), .action(.save), .action(.queue),
                    .action(.playlist), .action(.watchOnYouTube),
                ])
    }

    @Test("separated or single like/dislike render standalone in configured position")
    func renderItemsStandaloneLikeDislike() {
        // Dislike before like: order is honoured, no collapsing.
        #expect(
            AppSettings.renderItems(forVisibleActions: [.dislike, .share, .like])
                == [.action(.dislike), .action(.share), .action(.like)])
        // Only like visible.
        #expect(AppSettings.renderItems(forVisibleActions: [.like, .save]) == [.action(.like), .action(.save)])
        // Only dislike visible.
        #expect(
            AppSettings.renderItems(forVisibleActions: [.dislike, .save])
                == [.action(.dislike), .action(.save)])
        // Empty bar.
        #expect(AppSettings.renderItems(forVisibleActions: []).isEmpty)
    }

    // MARK: Round-trip / reset / export

    @Test("encode/decode round-trip preserves custom order and hidden actions")
    func roundTripPreservesConfiguration() throws {
        var original = AppSettings()
        original.watchPageActionOrder = [.queue, .playlist, .like, .dislike, .share, .save, .watchOnYouTube]
        original.watchPageHiddenActions = [.save]

        let decoded = try JSONDecoder().decode(
            AppSettings.self, from: JSONEncoder().encode(original))

        #expect(decoded.watchPageActionOrder == original.watchPageActionOrder)
        #expect(decoded.watchPageHiddenActions == [.save])
        #expect(decoded.visibleWatchPageActions == [.queue, .playlist, .like, .dislike, .share, .watchOnYouTube])
    }

    @Test("reset(.watchPage) restores default action order and clears hidden actions only")
    func resetWatchPageRestoresDefaults() {
        var settings = AppSettings()
        settings.watchPageActionOrder = [.queue, .like]
        settings.watchPageHiddenActions = [.like, .save]
        settings.watchPageShowActions = false
        settings.preferredQuality = .q1080

        settings.reset(.watchPage)

        #expect(settings.watchPageActionOrder == Action.defaultOrder)
        #expect(settings.watchPageHiddenActions.isEmpty)
        #expect(settings.watchPageShowActions == true)
        // Other sections are untouched.
        #expect(settings.preferredQuality == .q1080)
    }

    @Test("settings export/import envelope preserves action order and hidden actions")
    func exportImportPreservesConfiguration() throws {
        var settings = AppSettings()
        settings.watchPageActionOrder = [.playlist, .like, .dislike, .share, .save, .queue, .watchOnYouTube]
        settings.watchPageHiddenActions = [.watchOnYouTube]

        let data = try SettingsTransferCodec.encodeExport(settings: settings, date: Date(timeIntervalSince1970: 0))
        let imported = try SettingsTransferCodec.decodeImport(data, preservingPINHash: nil)

        #expect(imported.watchPageActionOrder == settings.watchPageActionOrder)
        #expect(imported.watchPageHiddenActions == [.watchOnYouTube])
    }

    @Test("legacy export without action-order fields imports with today's order")
    func legacyExportImportsDefaultOrder() throws {
        // An old-version export: envelope present, settings missing new fields.
        let json = Data(
            """
            {
                "formatVersion": 1,
                "exportedAt": "2024-01-01T00:00:00Z",
                "settings": { "preferredQuality": "1080p" }
            }
            """.utf8)

        let imported = try SettingsTransferCodec.decodeImport(json, preservingPINHash: "local-hash")

        #expect(imported.watchPageActionOrder == Action.defaultOrder)
        #expect(imported.watchPageHiddenActions.isEmpty)
        #expect(imported.preferredQuality == .q1080)
        #expect(imported.settingsPINHash == "local-hash")
    }
}
