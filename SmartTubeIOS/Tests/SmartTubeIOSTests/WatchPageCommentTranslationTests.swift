import Foundation
import Testing

@testable import SmartTubeIOS

// MARK: - W18 watch-page comment translation row
//
// The send/toggle state machine behind the row is covered by
// CommentWriteActionsTests (W17: success swap, failure keeps original,
// no-transport no-op). These tests cover only the rendering decision the
// shared `CommentRowView` makes from that controller state — the same
// branching the comments overlay uses — without rendering SwiftUI.

@Suite("CommentRowView translation row mode (W18)")
struct WatchPageCommentTranslationTests {

    @Test("hidden when the comment cannot be translated and no translation is showing")
    func hiddenWithoutGate() {
        #expect(
            CommentRowView.translationRowMode(
                canTranslate: false, isTranslating: false, isShowingTranslation: false, hasFailed: false)
                == .hidden)
        // The overlay's outer gate hides the controls even mid-flight or
        // after a failure when neither gate condition holds.
        #expect(
            CommentRowView.translationRowMode(
                canTranslate: false, isTranslating: true, isShowingTranslation: false, hasFailed: true)
                == .hidden)
    }

    @Test("translating wins over showing a translation")
    func translatingWins() {
        #expect(
            CommentRowView.translationRowMode(
                canTranslate: true, isTranslating: true, isShowingTranslation: false, hasFailed: false)
                == .translating)
        #expect(
            CommentRowView.translationRowMode(
                canTranslate: false, isTranslating: true, isShowingTranslation: true, hasFailed: false)
                == .translating)
    }

    @Test("showing a translation offers Show original, even without a translate transport")
    func showOriginalWhenShowing() {
        #expect(
            CommentRowView.translationRowMode(
                canTranslate: true, isTranslating: false, isShowingTranslation: true, hasFailed: false)
                == .showOriginal)
        #expect(
            CommentRowView.translationRowMode(
                canTranslate: false, isTranslating: false, isShowingTranslation: true, hasFailed: true)
                == .showOriginal)
    }

    @Test("otherwise Translate is offered, carrying the failure flag for the inline label")
    func translateOfferedWithFailureFlag() {
        #expect(
            CommentRowView.translationRowMode(
                canTranslate: true, isTranslating: false, isShowingTranslation: false, hasFailed: false)
                == .translate(failed: false))
        #expect(
            CommentRowView.translationRowMode(
                canTranslate: true, isTranslating: false, isShowingTranslation: false, hasFailed: true)
                == .translate(failed: true))
    }

    @Test("W18 accessibility identifiers reuse the centralized Comments namespace")
    func accessibilityIdentifiers() {
        #expect(AccessibilityID.Comments.translateButton("c1") == "comment.translateButton.c1")
        #expect(AccessibilityID.Comments.showOriginalButton("c1") == "comment.showOriginalButton.c1")
    }
}
