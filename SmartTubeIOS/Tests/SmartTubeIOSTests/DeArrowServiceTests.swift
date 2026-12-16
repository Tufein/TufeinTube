import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - DeArrowServiceTests (VX-04)

private final class DeArrowStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responses: [String: (statusCode: Int, body: Data)] = [:]

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let requestURL = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let url = requestURL.absoluteString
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
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DeArrowStubURLProtocol.self]
        return DeArrowService(
            session: URLSession(configuration: config), healthReporter: healthReporter)
    }

    @Test("fetchBranding parses positive-vote title and thumbnail timestamp")
    func parsesBranding() async throws {
        let json: [String: Any] = [
            "titles": [
                ["title": "Downvoted", "votes": -2],
                ["title": "Honest Title", "votes": 4],
            ],
            "thumbnails": [
                ["timestamp": 12.5, "votes": 3]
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
