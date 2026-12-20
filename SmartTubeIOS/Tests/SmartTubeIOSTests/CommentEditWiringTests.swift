import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - W11 comment edit/delete UI wiring
//
// The send paths themselves are covered by CommentWriteActionsTests (W10);
// these tests cover the W11 surface contract the UI relies on: a failed
// edit keeps the original text and surfaces `writeErrorMessage` (shown in
// the edit sheet's alert), a failed delete rolls back and surfaces the
// same message (shown in the watch-page/overlay alert), and a later
// success clears it. Pin stays a guarded no-op that surfaces nothing.

private struct CommentEditWiringFailure: Error {}

@MainActor
private final class EditWiringRecordingWriter: CommentWriteAPI {
    struct RecordedEdit {
        let token: String
        let isReply: Bool
        let text: String
    }

    private(set) var deletedTokens: [String] = []
    private(set) var edits: [RecordedEdit] = []
    var deleteError: Error?
    var editError: Error?

    // swiftlint:disable:next async_without_await
    func deleteComment(actionToken: String) async throws {
        deletedTokens.append(actionToken)
        if let deleteError { throw deleteError }
    }

    // swiftlint:disable:next async_without_await
    func editComment(token: String, isReply: Bool, text: String) async throws {
        edits.append(RecordedEdit(token: token, isReply: isReply, text: text))
        if let editError { throw editError }
    }

    // swiftlint:disable:next async_without_await
    func translateComment(text: String, targetLanguage: String) async throws -> String {
        ""
    }
}

@MainActor
private func waitForEditWiringCondition(
    timeout: TimeInterval = 5,
    _ condition: @MainActor () -> Bool
) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline {
        await Task.yield()
    }
}

@Suite("CommentsController edit/delete error surfacing (W11)")
@MainActor
struct CommentEditWiringTests {

    private func makeComment(
        id: String = "c1",
        text: String = "Hello",
        replyLevel: Int = 0,
        isOwn: Bool = true,
        editToken: String? = nil,
        deleteToken: String? = nil,
        pinToken: String? = nil
    ) -> SmartTubeIOSCore.Comment {
        SmartTubeIOSCore.Comment(
            id: id,
            author: "Author",
            authorAvatarURL: nil,
            text: text,
            likeCount: "1",
            publishedTime: "now",
            isLiked: false,
            replyLevel: replyLevel,
            isOwn: isOwn,
            editToken: editToken,
            deleteToken: deleteToken,
            pinToken: pinToken
        )
    }

    private func seededController(
        comments seed: [SmartTubeIOSCore.Comment],
        writer: EditWiringRecordingWriter
    ) async -> CommentsController {
        let mock = MockInnerTubeAPI()
        mock.fetchCommentsHandler = { _, _ in
            CommentsPage(comments: seed, nextPageToken: nil)
        }
        let controller = CommentsController(api: mock, commentWriter: writer)
        controller.load(videoId: "v1")
        await waitForEditWiringCondition { controller.comments.count == seed.count }
        return controller
    }

    @Test("edit failure keeps original text and surfaces writeErrorMessage; success clears it")
    func editFailureSurfacesErrorThenSuccessClears() async {
        let writer = EditWiringRecordingWriter()
        let mine = makeComment(id: "mine", text: "old", editToken: "upd-tok")
        let controller = await seededController(comments: [mine], writer: writer)

        writer.editError = CommentEditWiringFailure()
        #expect(await controller.editComment(for: mine, videoId: "v1", newText: "nope") == false)
        #expect(controller.comments.first?.text == "old")
        #expect(controller.writeErrorMessage?.isEmpty == false)

        writer.editError = nil
        #expect(await controller.editComment(for: mine, videoId: "v1", newText: "fixed"))
        #expect(controller.comments.first?.text == "fixed")
        #expect(controller.writeErrorMessage == nil)
    }

    @Test("delete failure rolls back and surfaces writeErrorMessage; success clears it")
    func deleteFailureSurfacesErrorThenSuccessClears() async {
        let writer = EditWiringRecordingWriter()
        let mine = makeComment(id: "mine", deleteToken: "delete-tok")
        let other = makeComment(id: "other", isOwn: false)
        let controller = await seededController(comments: [mine, other], writer: writer)

        writer.deleteError = CommentEditWiringFailure()
        #expect(await controller.deleteComment(for: mine, videoId: "v1") == false)
        #expect(controller.comments.map(\.id) == ["mine", "other"])
        #expect(controller.writeErrorMessage?.isEmpty == false)

        writer.deleteError = nil
        #expect(await controller.deleteComment(for: mine, videoId: "v1"))
        #expect(controller.comments.map(\.id) == ["other"])
        #expect(controller.writeErrorMessage == nil)
    }

    @Test("guard no-op without a write transport surfaces no error and mutates nothing")
    func guardNoOpSurfacesNothing() async {
        let mock = MockInnerTubeAPI()
        let mine = makeComment(id: "mine", editToken: "upd-tok", deleteToken: "delete-tok")
        mock.fetchCommentsHandler = { _, _ in CommentsPage(comments: [mine], nextPageToken: nil) }
        let controller = CommentsController(api: mock)
        controller.load(videoId: "v1")
        await waitForEditWiringCondition { controller.comments.count == 1 }

        #expect(await controller.editComment(for: mine, videoId: "v1", newText: "edited") == false)
        #expect(await controller.deleteComment(for: mine, videoId: "v1") == false)
        #expect(controller.comments.first?.text == "Hello")
        #expect(controller.writeErrorMessage == nil)
    }

    @Test("pin stays blocked and surfaces no error or request")
    func pinStillBlockedNoError() async {
        let writer = EditWiringRecordingWriter()
        let pinned = makeComment(id: "p1", pinToken: "pin-tok")
        let controller = await seededController(comments: [pinned], writer: writer)

        #expect(await controller.pinComment(for: pinned, videoId: "v1") == false)
        #expect(writer.deletedTokens.isEmpty)
        #expect(writer.edits.isEmpty)
        #expect(controller.writeErrorMessage == nil)
    }
}

@Suite("CommentEditSheet save gating and identifiers (W11)")
struct CommentEditSheetTests {

    @Test("save is enabled only for non-empty (after trim) text while not saving")
    func saveEnabledGating() {
        #expect(CommentEditSheet.saveEnabled(draft: "", isSaving: false) == false)
        #expect(CommentEditSheet.saveEnabled(draft: "   \n ", isSaving: false) == false)
        #expect(CommentEditSheet.saveEnabled(draft: "fixed", isSaving: false))
        #expect(CommentEditSheet.saveEnabled(draft: "fixed", isSaving: true) == false)
    }

    @Test("W11 accessibility identifiers are byte-stable in the Comments namespace")
    func accessibilityIdentifiers() {
        #expect(AccessibilityID.Comments.editSheet == "comment.editSheet")
        #expect(AccessibilityID.Comments.editSheetField == "comment.editSheet.field")
        #expect(AccessibilityID.Comments.editSheetSaveButton == "comment.editSheet.saveButton")
        #expect(AccessibilityID.Comments.editSheetCancelButton == "comment.editSheet.cancelButton")
        #expect(AccessibilityID.Comments.actionMenuButton("c1") == "comment.actionMenu.c1")
        #expect(AccessibilityID.Comments.editButton("c1") == "comment.editButton.c1")
        #expect(AccessibilityID.Comments.deleteButton("c1") == "comment.deleteButton.c1")
        #expect(AccessibilityID.Comments.pinButton("c1") == "comment.pinButton.c1")
    }
}
