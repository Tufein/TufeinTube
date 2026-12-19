import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - PlayerButtonLayoutStoreTests (W12)
//
// The AVPlayer control bar is user-orderable/hideable via the standalone
// `PlayerButtonLayoutStore` (own UserDefaults key, independent of
// AppSettings). These tests pin the migration contract mirroring the W3
// watch-action normalization: legacy/missing data gets today's order,
// partial/duplicated orders normalize to a full permutation, unknown IDs
// are dropped per-entry (unlike W3's wholesale typed-decode failure), and
// layout derivation (order + hidden -> rendered IDs) stays pure.

@Suite("Player button layout (W12)", .serialized)
@MainActor
struct PlayerButtonLayoutStoreTests {

    private typealias Button = PlayerControlButton
    private typealias Layout = PlayerButtonLayout

    private func isolatedDefaults() -> UserDefaults {
        guard let defaults = UserDefaults(suiteName: "pb-\(UUID().uuidString)") else {
            Issue.record("isolated UserDefaults suite unavailable")
            return .standard
        }
        return defaults
    }

    private func freshStore() -> (PlayerButtonLayoutStore, UserDefaults) {
        let defaults = isolatedDefaults()
        return (PlayerButtonLayoutStore(defaults: defaults), defaults)
    }

    // MARK: Defaults — today's render order

