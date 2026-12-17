import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Helpers

private struct CommentTestFailure: Error {}

@MainActor
private func waitForCommentsCondition(
    timeout: TimeInterval = 5,
    _ condition: @MainActor () -> Bool
) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline {
        await Task.yield()
    }
}

// MARK: - Comment flags parsing

@Suite("Comment flags parsing (pinned/hearted/creator/own)")
struct CommentFlagParsingTests {

    private let api = InnerTubeAPI()

    @Test("entity format reads flags from properties/author/toolbar/surface payloads")
    func entityFlagsParsing() async throws {
        let json: [String: Any] = [
            "frameworkUpdates": [
                "entityBatchUpdate": [
                    "mutations": [
                        [
                            "payload": [
                                "commentEntityPayload": [
                                    "properties": [
                                        "commentId": "pinned1",
                                        "content": ["content": "Pinned creator comment"],
                                        "publishedTime": "1 day ago",
                                        "isPinned": true,
                                    ],
                                    "author": [
                                        "displayName": "@creator",
                                        "isCreator": true,
                                        "isOwn": true,
                                    ],
                                    "toolbar": [
                                        "likeCountNotliked": "5",
                                        "isHearted": true,
                                    ],
                                ]
                            ]
                        ],
                        [
                            "payload": [
                                "commentSurfaceEntityPayload": [
                                    "commentId": "surface1",
                                    "isHearted": true,
                                ]
                            ]
                        ],
                        [
                            "payload": [
                                "commentEntityPayload": [
                                    "properties": [
                                        "commentId": "surface1",
                                        "content": ["content": "Hearted via surface payload"],
                                        "publishedTime": "2 days ago",
                                    ],
                                    "author": ["displayName": "@fan"],
                                    "toolbar": ["likeCountNotliked": "1"],
                                ]
                            ]
                        ],
                        [
                            "payload": [
                                "commentEntityPayload": [
                                    "properties": [
                                        "commentId": "plain",
                                        "content": ["content": "Plain comment"],
                                        "publishedTime": "3 days ago",
                                    ],
                                    "author": ["displayName": "@plain"],
                                    "toolbar": ["likeCountNotliked": "0"],
                                ]
                            ]
                        ],
                    ]
                ]
            ]
        ]
        let comments = await api.parseCommentsForTesting(json, replyTokens: [:])
        #expect(comments.count == 3)

        let pinned = try #require(comments.first { $0.id == "pinned1" })
        #expect(pinned.isPinned)
        #expect(pinned.isHearted)
        #expect(pinned.isCreator)
        #expect(pinned.isOwn)

        let surface = try #require(comments.first { $0.id == "surface1" })
        #expect(!surface.isPinned)
        #expect(surface.isHearted)
        #expect(!surface.isCreator)
        #expect(!surface.isOwn)

        let plain = try #require(comments.first { $0.id == "plain" })
        #expect(!plain.isPinned)
        #expect(!plain.isHearted)
        #expect(!plain.isCreator)
        #expect(!plain.isOwn)
    }

    @Test("legacy commentRenderer flags parse and default to false when omitted")
    func legacyFlagsParsing() async throws {
        let json: [String: Any] = [
            "onResponseReceivedEndpoints": [
                [
                    "reloadContinuationItemsCommand": [
                        "continuationItems": [
                            [
                                "commentRenderer": [
                                    "commentId": "legacy1",
                                    "authorText": ["simpleText": "Owner"],
                                    "contentText": ["simpleText": "Pinned by creator"],
                                    "voteCount": ["simpleText": "7"],
                                    "publishedTimeText": ["simpleText": "1 day ago"],
                                    "isPinned": true,
                                    "isHearted": true,
                                    "authorIsChannelOwner": true,
                                    "isCurrentUser": true,
                                ]
                            ],
                            [
                                "commentRenderer": [
                                    "commentId": "legacy2",
                                    "authorText": ["simpleText": "Viewer"],
                                    "contentText": ["simpleText": "Pinned text only"],
                                    "pinnedText": ["simpleText": "Pinned by owner"],
                                ]
                            ],
                            [
                                "commentRenderer": [
                                    "commentId": "legacy3",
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
        #expect(comments.count == 3)

        let legacy1 = try #require(comments.first { $0.id == "legacy1" })
        #expect(legacy1.isPinned)
        #expect(legacy1.isHearted)
        #expect(legacy1.isCreator)
        #expect(legacy1.isOwn)

        let legacy2 = try #require(comments.first { $0.id == "legacy2" })
        #expect(legacy2.isPinned)
        #expect(!legacy2.isHearted)
        #expect(!legacy2.isCreator)
        #expect(!legacy2.isOwn)

        let legacy3 = try #require(comments.first { $0.id == "legacy3" })
        #expect(!legacy3.isPinned)
        #expect(!legacy3.isHearted)
        #expect(!legacy3.isCreator)
        #expect(!legacy3.isOwn)
    }
}

// MARK: - CommentsController error/retry states

@Suite("CommentsController error and retry states")
@MainActor
struct CommentsControllerParityTests {

    private func makeComment(_ id: String) -> SmartTubeIOSCore.Comment {
        SmartTubeIOSCore.Comment(
            id: id,
            author: "Author",
            authorAvatarURL: nil,
            text: "Comment \(id)",
            likeCount: "1",
            publishedTime: "now",
            isLiked: false
        )
    }

    @Test("initial failure shows retry; pagination failure preserves comments and token")
    func errorRetryAndPaginationPreservation() async throws {
        let mock = MockInnerTubeAPI()
        let controller = CommentsController(api: mock)

        mock.fetchCommentsHandler = { _, _ in throw CommentTestFailure() }
        controller.load(videoId: "v1")
        await waitForCommentsCondition { !controller.isLoading && controller.loadFailed }
        #expect(controller.loadFailed)
        #expect(controller.comments.isEmpty)
        #expect(controller.nextPageToken == nil)

        let firstComment = makeComment("c1")
        let firstPage = CommentsPage(comments: [firstComment], nextPageToken: "next-token")
        mock.fetchCommentsHandler = { videoId, _ in
            #expect(videoId == "v1")
            return firstPage
        }
        controller.retryLoad(videoId: "v1")
        await waitForCommentsCondition { !controller.isLoading && controller.comments.count == 1 }
        #expect(!controller.loadFailed)
        #expect(controller.comments.map(\.id) == ["c1"])
        #expect(controller.nextPageToken == "next-token")

        mock.fetchMoreCommentsHandler = { _ in throw CommentTestFailure() }
        controller.loadMore(videoId: "v1")
        await waitForCommentsCondition { !controller.isLoadingMore && controller.loadMoreFailed }
        #expect(controller.loadMoreFailed)
        #expect(controller.comments.map(\.id) == ["c1"])
        #expect(controller.nextPageToken == "next-token")

        let secondPage = CommentsPage(comments: [makeComment("c2")], nextPageToken: nil)
        mock.fetchMoreCommentsHandler = { token in
            #expect(token == "next-token")
            return secondPage
        }
        controller.retryLoad(videoId: "v1")
        await waitForCommentsCondition { !controller.isLoadingMore && controller.comments.count == 2 }
        #expect(!controller.loadMoreFailed)
        #expect(controller.comments.map(\.id) == ["c1", "c2"])
        #expect(controller.nextPageToken == nil)
    }
}
