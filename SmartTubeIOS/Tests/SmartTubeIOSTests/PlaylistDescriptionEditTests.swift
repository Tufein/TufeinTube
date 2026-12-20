import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - PlaylistDescriptionEditTests
//
// Request-shape tests for `setPlaylistDescription` (W10 playlist-edit).
// The asserted shape is the one proven by public source evidence:
// YouTube.js `PlaylistManager.setDescription` (LuanRT/YouTube.js, PR #498,
// commit 86fb33e) sends `browse/edit_playlist` with a single
// `ACTION_SET_PLAYLIST_DESCRIPTION` action carrying `playlistDescription` —
// the same endpoint family already used by rename/move playlist edits.
//
// Interception follows the BodyCapturingURLProtocol pattern: the suite is
// serialized because capture state is static.
//
// V3 re-verification (2026-12-20): playlist privacy-after-create and cover
// edit remain blocked — YouTube.js `PlaylistManager` has no privacy action
// (privacy only on create; the Music edit-header privacy dropdown carries
// server-provided `onSelectCommand` endpoints) and no set-thumbnail
// endpoint exists in any checked public source. Precise unblock captures
// are specified in `InnerTubeAPI+Playlists.swift` (Playlist editing MARK);
// there is intentionally no privacy/cover request test here yet.

private final class PlaylistEditCaptureURLProtocol: URLProtocol, @unchecked Sendable {

    nonisolated(unsafe) static var capturedBody: Data?
    nonisolated(unsafe) static var capturedURL: URL?
    nonisolated(unsafe) static var stubStatusCode = 200

    static func reset(statusCode: Int = 200) {
        capturedBody = nil
        capturedURL = nil
        stubStatusCode = statusCode
    }

    override static func canInit(with request: URLRequest) -> Bool {
        request.httpMethod == "POST"
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if PlaylistEditCaptureURLProtocol.capturedBody == nil {
            PlaylistEditCaptureURLProtocol.capturedURL = request.url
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
                PlaylistEditCaptureURLProtocol.capturedBody = body
            } else if let bodyData = request.httpBody {
                PlaylistEditCaptureURLProtocol.capturedBody = bodyData
            }
        }

        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: PlaylistEditCaptureURLProtocol.stubStatusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("Playlist description edit — request shape", .serialized)
struct PlaylistDescriptionEditTests {

    private func makeTestAPI() -> InnerTubeAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PlaylistEditCaptureURLProtocol.self]
        let session = URLSession(configuration: config)
        return InnerTubeAPI(authToken: "fake-tv-oauth-token", session: session)
    }

    private func capturedJSON() throws -> [String: Any] {
        let bodyData = try #require(
            PlaylistEditCaptureURLProtocol.capturedBody,
            "URLProtocol should have captured the POST body")
        return try #require(
            try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
            "Request body must be valid JSON")
    }

    @Test("sends ACTION_SET_PLAYLIST_DESCRIPTION to browse/edit_playlist with trimmed text")
    func sendsDescriptionAction() async throws {
        PlaylistEditCaptureURLProtocol.reset()
        let api = makeTestAPI()

        try await api.setPlaylistDescription(
            playlistId: "PLeditharness01", description: "  My new description\n")

        #expect(PlaylistEditCaptureURLProtocol.capturedURL?.path.hasSuffix("browse/edit_playlist") == true)
        let json = try capturedJSON()
        #expect(json["playlistId"] as? String == "PLeditharness01")

        let actions = try #require(json["actions"] as? [[String: Any]])
        #expect(actions.count == 1)
        #expect(actions.first?["action"] as? String == "ACTION_SET_PLAYLIST_DESCRIPTION")
        #expect(actions.first?["playlistDescription"] as? String == "My new description")

        let clientDict = (json["context"] as? [String: Any])?["client"] as? [String: Any]
        #expect(clientDict?["clientName"] as? String == "TVHTML5")
    }

    @Test("whitespace-only description clears to an empty playlistDescription")
    func emptyDescriptionClears() async throws {
        PlaylistEditCaptureURLProtocol.reset()
        let api = makeTestAPI()

        try await api.setPlaylistDescription(playlistId: "PLeditharness02", description: "   \n ")

        let json = try capturedJSON()
        let actions = try #require(json["actions"] as? [[String: Any]])
        #expect(actions.first?["action"] as? String == "ACTION_SET_PLAYLIST_DESCRIPTION")
        #expect(actions.first?["playlistDescription"] as? String == "")
    }

    @Test("non-2xx response surfaces an error so the caller can roll back")
    func httpFailureThrows() async {
        PlaylistEditCaptureURLProtocol.reset(statusCode: 500)
        let api = makeTestAPI()

        await #expect(throws: (any Error).self) {
            try await api.setPlaylistDescription(playlistId: "PLeditharness03", description: "Nope")
        }
    }
}
