import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - YT-06 comment action tokens (parser capture + gated UI model)
//
// Send is intentionally NOT implemented: no verified edit/delete/pin
// endpoint shape exists, so parsing must capture server tokens defensively
// (non-empty strings only, unknown shapes ignored) and surface nothing
// when a token is absent.

@Suite("Comment action tokens parsing (YT-06)")
struct CommentActionTokenParsingTests {

    private let api = InnerTubeAPI()

    private func entityJSON(mutations: [[String: Any]]) -> [String: Any] {
        [
            "frameworkUpdates": [
                "entityBatchUpdate": ["mutations": mutations]
            ]
        ]
    }

    private func entityMutation(_ cep: [String: Any]) -> [String: Any] {
        ["payload": ["commentEntityPayload": cep]]
    }

    @Test("entity format reads plain token fields, gated by isOwn for edit/delete")
    func entityPlainTokens() async throws {
        let json = entityJSON(mutations: [
            entityMutation([
                "properties": [
                    "commentId": "own1",
                    "content": ["content": "Mine"],
                    "publishedTime": "1 day ago",
                    "editToken": "edit-token-1",
                    "deleteToken": "delete-token-1",
                    "pinToken": "pin-token-1",
                ],
                "author": ["displayName": "@me", "isOwn": true],
                "toolbar": ["likeCountNotliked": "1"],
            ]),
            entityMutation([
                "properties": [
                    "commentId": "other1",
                    "content": ["content": "Theirs"],
                    "publishedTime": "1 day ago",
                    "editToken": "edit-token-2",
                    "deleteToken": "delete-token-2",
                ],
                "author": ["displayName": "@other"],
                "toolbar": ["likeCountNotliked": "1"],
            ]),
            entityMutation([
                "properties": [
                    "commentId": "bare1",
                    "content": ["content": "No tokens"],
                    "publishedTime": "1 day ago",
                ],
                "author": ["displayName": "@bare"],
                "toolbar": ["likeCountNotliked": "0"],
            ]),
        ])
        let comments = await api.parseCommentsForTesting(json, replyTokens: [:])
        #expect(comments.count == 3)

        let own = try #require(comments.first { $0.id == "own1" })
        #expect(own.editToken == "edit-token-1")
        #expect(own.deleteToken == "delete-token-1")
        #expect(own.pinToken == "pin-token-1")
        #expect(own.unpinToken == nil)
        #expect(own.canEdit)
        #expect(own.canDelete)
        #expect(own.canPin)

        // Tokens present but not own: edit/delete stay gated off, pin does not.
        let other = try #require(comments.first { $0.id == "other1" })
        #expect(other.editToken == "edit-token-2")
        #expect(!other.canEdit)
        #expect(!other.canDelete)
        #expect(!other.canPin)

        let bare = try #require(comments.first { $0.id == "bare1" })
        #expect(bare.editToken == nil)
        #expect(bare.deleteToken == nil)
        #expect(bare.pinToken == nil)
        #expect(bare.unpinToken == nil)
        #expect(!bare.canEdit)
        #expect(!bare.canDelete)
        #expect(!bare.canPin)
    }

    @Test("entity format reads tokens from actionMenu items and toolbar surface commands")
    func entityMenuTokens() async throws {
        let json = entityJSON(mutations: [
            entityMutation([
                "properties": [
                    "commentId": "menu1",
                    "content": ["content": "Menu tokens"],
                    "publishedTime": "1 day ago",
                    "toolbarSurfaceKey": "surface-menu1",
                ],
                "author": ["displayName": "@me", "isOwn": true],
                "toolbar": ["likeCountNotliked": "1"],
                "actionMenu": [
                    "menuRenderer": [
                        "items": [
                            [
                                "menuServiceItemRenderer": [
                                    "text": ["simpleText": "Edit"],
                                    "serviceEndpoint": [
                                        "performCommentActionEndpoint": ["params": "edit-params-1"]
                                    ],
                                ]
                            ]
                        ]
                    ]
                ],
            ]),
            [
                "payload": [
                    "engagementToolbarSurfaceEntityPayload": [
                        "key": "surface-menu1",
                        "deleteCommand": ["deleteCommentParams": "delete-params-1"],
                        "pinCommand": ["pinCommentParams": "pin-params-1"],
                    ]
                ]
            ],
        ])
        let comments = await api.parseCommentsForTesting(json, replyTokens: [:])
        let menu = try #require(comments.first { $0.id == "menu1" })
        #expect(menu.editToken == "edit-params-1")
        #expect(menu.deleteToken == "delete-params-1")
        #expect(menu.pinToken == "pin-params-1")
        #expect(menu.canEdit)
        #expect(menu.canDelete)
        #expect(menu.canPin)
    }

