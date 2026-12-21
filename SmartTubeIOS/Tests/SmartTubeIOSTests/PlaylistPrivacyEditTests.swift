import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - PlaylistPrivacyEditTests
//
// Request-shape tests for the W18 playlist privacy edit. The asserted shape
// is the one proven by public source evidence:
// - ytmusicapi `PlaylistsMixin.edit_playlist` sends `browse/edit_playlist`
//   with `{"action": "ACTION_SET_PLAYLIST_PRIVACY", "playlistPrivacy": …}`
//   (ytmusicapi/mixins/playlists.py);
// - limusic `playlist_edit_details` sends the same action/field
//   (crates/innertube/src/endpoints.rs);
// - youtui `EditPlaylistQuery` sends the same body to `browse/edit_playlist`
//   (ytmapi-rs/src/query/playlist/edit.rs).
//
// The read shape is the edit header's `privacy` field
// (`musicPlaylistEditHeaderRenderer.privacy`, also read by ytmusicapi
// `get_playlist`; `playlistHeaderRenderer.privacy`, read by YouTube.js
// `PlaylistHeader`).
//
// Interception follows the BodyCapturingURLProtocol pattern: the suite is
// serialized because capture state is static.

private final class PlaylistPrivacyCaptureURLProtocol: URLProtocol, @unchecked Sendable {

    nonisolated(unsafe) static var capturedBody: Data?
    nonisolated(unsafe) static var capturedURL: URL?
    nonisolated(unsafe) static var stubStatusCode = 200
    nonisolated(unsafe) static var stubBody = Data("{}".utf8)

    static func reset(statusCode: Int = 200, body: Data = Data("{}".utf8)) {
        capturedBody = nil
        capturedURL = nil
        stubStatusCode = statusCode
        stubBody = body
    }

    override static func canInit(with request: URLRequest) -> Bool {
        request.httpMethod == "POST"
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if PlaylistPrivacyCaptureURLProtocol.capturedBody == nil {
            PlaylistPrivacyCaptureURLProtocol.capturedURL = request.url
            if let stream = request.httpBodyStream {
                stream.open()
                var body = Data()
                let bufferSize = 4096
                let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
                defer {
                    buffer.deallocate()
                    stream.close()
                }
                while true {
                    let count = stream.read(buffer, maxLength: bufferSize)
                    if count <= 0 { break }
                    body.append(buffer, count: count)
                }
                PlaylistPrivacyCaptureURLProtocol.capturedBody = body
            } else if let bodyData = request.httpBody {
                PlaylistPrivacyCaptureURLProtocol.capturedBody = bodyData
            }
        }

        guard let url = request.url,
            let response = HTTPURLResponse(
                url: url,
                statusCode: PlaylistPrivacyCaptureURLProtocol.stubStatusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: PlaylistPrivacyCaptureURLProtocol.stubBody)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("Playlist privacy edit — request shape", .serialized)
struct PlaylistPrivacyEditTests {

    private func makeTestAPI() -> InnerTubeAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PlaylistPrivacyCaptureURLProtocol.self]
        let session = URLSession(configuration: config)
        return InnerTubeAPI(authToken: "fake-tv-oauth-token", session: session)
    }

