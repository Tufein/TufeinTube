import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - W10 comment writes (delete/edit verified shapes, pin blocked)
//
// Delete: replay the captured `performCommentActionEndpoint` token in
// `actions` to `comment/perform_comment_action` (Koda, limusic,
// youtubei.js PerformCommentActionEndpoint).
// Edit: replay captured update-dialog params to
// `comment/update_comment` / `comment/update_comment_reply` (limusic
// EDIT_SHAPES, StreamTube YouTubeWeb.editComment, YMusicV4 yt/comment/edit).
// Pin: no verified public shape — guarded no-op only (asserted below).
// V3 re-verification (2026-12-20): re-checked youtubei.js (`CommentView`
// has no pin method and parses no comment menu; `PerformCommentAction`
// replay is generic and never shown with a Pin token), NewPipeExtractor
// and LibreTube (read-only `pinned` state only). The pin/unpin capture
// test below pins the exact hypothesis a real creator-context capture
// must confirm — a Pin/Unpin-labelled menu item whose subtree carries a
// `performCommentActionEndpoint` token, mirroring delete's proven
// mechanism — without treating it as a verified send shape: the
// controller test still asserts nothing is sent. See the capture spec in
// `InnerTubeAPI+Comments.swift` (Comment writes MARK).
// W17 translate: youtubei.js `CommentView.translate` builds the type-22
// action locally (no comment/video id, proto placeholders `" "`,
// `unkNum` 2, `translate_comment_params` field 31 carrying the
// sanitized text + target language) and reads the answer from
// `commentEntityPayload.translatedContent.content`. There is no server
// translate token in any public source — the golden encoding and
// request-shape tests below pin that local build byte-for-byte.

// MARK: - Parser: proven menu shapes

@Suite("Comment write-token parsing (W10 proven shapes)")
struct CommentWriteTokenParsingTests {

    private let api = InnerTubeAPI()

    private func entityJSON(mutations: [[String: Any]]) -> [String: Any] {
        ["frameworkUpdates": ["entityBatchUpdate": ["mutations": mutations]]]
    }

    private func ownComment(
        id: String, replyLevel: Int = 0, surfaceKey: String? = nil
    ) -> [String: Any] {
        var properties: [String: Any] = [
            "commentId": id,
            "content": ["content": "Text \(id)"],
            "publishedTime": "1 day ago",
            "replyLevel": replyLevel,
        ]
        if let surfaceKey { properties["toolbarSurfaceKey"] = surfaceKey }
        return [
            "payload": [
                "commentEntityPayload": [
                    "properties": properties,
                    "author": ["displayName": "@me", "isCurrentUser": true],
                    "toolbar": ["likeCountNotliked": "1"],
                ] as [String: Any]
            ]
        ]
    }

    private func surfaceMutation(key: String, menuCommand: [String: Any]) -> [String: Any] {
        [
            "payload": [
                "engagementToolbarSurfaceEntityPayload": [
                    "key": key,
                    "menuCommand": menuCommand,
                ] as [String: Any]
            ]
        ]
    }

    private func menu(items: [[String: Any]]) -> [String: Any] {
        [
            "innertubeCommand": [
                "menuEndpoint": [
                    "menu": ["menuRenderer": ["items": items] as [String: Any]] as [String: Any]
                ] as [String: Any]
            ] as [String: Any]
        ]
    }

    @Test("delete token comes from the Delete item's confirm-dialog perform endpoint")
    func kodaDeleteShape() async throws {
        func item(_ action: [String: Any]) -> [String: Any] {
            [
                "menuNavigationItemRenderer": [
                    "text": ["runs": [["text": "Delete"]]],
                    "navigationEndpoint": [
                        "confirmDialogEndpoint": [
                            "content": [
                                "confirmDialogRenderer": [
                                    "confirmButton": [
                                        "buttonRenderer": [
                                            "serviceEndpoint": [
                                                "performCommentActionEndpoint": action
                                            ] as [String: Any]
                                        ] as [String: Any]
                                    ] as [String: Any]
                                ] as [String: Any]
                            ] as [String: Any]
                        ] as [String: Any]
                    ] as [String: Any],
                ] as [String: Any]
            ]
        }
        let json = entityJSON(mutations: [
            ownComment(id: "own1", surfaceKey: "surf1"),
            surfaceMutation(key: "surf1", menuCommand: menu(items: [item(["action": "delete-action-1"])])),
        ])
        let comments = await api.parseCommentsForTesting(json, replyTokens: [:])
        let own = try #require(comments.first { $0.id == "own1" })
        #expect(own.deleteToken == "delete-action-1")
        #expect(own.canDelete)

        // `actions` array form (single token) resolves the same way.
        let jsonActions = entityJSON(mutations: [
            ownComment(id: "own2", surfaceKey: "surf2"),
            surfaceMutation(
                key: "surf2", menuCommand: menu(items: [item(["actions": ["delete-action-2"]])])),
        ])
        let comments2 = await api.parseCommentsForTesting(jsonActions, replyTokens: [:])
        let own2 = try #require(comments2.first { $0.id == "own2" })
        #expect(own2.deleteToken == "delete-action-2")
    }