    @Test("entity pinned comment reads unpin token")
    func entityUnpinToken() async throws {
        let json = entityJSON(mutations: [
            entityMutation([
                "properties": [
                    "commentId": "pinned1",
                    "content": ["content": "Pinned"],
                    "publishedTime": "1 day ago",
                    "isPinned": true,
                    "unpinToken": "unpin-token-1",
                ],
                "author": ["displayName": "@creator"],
                "toolbar": ["likeCountNotliked": "3"],
            ])
        ])
        let comments = await api.parseCommentsForTesting(json, replyTokens: [:])
        let pinned = try #require(comments.first { $0.id == "pinned1" })
        #expect(pinned.isPinned)
        #expect(pinned.unpinToken == "unpin-token-1")
        #expect(pinned.hasPinToken)
        #expect(pinned.canPin)
    }

    @Test("malformed entity tokens are ignored (numbers, empty strings, tokenless endpoints)")
    func entityMalformedTokens() async throws {
        let json = entityJSON(mutations: [
            entityMutation([
                "properties": [
                    "commentId": "bad1",
                    "content": ["content": "Bad tokens"],
                    "publishedTime": "1 day ago",
                    "editToken": 42,
                    "deleteToken": "",
                    "pinCommentEndpoint": ["commentId": "bad1"],
                ],
                "author": ["displayName": "@me", "isOwn": true],
                "toolbar": ["likeCountNotliked": "0"],
                "actionMenu": [
                    "menuRenderer": [
                        "items": [
                            [
                                "menuServiceItemRenderer": [
                                    "text": ["simpleText": "Pin"],
                                    "serviceEndpoint": ["pinCommentEndpoint": ["commentId": "bad1"]],
                                ]
                            ]
                        ]
                    ]
                ],
            ])
        ])
        let comments = await api.parseCommentsForTesting(json, replyTokens: [:])
        let bad = try #require(comments.first { $0.id == "bad1" })
        #expect(bad.editToken == nil)
        #expect(bad.deleteToken == nil)
        #expect(bad.pinToken == nil)
        #expect(!bad.canEdit)
        #expect(!bad.canDelete)
        #expect(!bad.canPin)
    }

