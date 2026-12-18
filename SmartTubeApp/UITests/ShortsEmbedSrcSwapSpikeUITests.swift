#if os(iOS)
import XCTest

// MARK: - ShortsSpikeRemovalUITests
//
// The standalone iframe-src-swap spike that this file used to test was removed
// in the W5 dead-code cleanup (ENG-06): its view and view model, plus the
// RootView presentation behind the spike launch argument, were demonstrably
// unreferenced by any production path. The iframe-src-swap mechanism itself is
// production code and stays covered end-to-end by ShortsEmbedPlayerUITests,
// which exercises the same ready/tick cycle through real Shorts feed data and
// real swipe gestures. This placeholder keeps the file (and its place in the
// UI-test target) valid without referencing the deleted symbols.
final class ShortsSpikeRemovalUITests: XCTestCase {

    func testStandaloneSpikeRemoved() throws {
        throw XCTSkip(
            "Standalone Shorts iframe-src-swap spike removed in W5 dead-code cleanup; "
                + "production path is covered by ShortsEmbedPlayerUITests.")
    }
}
#endif