    @Test("edit token comes from the update dialog submit endpoint, gated by reply level")
    func limusicEditShapes() async throws {
        func editItem(endpointKey: String, paramsKey: String, params: String) -> [String: Any] {
            [
                "menuNavigationItemRenderer": [
                    "text": ["runs": [["text": "Edit"]]],
                    "navigationEndpoint": [
                        "updateCommentDialogEndpoint": [
                            "dialog": [
                                "commentDialogRenderer": [
                                    "submitButton": [
                                        "buttonRenderer": [
                                            "serviceEndpoint": [
                                                endpointKey: [paramsKey: params] as [String: Any]
                                            ] as [String: Any]
                                        ] as [String: Any]
                                    ] as [String: Any]
                                ] as [String: Any]
                            ] as [String: Any]
                        ] as [String: Any]
                    ] as [String: Any],
                ] as [String: Any]
            ]
        }
        // Top-level: updateCommentEndpoint.updateCommentParams.
        let top = entityJSON(mutations: [
            ownComment(id: "top1", surfaceKey: "surfT"),
            surfaceMutation(
                key: "surfT",
                menuCommand: menu(items: [
                    editItem(
                        endpointKey: "updateCommentEndpoint",
                        paramsKey: "updateCommentParams",
                        params: "upd-top-1")
                ])),
        ])
        let topComments = await api.parseCommentsForTesting(top, replyTokens: [:])
        let topComment = try #require(topComments.first { $0.id == "top1" })
        #expect(topComment.editToken == "upd-top-1")
        #expect(topComment.canEdit)

        // Reply: updateReplyParams only captured at reply level.
        let reply = entityJSON(mutations: [
            ownComment(id: "reply1", replyLevel: 1, surfaceKey: "surfR"),
            surfaceMutation(
                key: "surfR",
                menuCommand: menu(items: [
                    editItem(
                        endpointKey: "updateCommentReplyEndpoint",
                        paramsKey: "updateReplyParams",
                        params: "upd-reply-1")
                ])),
        ])
        let replyComments = await api.parseCommentsForTesting(reply, replyTokens: [:])
        let replyComment = try #require(replyComments.first { $0.id == "reply1" })
        #expect(replyComment.editToken == "upd-reply-1")

        // A reply-shaped token on a top-level comment is NOT captured as a
        // top-level edit token (it would be sent to the wrong endpoint).
        let mismatched = entityJSON(mutations: [
            ownComment(id: "top2", replyLevel: 0, surfaceKey: "surfM"),
            surfaceMutation(
                key: "surfM",
                menuCommand: menu(items: [
                    editItem(
                        endpointKey: "updateCommentReplyEndpoint",
                        paramsKey: "updateReplyParams",
                        params: "upd-reply-x")
                ])),
        ])
        let mismatchedComments = await api.parseCommentsForTesting(mismatched, replyTokens: [:])
        let mismatchedComment = try #require(mismatchedComments.first { $0.id == "top2" })
        #expect(mismatchedComment.editToken == nil)
    }

    @Test("a like toolbar perform token is not captured as delete or edit")
    func likeTokenNotCaptured() async throws {
        let json = entityJSON(mutations: [
            ownComment(id: "own3", surfaceKey: "surf3"),
            [
                "payload": [
                    "engagementToolbarSurfaceEntityPayload": [
                        "key": "surf3",
                        "likeCommand": [
                            "innertubeCommand": [
                                "performCommentActionEndpoint": ["action": "like-token-1"]
                            ] as [String: Any]
                        ] as [String: Any],
                    ] as [String: Any]
                ]
            ],
        ])
        let comments = await api.parseCommentsForTesting(json, replyTokens: [:])
        let own = try #require(comments.first { $0.id == "own3" })
        #expect(own.deleteToken == nil)
        #expect(own.editToken == nil)
        #expect(!own.canDelete && !own.canEdit)
    }