    @Test("legacy commentRenderer reads menu endpoint tokens from actionMenu")
    func legacyMenuTokens() async throws {
        let json: [String: Any] = [
            "onResponseReceivedEndpoints": [
                [
                    "reloadContinuationItemsCommand": [
                        "continuationItems": [
                            [
                                "commentRenderer": [
                                    "commentId": "legacy-own",
                                    "authorText": ["simpleText": "Owner"],
                                    "contentText": ["simpleText": "Mine"],
                                    "voteCount": ["simpleText": "7"],
                                    "publishedTimeText": ["simpleText": "1 day ago"],
                                    "isCurrentUser": true,
                                    "actionMenu": [
                                        "menuRenderer": [
                                            "items": [
                                                [
                                                    "menuServiceItemRenderer": [
                                                        "text": ["simpleText": "Edit"],
                                                        "serviceEndpoint": [
                                                            "editCommentEndpoint": [
                                                                "commentId": "legacy-own",
                                                                "params": "legacy-edit-params",
                                                            ]
                                                        ],
                                                    ]
                                                ],
                                                [
                                                    "menuNavigationItemRenderer": [
                                                        "text": ["simpleText": "Delete"],
                                                        "serviceEndpoint": [
                                                            "deleteCommentEndpoint": "legacy-delete-token"
                                                        ],
                                                    ]
                                                ],
                                                [
                                                    "menuServiceItemRenderer": [
                                                        "text": ["simpleText": "Pin"],
                                                        "serviceEndpoint": [
                                                            "pinCommentEndpoint": ["token": "legacy-pin-token"]
                                                        ],
                                                    ]
                                                ],
                                            ]
                                        ]
                                    ],
                                ]
                            ],
                            [
                                "commentRenderer": [
                                    "commentId": "legacy-bare",
                                    "authorText": ["simpleText": "Viewer"],
                                    "contentText": ["simpleText": "Plain"],
                                ]
                            ],
                        ]
                    ]
                ]
            ]
        ]
        let comments = await api.parseCommentsForTesting(json, replyTokens: [:])
        #expect(comments.count == 2)

        let own = try #require(comments.first { $0.id == "legacy-own" })
        #expect(own.isOwn)
        #expect(own.editToken == "legacy-edit-params")
        #expect(own.deleteToken == "legacy-delete-token")
        #expect(own.pinToken == "legacy-pin-token")
        #expect(own.canEdit)
        #expect(own.canDelete)
        #expect(own.canPin)

        let bare = try #require(comments.first { $0.id == "legacy-bare" })
        #expect(bare.editToken == nil)
        #expect(bare.deleteToken == nil)
        #expect(bare.pinToken == nil)
        #expect(!bare.canEdit && !bare.canDelete && !bare.canPin)
    }

