import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - DeArrowServiceTests (VX-04)

private final class DeArrowStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responses: [String: (statusCode: Int, body: Data)] = [:]
    nonisolated(unsafe) static var capturedURLs: [String] = []

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let requestURL = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let url = requestURL.absoluteString
        Self.capturedURLs.append(url)
        let match = Self.responses.filter { url.contains($0.key) }.max(by: { $0.key.count < $1.key.count })
        let (status, body) = match.map { ($0.value.statusCode, $0.value.body) } ?? (200, Data("{}".utf8))
        guard
            let response = HTTPURLResponse(
                url: requestURL, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("DeArrowService", .serialized)
struct DeArrowServiceTests {

    private func makeService(healthReporter: ServiceHealthReporter = .noop) -> DeArrowService {
        DeArrowStubURLProtocol.capturedURLs = []
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DeArrowStubURLProtocol.self]
        return DeArrowService(
            session: URLSession(configuration: config), healthReporter: healthReporter)
    }

    @Test("fetchBranding parses positive-vote title and thumbnail timestamp from map entry")
    func parsesBranding() async throws {
        // Hash-prefix endpoint shape (W13): map videoId -> branding for all
        // videos sharing the prefix. Only our videoId's entry counts.
        let json: [String: Any] = [
            "vid": [
                "titles": [
                    ["title": "Downvoted", "votes": -2],
                    ["title": "Honest Title", "votes": 4],
                ],
                "thumbnails": [
                    ["timestamp": 12.5, "votes": 3]
                ],
            ],
            "otherVideoSamePrefix": [
                "titles": [["title": "Wrong Video", "votes": 99]],
                "thumbnails": [["timestamp": 99.0, "votes": 99]],
            ],
        ]
        DeArrowStubURLProtocol.responses = [
            "branding": (200, try JSONSerialization.data(withJSONObject: json))
        ]
        let service = makeService()
        let info = try await service.fetchBranding(videoId: "vid")
        #expect(info.title == "Honest Title")
        #expect(info.thumbnailTimestamp == 12.5)
    }

    @Test("map without our videoId returns empty branding and does not throw")
    func mapWithoutEntryReturnsEmpty() async throws {
        let recorder = TestServiceHealthRecorder()
        let json: [String: Any] = [
            "someoneElse": [
                "titles": [["title": "Not Ours", "votes": 5]],
                "thumbnails": [["timestamp": 3.0, "votes": 5]],
            ]
        ]
        DeArrowStubURLProtocol.responses = [
            "branding": (200, try JSONSerialization.data(withJSONObject: json))
        ]
        let service = makeService(healthReporter: recorder.reporter)
        let info = try await service.fetchBranding(videoId: "vid")
        #expect(info.isEmpty)
        #expect(info.title == nil)
        #expect(info.thumbnailTimestamp == nil)
        #expect(recorder.lastSuccess?.itemCount == 0)
        #expect(recorder.failures.isEmpty)
    }

    @Test("legacy direct-object response is still accepted (defensive back-compat)")
    func legacyDirectObjectStillParses() async throws {
        let json: [String: Any] = [
            "titles": [["title": "Legacy Title", "votes": 1]],
            "thumbnails": [["timestamp": 7.5, "votes": 1]],
        ]
        DeArrowStubURLProtocol.responses = [
            "branding": (200, try JSONSerialization.data(withJSONObject: json))
        ]
        let service = makeService()
        let info = try await service.fetchBranding(videoId: "vid")
        #expect(info.title == "Legacy Title")
        #expect(info.thumbnailTimestamp == 7.5)
    }

    @Test("fetchBranding treats HTTP 404 as no branding (empty success, no failure)")
    func http404ReturnsEmpty() async throws {
        let recorder = TestServiceHealthRecorder()
        DeArrowStubURLProtocol.responses = ["branding": (404, Data("Not Found".utf8))]
        let service = makeService(healthReporter: recorder.reporter)
        let info = try await service.fetchBranding(videoId: "vid")
        #expect(info.isEmpty)
        #expect(recorder.lastSuccess?.itemCount == 0)
        #expect(recorder.failures.isEmpty)
    }

    @Test("hashPrefix is the first 4 hex chars of SHA256(videoId)")
    func hashPrefixVector() {
        // SHA256("dQw4w9WgXcQ") =
        // 5f6b0b4e201f2a7e66927abb5cadeec81624dcc8efe6644b78aa182213f653a2
        #expect(DeArrowService.hashPrefix(for: "dQw4w9WgXcQ") == "5f6b")
        // SHA256("vid") = 1ff838dc6ca9680d88455341118157d59a055fe6d0e3870f9c002847bebe4663
        #expect(DeArrowService.hashPrefix(for: "vid") == "1ff8")
    }

    @Test("fetchBranding requests /api/branding/<4hex prefix>, not the full videoId")
    func requestsHashPrefixPath() async throws {
        DeArrowStubURLProtocol.responses = ["branding": (200, Data("{}".utf8))]
        let service = makeService()
        _ = try await service.fetchBranding(videoId: "dQw4w9WgXcQ")
        let captured = DeArrowStubURLProtocol.capturedURLs.last ?? ""
        #expect(captured.contains("/api/branding/5f6b"))
        #expect(!captured.contains("dQw4w9WgXcQ"))
        #expect(!captured.contains("videoID="))
    }

    @Test("successful empty response returns empty branding and does not throw")
    func emptySuccess() async throws {
        DeArrowStubURLProtocol.responses = ["branding": (200, Data("{}".utf8))]
        let service = makeService()
        let info = try await service.fetchBranding(videoId: "none")
        #expect(info.isEmpty)
        #expect(info.title == nil)
        #expect(info.thumbnailTimestamp == nil)
    }

    @Test("HTTP failure throws ServiceFetchError instead of returning empty branding")
    func httpFailureThrows() async {
        DeArrowStubURLProtocol.responses = ["branding": (500, Data("{}".utf8))]
        let service = makeService()
        do {
            _ = try await service.fetchBranding(videoId: "bad")
            Issue.record("Expected fetchBranding to throw on HTTP 500")
        } catch let error as ServiceFetchError {
            #expect(error == .httpStatus(500))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("malformed JSON throws decoding error")
    func malformedJSONThrows() async {
        DeArrowStubURLProtocol.responses = ["branding": (200, Data("not-json".utf8))]
        let service = makeService()
        do {
            _ = try await service.fetchBranding(videoId: "bad")
            Issue.record("Expected fetchBranding to throw on malformed JSON")
        } catch let error as ServiceFetchError {
            if case .decoding = error {
                // expected
            } else {
                Issue.record("Unexpected error \(error)")
            }
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("fetchBranding records success/failure to its health reporter")
    func healthReporting() async {
        let recorder = TestServiceHealthRecorder()
        DeArrowStubURLProtocol.responses = [
            "branding": (200, Data("{\"titles\":[{\"title\":\"T\",\"votes\":1}]}".utf8))
        ]
        _ = try? await makeService(healthReporter: recorder.reporter).fetchBranding(videoId: "vid")
        #expect(recorder.attempts.count == 1)
        #expect(recorder.attempts.first?.kind == .deArrow)
        #expect(recorder.lastSuccess?.itemCount == 1)
        #expect(recorder.lastSuccess?.videoId == "vid")

        DeArrowStubURLProtocol.responses = ["branding": (502, Data("{}".utf8))]
        _ = try? await makeService(healthReporter: recorder.reporter).fetchBranding(videoId: "vid2")
        #expect(recorder.attempts.count == 2)
        #expect(recorder.lastFailure?.error?.contains("502") == true)
        #expect(recorder.lastFailure?.videoId == "vid2")
    }
}