    @Test("V3 capture hypothesis: Pin/Unpin-labelled items carry perform tokens (capture only, never sent)")
    func pinUnpinPerformTokenCaptureHypothesis() async throws {
        func confirmItem(label: String, action: [String: Any]) -> [String: Any] {
            [
                "menuNavigationItemRenderer": [
                    "text": ["runs": [["text": label]]],
                    "navigationEndpoint": [
                        "confirmDialogEndpoint": [
                            "content": [
                                "confirmDialogRenderer": [
                                    "confirmButton": [
                                        "buttonRenderer": [
                                            "serviceEndpoint": [
                                                "performCommentActionEndpoint": action
                                            ] as [String: Any]
                                        ] as [String: Any]
                                    ] as [String: Any]
                                ] as [String: Any]
                            ] as [String: Any]
                        ] as [String: Any]
                    ] as [String: Any],
                ] as [String: Any]
            ]
        }
        func fanComment(id: String, surfaceKey: String, isPinned: Bool) -> [String: Any] {
            var properties: [String: Any] = [
                "commentId": id,
                "content": ["content": "Fan text \(id)"],
                "publishedTime": "1 hour ago",
                "replyLevel": 0,
                "toolbarSurfaceKey": surfaceKey,
            ]
            if isPinned { properties["isPinned"] = true }
            return [
                "payload": [
                    "commentEntityPayload": [
                        "properties": properties,
                        "author": ["displayName": "@fan"],
                        "toolbar": ["likeCountNotliked": "4"],
                    ] as [String: Any]
                ]
            ]
        }
        let json = entityJSON(mutations: [
            fanComment(id: "fan1", surfaceKey: "surfPin", isPinned: false),
            surfaceMutation(
                key: "surfPin",
                menuCommand: menu(items: [confirmItem(label: "Pin", action: ["action": "pin-action-1"])])),
            fanComment(id: "fan2", surfaceKey: "surfUnpin", isPinned: true),
            surfaceMutation(
                key: "surfUnpin",
                menuCommand: menu(items: [
                    confirmItem(label: "Unpin", action: ["actions": ["unpin-action-1"]])
                ])),
        ])
        let comments = await api.parseCommentsForTesting(json, replyTokens: [:])

        // Creator-on-others'-comment pin: not own, so edit/delete stay
        // gated off, but the captured pin token alone enables `canPin`.
        let pinTarget = try #require(comments.first { $0.id == "fan1" })
        #expect(pinTarget.pinToken == "pin-action-1")
        #expect(pinTarget.unpinToken == nil)
        #expect(!pinTarget.isOwn && !pinTarget.isPinned)
        #expect(pinTarget.canPin)
        #expect(!pinTarget.canEdit && !pinTarget.canDelete)

        // Already-pinned comment: the Unpin item's token lands in
        // `unpinToken` (never misfiled as a pin token).
        let pinned = try #require(comments.first { $0.id == "fan2" })
        #expect(pinned.unpinToken == "unpin-action-1")
        #expect(pinned.pinToken == nil)
        #expect(pinned.isPinned)
        #expect(pinned.hasPinToken && pinned.canPin)
    }
}

// MARK: - API request shapes (URLProtocol stub, serialized)

private final class CommentWriteStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responses: [String: (statusCode: Int, body: Data)] = [:]
    nonisolated(unsafe) static var capturedBodies: [String: Data] = [:]

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url?.absoluteString ?? ""
        for key in Self.responses.keys where url.contains(key) {
            if let body = request.commentWriteBodyOrAccumulated() {
                Self.capturedBodies[key] = body
            }
        }
        let match = Self.responses.filter { url.contains($0.key) }
            .max(by: { $0.key.count < $1.key.count })
        let (statusCode, body) =
            match.map { ($0.value.statusCode, $0.value.body) } ?? (200, Data("{}".utf8))
        let httpResponse = HTTPURLResponse(
            url: request.url!, statusCode: statusCode, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

extension URLRequest {
    fileprivate func commentWriteBodyOrAccumulated() -> Data? {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: bufferSize)
            if read > 0 { data.append(buffer, count: read) }
            if read <= 0 { break }
        }
        return data
    }
}