    @Test("default order is today's top cluster then bottom row")
    func defaultOrderMatchesToday() {
        #expect(
            Button.defaultOrder
                == [
                    .pictureInPicture, .airPlay, .more,
                    .previousVideo, .previousChapter,
                    .nextChapter, .landscapeLock, .audioOnly, .nextVideo,
                ])
        #expect(Layout.defaultLayout.order == Button.defaultOrder)
        #expect(Layout.defaultLayout.hidden.isEmpty)
        #expect(Layout.defaultLayout.visibleOrder == Button.defaultOrder)
    }

    @Test("areas and trailing anchors match today's rows")
    func areasMatchToday() {
        #expect(Button.pictureInPicture.area == .topBar)
        #expect(Button.airPlay.area == .topBar)
        #expect(Button.more.area == .topBar)
        for button in [
            Button.previousVideo, .previousChapter, .nextChapter, .landscapeLock, .audioOnly, .nextVideo,
        ] {
            #expect(button.area == .bottomBar)
        }
        #expect(!Button.previousVideo.isBottomTrailing)
        #expect(!Button.previousChapter.isBottomTrailing)
        #expect(Button.nextChapter.isBottomTrailing)
        #expect(Button.landscapeLock.isBottomTrailing)
        #expect(Button.audioOnly.isBottomTrailing)
        #expect(Button.nextVideo.isBottomTrailing)
    }

    // MARK: Pure normalization

    @Test("normalizedOrder dedupes and appends missing buttons in default relative order")
    func normalizedOrderPure() {
        #expect(Layout.normalizedOrder([]) == Button.defaultOrder)
        #expect(
            Layout.normalizedOrder([.nextVideo, .more, .nextVideo])
                == [
                    .nextVideo, .more,
                    .pictureInPicture, .airPlay,
                    .previousVideo, .previousChapter, .nextChapter, .landscapeLock, .audioOnly,
                ])
        #expect(Layout.normalizedOrder(Button.defaultOrder.reversed()) == Button.defaultOrder.reversed())
    }

    @Test("init normalizes duplicate order and hidden entries")
    func initNormalizes() {
        let layout = Layout(
            order: [.more, .more, .airPlay],
            hidden: [.nextVideo, .nextVideo, .more])
        #expect(layout.order.first == .more)
        #expect(layout.order.count == Button.defaultOrder.count)
        #expect(Set(layout.order).count == Button.defaultOrder.count)
        #expect(layout.hidden == [.nextVideo, .more])
    }

    // MARK: Lenient decoding / migration

    @Test("legacy JSON without layout fields decodes to today's layout")
    func legacyJSONWithoutFieldsDecodesToDefault() throws {
        let layout = try JSONDecoder().decode(Layout.self, from: Data("{}".utf8))
        #expect(layout == .defaultLayout)
    }

    @Test("unknown persisted IDs are dropped, known ones keep their positions")
    func unknownIDsDroppedOnDecode() throws {
        let json = Data(
            """
            {
                "order": ["more", "bogus-button", "airPlay", "removed-in-future"],
                "hidden": ["nextVideo", "also-bogus"]
            }
            """.utf8)
        let layout = try JSONDecoder().decode(Layout.self, from: json)
        #expect(
            layout.order
                == [
                    .more, .airPlay,
                    .pictureInPicture,
                    .previousVideo, .previousChapter, .nextChapter, .landscapeLock, .audioOnly, .nextVideo,
                ])
        #expect(layout.hidden == [.nextVideo])
    }

    @Test("type-mismatched field falls back per-field without losing the other field")
    func mismatchedFieldFallsBackPerField() throws {
        let json = Data(
            """
            {
                "order": "more,airPlay",
                "hidden": ["airPlay"]
            }
            """.utf8)
        let layout = try JSONDecoder().decode(Layout.self, from: json)
        #expect(layout.order == Button.defaultOrder)
        #expect(layout.hidden == [.airPlay])
    }

    @Test("corrupt persisted data falls back to today's layout in the store")
    func corruptDataFallsBackToDefault() {
        let defaults = isolatedDefaults()
        defaults.set(Data("not-json".utf8), forKey: PlayerButtonLayoutStore.defaultsKey)
        let store = PlayerButtonLayoutStore(defaults: defaults)
        #expect(store.layout == .defaultLayout)
    }

    // MARK: Layout derivation (order + hidden -> rendered IDs)

    @Test("visibleButtons renders each area's subsequence minus hidden")
    func visibleButtonsPerArea() {
        let layout = Layout(
            order: [.more, .nextVideo, .pictureInPicture, .previousVideo, .airPlay],
            hidden: [.airPlay, .previousVideo])
        #expect(layout.visibleButtons(in: .topBar) == [.more, .pictureInPicture])
        #expect(
            layout.visibleButtons(in: .bottomBar) == [
                .nextVideo, .previousChapter, .nextChapter, .landscapeLock, .audioOnly,
            ])
        #expect(
            layout.visibleOrder
                == [
                    .more, .nextVideo, .pictureInPicture,
                    .previousChapter, .nextChapter, .landscapeLock, .audioOnly,
                ])
        #expect(!layout.isVisible(.airPlay))
        #expect(layout.isVisible(.more))
    }

    @Test("default bottom row reproduces today's order with time labels before next chapter")
    func defaultBottomRowMatchesToday() {
        #expect(
            Layout.defaultLayout.bottomRowItems
                == [
                    .button(.previousVideo), .button(.previousChapter), .timeLabels,
                    .button(.nextChapter), .button(.landscapeLock), .button(.audioOnly), .button(.nextVideo),
                ])
    }

    @Test("time-label segment moves before the first visible trailing button")
    func bottomRowSegmentAnchorsToFirstTrailing() {
        // nextVideo (trailing) reordered before the leading buttons: the
        // segment follows it, keeping times/spacer structurally between
        // the leading group and the trailing group.
        let layout = Layout(order: [.nextVideo, .previousVideo], hidden: [])
        #expect(
            layout.bottomRowItems
                == [
                    .timeLabels, .button(.nextVideo), .button(.previousVideo),
                    .button(.previousChapter),
                    .button(.nextChapter), .button(.landscapeLock), .button(.audioOnly),
                ])
    }

    @Test("with no visible trailing button the segment is appended; with no bottom buttons it stands alone")
    func bottomRowSegmentFallbacks() {
        let noTrailing = Layout(
            order: [],
            hidden: [.nextChapter, .landscapeLock, .audioOnly, .nextVideo])
        #expect(
            noTrailing.bottomRowItems
                == [.button(.previousVideo), .button(.previousChapter), .timeLabels])

        let noBottom = Layout(
            order: [],
            hidden: [.previousVideo, .previousChapter, .nextChapter, .landscapeLock, .audioOnly, .nextVideo])
        #expect(noBottom.bottomRowItems == [.timeLabels])
    }

    // MARK: Store behaviour / persistence

    @Test("fresh store defaults to today's layout; hiding persists across instances")
    func storeDefaultsAndPersistence() {
        let (store, defaults) = freshStore()
        #expect(store.layout == .defaultLayout)

        store.setVisible(.airPlay, false)
        store.move(.more, by: -1)

        let reloaded = PlayerButtonLayoutStore(defaults: defaults)
        #expect(reloaded.layout == store.layout)
        #expect(!reloaded.isVisible(.airPlay))
        #expect(reloaded.layout.visibleButtons(in: .topBar) == [.pictureInPicture, .more])
    }

    @Test("setVisible is idempotent in both directions")
    func setVisibleIdempotent() {
        let (store, _) = freshStore()
        store.setVisible(.more, false)
        store.setVisible(.more, false)
        #expect(store.layout.hidden == [.more])
        store.setVisible(.more, true)
        store.setVisible(.more, true)
        #expect(store.layout.hidden.isEmpty)
        #expect(store.layout.order == Button.defaultOrder)
    }

    @Test("move swaps within the same row only and stops at the row edge")
    func moveStaysWithinArea() {
        let (store, _) = freshStore()

        // More is the last top-bar button: moving down must not cross into
        // the bottom row even though previousVideo follows it globally.
        store.move(.more, by: 1)
        #expect(store.layout.order == Button.defaultOrder)

        // Picture in Picture is first overall: moving up is a no-op.
        store.move(.pictureInPicture, by: -1)
        #expect(store.layout.order == Button.defaultOrder)

        store.move(.more, by: -1)
        #expect(store.layout.visibleButtons(in: .topBar) == [.pictureInPicture, .more, .airPlay])

        // Offsets other than +-1 are ignored.
        store.move(.more, by: 2)
        #expect(store.layout.visibleButtons(in: .topBar) == [.pictureInPicture, .more, .airPlay])
    }

    @Test("move can cross the bottom leading/trailing boundary (both are the bottom row)")
    func moveCrossesBottomGroups() {
        let (store, _) = freshStore()
        store.move(.previousChapter, by: 1)
        #expect(
            store.layout.bottomRowItems
                == [
                    .button(.previousVideo), .timeLabels,
                    .button(.nextChapter), .button(.previousChapter),
                    .button(.landscapeLock), .button(.audioOnly), .button(.nextVideo),
                ])
    }

    @Test("reset restores today's layout and clears the persisted value")
    func resetRestoresDefault() {
        let (store, defaults) = freshStore()
        store.setVisible(.nextVideo, false)
        store.move(.more, by: -1)

        store.reset()

        #expect(store.layout == .defaultLayout)
        #expect(defaults.data(forKey: PlayerButtonLayoutStore.defaultsKey) == nil)
        #expect(PlayerButtonLayoutStore(defaults: defaults).layout == .defaultLayout)
    }

    @Test("update normalizes and persists a custom layout")
    func updatePersists() {
        let (store, defaults) = freshStore()
        store.update(Layout(order: [.nextVideo, .nextVideo], hidden: [.more, .more]))

        let reloaded = PlayerButtonLayoutStore(defaults: defaults)
        #expect(reloaded.layout.order.first == .nextVideo)
        #expect(reloaded.layout.hidden == [.more])
        #expect(reloaded.layout == store.layout)
    }
}