    private func capturedJSON() throws -> [String: Any] {
        let bodyData = try #require(
            PlaylistPrivacyCaptureURLProtocol.capturedBody,
            "URLProtocol should have captured the POST body")
        return try #require(
            try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
            "Request body must be valid JSON")
    }

    @Test("sends ACTION_SET_PLAYLIST_PRIVACY + playlistPrivacy to browse/edit_playlist")
    func sendsPrivacyAction() async throws {
        PlaylistPrivacyCaptureURLProtocol.reset()
        let api = makeTestAPI()

        try await api.setPlaylistPrivacy(playlistId: "PLprivacy01", privacy: .unlisted)

        #expect(PlaylistPrivacyCaptureURLProtocol.capturedURL?.path.hasSuffix("browse/edit_playlist") == true)
        let json = try capturedJSON()
        #expect(json["playlistId"] as? String == "PLprivacy01")

        let actions = try #require(json["actions"] as? [[String: Any]])
        #expect(actions.count == 1)
        #expect(actions.first?["action"] as? String == "ACTION_SET_PLAYLIST_PRIVACY")
        #expect(actions.first?["playlistPrivacy"] as? String == "UNLISTED")

        let clientDict = (json["context"] as? [String: Any])?["client"] as? [String: Any]
        #expect(clientDict?["clientName"] as? String == "TVHTML5")
    }

    @Test("every privacy case is sent verbatim as its YouTube raw value")
    func allPrivacyValues() async throws {
        for option in PlaylistPrivacy.allCases {
            PlaylistPrivacyCaptureURLProtocol.reset()
            try await makeTestAPI().setPlaylistPrivacy(playlistId: "PLprivacyAll", privacy: option)

            let json = try capturedJSON()
            let actions = try #require(json["actions"] as? [[String: Any]])
            #expect(actions.first?["playlistPrivacy"] as? String == option.rawValue)
        }
        #expect(PlaylistPrivacy.allCases.map(\.rawValue) == ["PUBLIC", "UNLISTED", "PRIVATE"])
    }

    @Test("non-2xx response surfaces an error so the UI can roll back")
    func httpFailureThrows() async {
        PlaylistPrivacyCaptureURLProtocol.reset(statusCode: 500)
        let api = makeTestAPI()

        await #expect(throws: (any Error).self) {
            try await api.setPlaylistPrivacy(playlistId: "PLprivacy02", privacy: .privateAccess)
        }
    }

    @Test("fetch browses VL<id> and reads the edit header privacy")
    func fetchPrivacyReadsHeader() async throws {
        PlaylistPrivacyCaptureURLProtocol.reset(
            body: Data(
                #"{"header":{"musicPlaylistEditHeaderRenderer":{"privacy":"PRIVATE"}}}"#.utf8))
        let api = makeTestAPI()

        let privacy = try await api.fetchPlaylistPrivacy(playlistId: "PLprivacy03")

        #expect(privacy == .privateAccess)
        let json = try capturedJSON()
        #expect(json["browseId"] as? String == "VLPLprivacy03")
    }

    @Test("fetch does not double-prefix an already-prefixed playlist id")
    func fetchKeepsExistingVL() async throws {
        PlaylistPrivacyCaptureURLProtocol.reset()
        _ = try await makeTestAPI().fetchPlaylistPrivacy(playlistId: "VLPLprivacy04")

        let json = try capturedJSON()
        #expect(json["browseId"] as? String == "VLPLprivacy04")
    }

    @Test("privacy parser accepts the known headers and ignores unrelated privacy fields")
    func privacyParserShapes() async {
        let api = InnerTubeAPI()

        #expect(
            await api.parsePlaylistPrivacyForTesting([
                "contents": [
                    "header": ["musicPlaylistEditHeaderRenderer": ["privacy": "UNLISTED"]]
                ]
            ]) == .unlisted)

        #expect(
            await api.parsePlaylistPrivacyForTesting([
                "header": ["playlistHeaderRenderer": ["privacy": "PRIVATE"]]
            ]) == .privateAccess)

        // Lowercase vocabulary is normalized.
        #expect(
            await api.parsePlaylistPrivacyForTesting([
                "header": ["playlistHeaderRenderer": ["privacy": "public"]]
            ]) == .publicAccess)

        // A privacy-named field outside the playlist headers is not visibility.
        #expect(
            await api.parsePlaylistPrivacyForTesting([
                "accountSettings": ["privacy": "PRIVATE"]
            ]) == nil)

        // Malformed values and absent headers are nil, never a guess.
        #expect(
            await api.parsePlaylistPrivacyForTesting([
                "header": ["playlistHeaderRenderer": ["privacy": 42]]
            ]) == nil)
        #expect(await api.parsePlaylistPrivacyForTesting([:]) == nil)
    }
}