@Suite("Comment delete/edit request shapes (W10)", .serialized)
struct CommentWriteRequestShapeTests {

    private func makeAPI() -> InnerTubeAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CommentWriteStubURLProtocol.self]
        return InnerTubeAPI(authToken: "fake-token", session: URLSession(configuration: config))
    }

    private func capturedBody(_ key: String) throws -> [String: Any] {
        let data = try #require(CommentWriteStubURLProtocol.capturedBodies[key])
        let body = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return try #require(body)
    }

    private func clientName(_ body: [String: Any]) -> String? {
        ((body["context"] as? [String: Any])?["client"] as? [String: Any])?["clientName"] as? String
    }

    @Test("delete replays the captured action token verbatim in actions")
    func deleteSendsCapturedToken() async throws {
        CommentWriteStubURLProtocol.responses = [
            "comment/perform_comment_action": (200, Data("{}".utf8))
        ]
        CommentWriteStubURLProtocol.capturedBodies = [:]
        try await makeAPI().deleteComment(actionToken: "DELETE_ACTION_TOKEN_1")

        let body = try capturedBody("comment/perform_comment_action")
        #expect(body["actions"] as? [String] == ["DELETE_ACTION_TOKEN_1"])
        #expect(clientName(body) == "TVHTML5")
    }

    @Test("delete is refused on a failed status and on a top-level error")
    func deleteRejections() async {
        for reply in [
            #"{"actionResult":{"status":"STATUS_FAILED"}}"#,
            #"{"error":{"code":400,"message":"bad"}}"#,
        ] {
            CommentWriteStubURLProtocol.responses = [
                "comment/perform_comment_action": (200, Data(reply.utf8))
            ]
            CommentWriteStubURLProtocol.capturedBodies = [:]
            var threw = false
            do {
                try await makeAPI().deleteComment(actionToken: "DELETE_ACTION_TOKEN_1")
            } catch {
                threw = true
            }
            #expect(threw, "delete must be refused for reply: \(reply)")
        }
    }

    @Test("delete treats a 404 as already-gone success")
    func delete404IsSuccess() async throws {
        CommentWriteStubURLProtocol.responses = [
            "comment/perform_comment_action": (404, Data("{}".utf8))
        ]
        CommentWriteStubURLProtocol.capturedBodies = [:]
        try await makeAPI().deleteComment(actionToken: "DELETE_ACTION_TOKEN_1")
    }

    @Test("top-level edit posts updateCommentParams + commentText to update_comment")
    func editTopLevelShape() async throws {
        CommentWriteStubURLProtocol.responses = [
            "comment/update_comment": (
                200, Data(#"{"actionResult":{"status":"STATUS_SUCCEEDED"}}"#.utf8)
            )
        ]
        CommentWriteStubURLProtocol.capturedBodies = [:]
        try await makeAPI().editComment(token: "UPD_TOP_1", isReply: false, text: "  edited text  ")

        let body = try capturedBody("comment/update_comment")
        #expect(body["updateCommentParams"] as? String == "UPD_TOP_1")
        #expect(body["commentText"] as? String == "edited text")
        #expect(body["updateReplyParams"] == nil)
        #expect(body["replyText"] == nil)
        #expect(clientName(body) == "TVHTML5")
    }

    @Test("reply edit posts updateReplyParams + replyText to update_comment_reply")
    func editReplyShape() async throws {
        CommentWriteStubURLProtocol.responses = [
            "comment/update_comment_reply": (
                200, Data(#"{"actionResult":{"status":"STATUS_SUCCEEDED"}}"#.utf8)
            )
        ]
        CommentWriteStubURLProtocol.capturedBodies = [:]
        try await makeAPI().editComment(token: "UPD_REPLY_1", isReply: true, text: "edited reply")

        let body = try capturedBody("comment/update_comment_reply")
        #expect(body["updateReplyParams"] as? String == "UPD_REPLY_1")
        #expect(body["replyText"] as? String == "edited reply")
        #expect(body["updateCommentParams"] == nil)
        #expect(body["commentText"] == nil)
    }

    @Test("edit is refused on a failed status")
    func editRejection() async {
        CommentWriteStubURLProtocol.responses = [
            "comment/update_comment": (
                200, Data(#"{"actionResult":{"status":"STATUS_FAILED"}}"#.utf8)
            )
        ]
        CommentWriteStubURLProtocol.capturedBodies = [:]
        var threw = false
        do {
            try await makeAPI().editComment(token: "UPD_TOP_1", isReply: false, text: "edited")
        } catch {
            threw = true
        }
        #expect(threw)
    }

    // MARK: Translate (W17) — same serialized stub suite, never a parallel one

    /// Golden for text "Hallo wereld!", target "en": fields 1=22, 3=" ",
    /// 5=" ", 2=2, 23=" ", 31={3:{1:{1:text}}, 2:" ", 4:"en"} in
    /// ts-proto encode order, base64 with encodeURIComponent escaping.
    private var translateGoldenAction: String {
        "CBYaASAqASAQAroBASD6ARoaEQoPCg1IYWxsbyB3ZXJlbGQhEgEgIgJlbg%3D%3D"
    }

    @Test("translate action params match youtubei.js encodeCommentActionParams(22, …) byte-for-byte")
    func translateActionGolden() {
        let action = InnerTubeAPI.translateCommentActionParam(text: "Hallo wereld!", targetLanguage: "en")
        #expect(action == translateGoldenAction)
    }

    @Test("translate sanitizer drops emoji/symbols like youtubei.js' \\p{L}\\p{N}\\p{P}\\p{Z} filter")
    func translateSanitizer() {
        #expect(InnerTubeAPI.sanitizedCommentTextForTranslation("Hallo 😀 wereld!") == "Hallo  wereld!")
        #expect(InnerTubeAPI.sanitizedCommentTextForTranslation("😀🎉").isEmpty)
        #expect(InnerTubeAPI.sanitizedCommentTextForTranslation("Hallo wereld!") == "Hallo wereld!")
    }

    @Test("translate posts {action} (singular) to perform_comment_action and returns translatedContent")
    func translateRequestShape() async throws {
        let reply = """
            {"frameworkUpdates":{"entityBatchUpdate":{"mutations":[
              {"payload":{"commentEntityPayload":{"translatedContent":{"content":"Hello world!"}}}}
            ]}}}
            """
        CommentWriteStubURLProtocol.responses = [
            "comment/perform_comment_action": (200, Data(reply.utf8))
        ]
        CommentWriteStubURLProtocol.capturedBodies = [:]

        let translated = try await makeAPI().translateComment(text: "Hallo wereld!", targetLanguage: "en")
        #expect(translated == "Hello world!")

        let body = try capturedBody("comment/perform_comment_action")
        #expect(body["action"] as? String == translateGoldenAction)
        #expect(body["actions"] == nil)
        #expect(clientName(body) == "TVHTML5")
    }

    @Test("translate throws when the answer carries no translated content")
    func translateMissingContentThrows() async {
        for reply in [
            "{}",
            #"{"frameworkUpdates":{"entityBatchUpdate":{"mutations":[{"payload":{"commentEntityPayload":{"properties":{"content":{"content":"Hallo"}}}}}]}}}"#,
            #"{"error":{"code":400,"message":"bad"}}"#,
        ] {
            CommentWriteStubURLProtocol.responses = [
                "comment/perform_comment_action": (200, Data(reply.utf8))
            ]
            CommentWriteStubURLProtocol.capturedBodies = [:]
            var threw = false
            do {
                _ = try await makeAPI().translateComment(text: "Hallo wereld!", targetLanguage: "en")
            } catch {
                threw = true
            }
            #expect(threw, "translate must throw for reply: \(reply)")
        }
    }

    @Test("translate throws without sending for emoji-only text or an empty target")
    func translateNothingToSendThrows() async {
        CommentWriteStubURLProtocol.responses = [
            "comment/perform_comment_action": (200, Data("{}".utf8))
        ]
        CommentWriteStubURLProtocol.capturedBodies = [:]
        for (text, target) in [("😀🎉", "en"), ("Hallo", "  ")] {
            var threw = false
            do {
                _ = try await makeAPI().translateComment(text: text, targetLanguage: target)
            } catch {
                threw = true
            }
            #expect(threw, "translate must throw for text=\(text) target=\(target)")
        }
        #expect(CommentWriteStubURLProtocol.capturedBodies["comment/perform_comment_action"] == nil)
    }
}

// MARK: - CommentsController sends (recording writer fake)

private struct CommentWriteTestFailure: Error {}

@MainActor
private final class RecordingCommentWriter: CommentWriteAPI {
    private(set) var deletedTokens: [String] = []
    private(set) var edits: [(token: String, isReply: Bool, text: String)] = []
    private(set) var translations: [(text: String, targetLanguage: String)] = []
    var deleteError: Error?
    var editError: Error?
    var translateError: Error?
    var translateResult = "Hello!"

    func deleteComment(actionToken: String) async throws {
        deletedTokens.append(actionToken)
        if let deleteError { throw deleteError }
    }

    func editComment(token: String, isReply: Bool, text: String) async throws {
        edits.append((token: token, isReply: isReply, text: text))
        if let editError { throw editError }
    }

    // swiftlint:disable:next async_without_await
    func translateComment(text: String, targetLanguage: String) async throws -> String {
        translations.append((text: text, targetLanguage: targetLanguage))
        if let translateError { throw translateError }
        return translateResult
    }
}

@MainActor
private func waitForWriteCondition(
    timeout: TimeInterval = 5,
    _ condition: @MainActor () -> Bool
) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline {
        await Task.yield()
    }
}

@Suite("CommentsController delete/edit sends (W10)")
@MainActor
struct CommentsControllerWriteTests {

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
        writer: RecordingCommentWriter
    ) async -> CommentsController {
        let mock = MockInnerTubeAPI()
        mock.fetchCommentsHandler = { _, _ in
            CommentsPage(comments: seed, nextPageToken: nil)
        }
        let controller = CommentsController(api: mock, commentWriter: writer)
        controller.load(videoId: "v1")
        await waitForWriteCondition { controller.comments.count == seed.count }
        return controller
    }

    @Test("delete success keeps the optimistic removal and sends the captured token")
    func deleteSuccess() async {
        let writer = RecordingCommentWriter()
        let mine = makeComment(id: "mine", deleteToken: "delete-tok")
        let other = makeComment(id: "other", isOwn: false)
        let controller = await seededController(comments: [mine, other], writer: writer)

        #expect(await controller.deleteComment(for: mine, videoId: "v1"))
        #expect(writer.deletedTokens == ["delete-tok"])
        #expect(controller.comments.map(\.id) == ["other"])
    }

    @Test("delete failure rolls the list back")
    func deleteFailureRollsBack() async {
        let writer = RecordingCommentWriter()
        writer.deleteError = CommentWriteTestFailure()
        let mine = makeComment(id: "mine", deleteToken: "delete-tok")
        let other = makeComment(id: "other", isOwn: false)
        let controller = await seededController(comments: [mine, other], writer: writer)

        #expect(await controller.deleteComment(for: mine, videoId: "v1") == false)
        #expect(writer.deletedTokens == ["delete-tok"])
        #expect(controller.comments.map(\.id) == ["mine", "other"])
    }

    @Test("delete without a write transport mutates nothing and sends nothing")
    func deleteWithoutWriter() async {
        let mock = MockInnerTubeAPI()
        let mine = makeComment(id: "mine", deleteToken: "delete-tok")
        mock.fetchCommentsHandler = { _, _ in CommentsPage(comments: [mine], nextPageToken: nil) }
        var logs: [String] = []
        let controller = CommentsController(api: mock, logError: { logs.append($0) })
        controller.load(videoId: "v1")
        await waitForWriteCondition { controller.comments.count == 1 }

        #expect(await controller.deleteComment(for: mine, videoId: "v1") == false)
        #expect(controller.comments.map(\.id) == ["mine"])
        #expect(mock.calls.filter { $0.method == "deleteComment" }.isEmpty)
        #expect(logs.count == 1)
    }

    @Test("edit success sends trimmed text with the right shape and applies it locally")
    func editSuccessTopLevel() async {
        let writer = RecordingCommentWriter()
        let mine = makeComment(id: "mine", text: "old", editToken: "upd-tok")
        let controller = await seededController(comments: [mine], writer: writer)

        #expect(await controller.editComment(for: mine, videoId: "v1", newText: "  new text  "))
        #expect(writer.edits.count == 1)
        #expect(writer.edits.first?.token == "upd-tok")
        #expect(writer.edits.first?.isReply == false)
        #expect(writer.edits.first?.text == "new text")
        #expect(controller.comments.first?.text == "new text")
    }

    @Test("reply edit uses the reply shape; failure leaves text untouched")
    func editReplyAndFailure() async {
        let writer = RecordingCommentWriter()
        let reply = makeComment(id: "r1", text: "old reply", replyLevel: 1, editToken: "upd-reply-tok")
        let controller = await seededController(comments: [reply], writer: writer)

        writer.editError = CommentWriteTestFailure()
        #expect(await controller.editComment(for: reply, videoId: "v1", newText: "nope") == false)
        #expect(controller.comments.first?.text == "old reply")

        writer.editError = nil
        #expect(await controller.editComment(for: reply, videoId: "v1", newText: "fixed"))
        #expect(writer.edits.last?.isReply == true)
        #expect(controller.comments.first?.text == "fixed")
    }

    @Test("pin stays a guarded no-op even with a writer present")
    func pinStillBlocked() async {
        let writer = RecordingCommentWriter()
        let pinned = makeComment(id: "p1", pinToken: "pin-tok")
        let controller = await seededController(comments: [pinned], writer: writer)

        #expect(await controller.pinComment(for: pinned, videoId: "v1") == false)
        #expect(writer.deletedTokens.isEmpty)
        #expect(writer.edits.isEmpty)
        #expect(writer.translations.isEmpty)
        #expect(controller.comments.first?.isPinned == false)
    }

    @Test("translate success swaps in the translated text and toggles back to the original")
    func translateSuccessSwapsAndToggles() async {
        let writer = RecordingCommentWriter()
        writer.translateResult = "Hello"
        // Another user's comment: translate must not require ownership.
        let other = makeComment(id: "other", text: "Hallo", isOwn: false)
        let controller = await seededController(comments: [other], writer: writer)

        #expect(controller.canTranslate(other))
        #expect(await controller.translateComment(for: other, videoId: "v1", targetLanguage: "en"))
        #expect(writer.translations.count == 1)
        #expect(writer.translations.first?.text == "Hallo")
        #expect(writer.translations.first?.targetLanguage == "en")
        #expect(controller.comments.first?.text == "Hello")
        #expect(controller.isShowingTranslation("other"))
        #expect(!controller.hasTranslateFailed("other"))
        #expect(!controller.isTranslatingComment("other"))

        controller.toggleTranslationDisplay(for: other)
        #expect(controller.comments.first?.text == "Hallo")
        #expect(!controller.isShowingTranslation("other"))

        controller.toggleTranslationDisplay(for: other)
        #expect(controller.comments.first?.text == "Hello")
        #expect(controller.isShowingTranslation("other"))
        // Toggling never re-sends.
        #expect(writer.translations.count == 1)
    }

    @Test("translate failure keeps the original visible and marks the comment failed")
    func translateFailureKeepsOriginal() async {
        let writer = RecordingCommentWriter()
        writer.translateError = CommentWriteTestFailure()
        let other = makeComment(id: "other", text: "Hallo", isOwn: false)
        let controller = await seededController(comments: [other], writer: writer)

        #expect(await controller.translateComment(for: other, videoId: "v1", targetLanguage: "en") == false)
        #expect(writer.translations.count == 1)
        #expect(controller.comments.first?.text == "Hallo")
        #expect(!controller.isShowingTranslation("other"))
        #expect(controller.hasTranslateFailed("other"))
        #expect(!controller.isTranslatingComment("other"))
    }

    @Test("translate without a write transport is a no-op and mutates nothing")
    func translateWithoutWriter() async {
        let mock = MockInnerTubeAPI()
        let other = makeComment(id: "other", text: "Hallo", isOwn: false)
        mock.fetchCommentsHandler = { _, _ in CommentsPage(comments: [other], nextPageToken: nil) }
        let controller = CommentsController(api: mock)
        controller.load(videoId: "v1")
        await waitForWriteCondition { controller.comments.count == 1 }

        #expect(!controller.canTranslateComments)
        #expect(!controller.canTranslate(other))
        #expect(await controller.translateComment(for: other, videoId: "v1", targetLanguage: "en") == false)
        #expect(controller.comments.first?.text == "Hallo")
        #expect(!controller.hasTranslateFailed("other"))
    }
}