    @Test("legacy commentRenderer reads plain token fields and menuEndpoint perform params")
    func legacyPlainAndMenuEndpointTokens() async throws {
        let json: [String: Any] = [
            "onResponseReceivedEndpoints": [
                [
                    "reloadContinuationItemsCommand": [
                        "continuationItems": [
                            [
                                "commentRenderer": [
                                    "commentId": "legacy2",
                                    "authorText": ["simpleText": "Owner"],
                                    "contentText": ["simpleText": "Mine too"],
                                    "isCurrentUser": true,
                                    "editToken": "legacy-edit-plain",
                                    "menuEndpoint": [
                                        "performCommentAction": [
                                            "action": "DELETE",
                                            "params": "legacy-delete-params",
                                        ]
                                    ],
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let comments = await api.parseCommentsForTesting(json, replyTokens: [:])
        let legacy = try #require(comments.first { $0.id == "legacy2" })
        #expect(legacy.editToken == "legacy-edit-plain")
        #expect(legacy.deleteToken == "legacy-delete-params")
    }
}

// MARK: - Model defaults / Codable migration safety

@Suite("Comment action-token model defaults")
struct CommentActionTokenModelTests {

    private func makeComment(
        isOwn: Bool = false,
        editToken: String? = nil,
        deleteToken: String? = nil,
        pinToken: String? = nil
    ) -> SmartTubeIOSCore.Comment {
        SmartTubeIOSCore.Comment(
            id: "c1",
            author: "Author",
            authorAvatarURL: nil,
            text: "Hello",
            likeCount: "1",
            publishedTime: "now",
            isLiked: false,
            isOwn: isOwn,
            editToken: editToken,
            deleteToken: deleteToken,
            pinToken: pinToken
        )
    }

    @Test("empty-string tokens normalize to nil and gate all actions off")
    func emptyTokensNormalize() {
        let comment = makeComment(isOwn: true, editToken: "", deleteToken: "", pinToken: "")
        #expect(comment.editToken == nil)
        #expect(comment.deleteToken == nil)
        #expect(comment.pinToken == nil)
        #expect(!comment.canEdit && !comment.canDelete && !comment.canPin)
    }

    @Test("decoding a pre-token payload defaults the new fields")
    func decodeDefaults() throws {
        let legacyJSON = Data(
            #"{"id":"c1","author":"A","text":"hi","likeCount":"2","publishedTime":"now","isLiked":true}"#
                .utf8)
        let comment = try JSONDecoder().decode(SmartTubeIOSCore.Comment.self, from: legacyJSON)
        #expect(comment.id == "c1")
        #expect(comment.isLiked)
        #expect(comment.replyLevel == 0)
        #expect(!comment.isOwn && !comment.isPinned)
        #expect(comment.editToken == nil)
        #expect(comment.deleteToken == nil)
        #expect(comment.pinToken == nil)
        #expect(comment.unpinToken == nil)
    }

    @Test("tokens round-trip through Codable, empty strings decode as absent")
    func codableRoundTrip() throws {
        let original = makeComment(isOwn: true, editToken: "edit-1", deleteToken: "delete-1", pinToken: "pin-1")
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(SmartTubeIOSCore.Comment.self, from: data)
        #expect(decoded.editToken == "edit-1")
        #expect(decoded.deleteToken == "delete-1")
        #expect(decoded.pinToken == "pin-1")
        #expect(decoded.canEdit && decoded.canDelete && decoded.canPin)

        let emptyJSON = Data(
            #"{"id":"c2","author":"A","text":"hi","likeCount":"0","publishedTime":"now","isLiked":false,"isOwn":true,"editToken":""}"#
                .utf8)
        let empty = try JSONDecoder().decode(SmartTubeIOSCore.Comment.self, from: emptyJSON)
        #expect(empty.editToken == nil)
        #expect(!empty.canEdit)
    }
}

// MARK: - CommentsController guards (no token => no-op, no request)

@Suite("CommentsController comment-action guards")
@MainActor
struct CommentsControllerActionGuardTests {

    private func makeComment(
        isOwn: Bool = false,
        editToken: String? = nil,
        deleteToken: String? = nil,
        pinToken: String? = nil
    ) -> SmartTubeIOSCore.Comment {
        SmartTubeIOSCore.Comment(
            id: "c1",
            author: "Author",
            authorAvatarURL: nil,
            text: "Hello",
            likeCount: "1",
            publishedTime: "now",
            isLiked: false,
            isOwn: isOwn,
            editToken: editToken,
            deleteToken: deleteToken,
            pinToken: pinToken
        )
    }

    @Test("without tokens every action is a no-op and issues no request")
    func noTokenNoRequest() async {
        let mock = MockInnerTubeAPI()
        let controller = CommentsController(api: mock)
        let comment = makeComment()

        #expect(await controller.deleteComment(for: comment, videoId: "v1") == false)
        #expect(await controller.editComment(for: comment, videoId: "v1", newText: "edited") == false)
        #expect(await controller.pinComment(for: comment, videoId: "v1") == false)
        #expect(mock.calls.isEmpty)
        #expect(controller.comments.isEmpty)
    }

    @Test("edit/delete require own; pin requires token; empty edit text rejected")
    func ownershipAndTextGuards() async {
        let mock = MockInnerTubeAPI()
        let controller = CommentsController(api: mock)

        // Someone else's comment carrying tokens: edit/delete gated off.
        let theirs = makeComment(isOwn: false, editToken: "e", deleteToken: "d", pinToken: "p")
        #expect(await controller.deleteComment(for: theirs, videoId: "v1") == false)
        #expect(await controller.editComment(for: theirs, videoId: "v1", newText: "edited") == false)

        // Own comment but blank replacement text.
        let mine = makeComment(isOwn: true, editToken: "e", deleteToken: "d")
        #expect(await controller.editComment(for: mine, videoId: "v1", newText: "   ") == false)
        #expect(mock.calls.isEmpty)
    }

    @Test("with token + ownership the guard passes but still no request is sent (no verified shape)")
    func tokenPresentStillNoSend() async {
        let mock = MockInnerTubeAPI()
        var logs: [String] = []
        let logging = CommentsController(api: mock, logError: { logs.append($0) })
        let mine = makeComment(isOwn: true, editToken: "e", deleteToken: "d", pinToken: "p")

        #expect(await logging.deleteComment(for: mine, videoId: "v1") == false)
        #expect(await logging.editComment(for: mine, videoId: "v1", newText: "edited") == false)
        #expect(await logging.pinComment(for: mine, videoId: "v1") == false)
        #expect(mock.calls.isEmpty)
        #expect(logs.count == 3)
    }
}
