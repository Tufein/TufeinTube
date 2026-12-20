import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - SponsorBlockServiceTests (#67)
//
// Covers the two pieces #67 needed: fetchSegments parsing the API's own segment
// "UUID" (previously discarded — SponsorSegment.id was always a fresh local UUID(),
// never usable to vote on a segment), and reportIncorrect building the correct
// voteOnSponsorTime request.

private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responses: [String: (statusCode: Int, body: Data)] = [:]
    nonisolated(unsafe) static var capturedURLs: [String: URL] = [:]
    nonisolated(unsafe) static var capturedMethods: [String: String] = [:]

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url?.absoluteString ?? ""
        for key in Self.responses.keys where url.contains(key) {
            Self.capturedURLs[key] = request.url
            Self.capturedMethods[key] = request.httpMethod
        }
        let match = Self.responses.filter { url.contains($0.key) }.max(by: { $0.key.count < $1.key.count })
        let (statusCode, body) = match.map { ($0.value.statusCode, $0.value.body) } ?? (200, Data("{}".utf8))
        let httpResponse = HTTPURLResponse(
            url: request.url!, statusCode: statusCode, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("SponsorBlockService (#67)", .serialized)
struct SponsorBlockServiceTests {

    private func makeService(healthReporter: ServiceHealthReporter = .noop) -> SponsorBlockService {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        return SponsorBlockService(session: session, healthReporter: healthReporter)
    }

    @Test("fetchSegments parses the API's own segment UUID into apiUUID")
    func fetchSegmentsParsesApiUUID() async throws {
        let responseJSON: [[String: Any]] = [
            ["segment": [10.0, 30.0], "category": "sponsor", "UUID": "abc123def456"]
        ]
        let body = try! JSONSerialization.data(withJSONObject: responseJSON)
        StubURLProtocol.responses = ["skipSegments": (200, body)]
        let service = makeService()

        let segments = try await service.fetchSegments(videoId: "testvid", categories: [.sponsor])

        #expect(segments.count == 1)
        #expect(segments.first?.apiUUID == "abc123def456")
        #expect(segments.first?.start == 10.0)
        #expect(segments.first?.end == 30.0)
    }

    @Test("fetchSegments leaves apiUUID nil when the API response omits it")
    func fetchSegmentsHandlesMissingUUID() async throws {
        let responseJSON: [[String: Any]] = [
            ["segment": [10.0, 30.0], "category": "sponsor"]
        ]
        let body = try! JSONSerialization.data(withJSONObject: responseJSON)
        StubURLProtocol.responses = ["skipSegments": (200, body)]
        let service = makeService()

        let segments = try await service.fetchSegments(videoId: "testvid", categories: [.sponsor])

        #expect(segments.count == 1)
        #expect(segments.first?.apiUUID == nil)
    }

    @Test("fetchSegments returns an empty array for a successful empty response")
    func fetchSegmentsEmptySuccess() async throws {
        StubURLProtocol.responses = ["skipSegments": (200, Data("[]".utf8))]
        let service = makeService()

        let segments = try await service.fetchSegments(videoId: "emptyvid", categories: [.sponsor])
        #expect(segments.isEmpty)
    }

    @Test("fetchSegments treats HTTP 404 as no segments (empty success, no failure)")
    func fetchSegments404ReturnsEmpty() async throws {
        let recorder = TestServiceHealthRecorder()
        // Live-verified W13 shape: plain-text "Not Found", not JSON.
        StubURLProtocol.responses = ["skipSegments": (404, Data("Not Found".utf8))]
        let service = makeService(healthReporter: recorder.reporter)

        let segments = try await service.fetchSegments(videoId: "nosegments", categories: [.sponsor])

        #expect(segments.isEmpty)
        #expect(recorder.lastSuccess?.itemCount == 0)
        #expect(recorder.lastSuccess?.videoId == "nosegments")
        #expect(recorder.failures.isEmpty)
    }

    @Test("fetchSegments throws on HTTP error instead of returning empty")
    func fetchSegmentsHTTPErrorThrows() async {
        StubURLProtocol.responses = ["skipSegments": (500, Data("{}".utf8))]
        let service = makeService()

        await #expect(throws: ServiceFetchError.self) {
            _ = try await service.fetchSegments(videoId: "testvid", categories: [.sponsor])
        }
    }

    @Test("fetchSegments throws on malformed JSON")
    func fetchSegmentsMalformedJSONThrows() async {
        StubURLProtocol.responses = ["skipSegments": (200, Data("not-json".utf8))]
        let service = makeService()

        await #expect(throws: ServiceFetchError.self) {
            _ = try await service.fetchSegments(videoId: "testvid", categories: [.sponsor])
        }
    }

    @Test("fetchSegments reports health success and failure to its reporter")
    func fetchSegmentsHealthReporting() async {
        let recorder = TestServiceHealthRecorder()
        let responseJSON: [[String: Any]] = [
            ["segment": [10.0, 30.0], "category": "sponsor", "UUID": "abc"]
        ]
        StubURLProtocol.responses = [
            "skipSegments": (200, try! JSONSerialization.data(withJSONObject: responseJSON))
        ]
        _ = try? await makeService(healthReporter: recorder.reporter).fetchSegments(
            videoId: "vid", categories: [.sponsor])
        #expect(recorder.attempts.count == 1)
        #expect(recorder.attempts.first?.kind == .sponsorBlock)
        #expect(recorder.lastSuccess?.itemCount == 1)
        #expect(recorder.lastSuccess?.videoId == "vid")

        StubURLProtocol.responses = ["skipSegments": (503, Data("{}".utf8))]
        _ = try? await makeService(healthReporter: recorder.reporter).fetchSegments(
            videoId: "vid2", categories: [.sponsor])
        #expect(recorder.attempts.count == 2)
        #expect(recorder.lastFailure?.error?.contains("503") == true)
        #expect(recorder.lastFailure?.videoId == "vid2")
    }

    // MARK: - Hashed-prefix fetch (V4-sb-privacy-hash)
    //
    // Stub keys: "skipSegments/" only matches the hashed path
    // (`/api/skipSegments/<prefix>?…`), "skipSegments?" only matches the
    // legacy full-ID query (`/api/skipSegments?videoID=…`).

    @Test("hashPrefix is the first 4 hex chars of SHA256(videoId) (shared with DeArrow)")
    func hashPrefixVectors() {
        // SHA256("aqz-KE-bpKQ") =
        // 671ea8bb4c6f748f150666c7f52780cd1e96980ab678aa8bda1f875de9031f9d
        #expect(DeArrowService.hashPrefix(for: "aqz-KE-bpKQ") == "671e")
        #expect(DeArrowService.hashPrefix(for: "dQw4w9WgXcQ") == "5f6b")
        #expect(DeArrowService.hashPrefix(for: "vid") == "1ff8")
    }

    @Test("fetchSegments requests /api/skipSegments/<4hex prefix>, not the full videoId")
    func fetchSegmentsRequestsHashPrefixPath() async throws {
        StubURLProtocol.responses = ["skipSegments/": (200, Data("[]".utf8))]
        StubURLProtocol.capturedURLs = [:]
        let service = makeService()

        _ = try await service.fetchSegments(videoId: "aqz-KE-bpKQ", categories: [.outro])

        let captured = StubURLProtocol.capturedURLs["skipSegments/"]?.absoluteString ?? ""
        #expect(captured.contains("/api/skipSegments/671e"))
        #expect(!captured.contains("aqz-KE-bpKQ"))
        #expect(!captured.contains("videoID="))
        #expect(StubURLProtocol.capturedURLs["skipSegments?"] == nil)
    }

    @Test("fetchSegments selects our entry from the hashed entry array")
    func fetchSegmentsHashedEntryArraySelectsOurs() async throws {
        // Live-verified hashed shape: array of {videoID, segments} entries
        // for every video sharing the prefix; only ours counts.
        let json: [[String: Any]] = [
            [
                "videoID": "someoneElse",
                "segments": [["segment": [0.0, 5.0], "category": "sponsor", "UUID": "other-uuid"]],
            ],
            [
                "videoID": "aqz-KE-bpKQ",
                "segments": [["segment": [494.0, 618.0], "category": "outro", "UUID": "f6703b03"]],
            ],
        ]
        StubURLProtocol.responses = [
            "skipSegments/": (200, try JSONSerialization.data(withJSONObject: json))
        ]
        let service = makeService()

        let segments = try await service.fetchSegments(videoId: "aqz-KE-bpKQ", categories: [.outro])

        #expect(segments.count == 1)
        #expect(segments.first?.category == .outro)
        #expect(segments.first?.apiUUID == "f6703b03")
        #expect(segments.first?.start == 494.0)
        #expect(segments.first?.end == 618.0)
    }

    @Test("hashed entry array without our videoId returns empty success (no fallback)")
    func fetchSegmentsHashedAbsentEntryReturnsEmpty() async throws {
        let recorder = TestServiceHealthRecorder()
        let json: [[String: Any]] = [
            [
                "videoID": "someoneElse",
                "segments": [["segment": [0.0, 5.0], "category": "sponsor", "UUID": "other-uuid"]],
            ]
        ]
        StubURLProtocol.responses = [
            "skipSegments/": (200, try JSONSerialization.data(withJSONObject: json))
        ]
        StubURLProtocol.capturedURLs = [:]
        let service = makeService(healthReporter: recorder.reporter)

        let segments = try await service.fetchSegments(videoId: "aqz-KE-bpKQ", categories: [.outro])

        #expect(segments.isEmpty)
        #expect(recorder.lastSuccess?.itemCount == 0)
        #expect(recorder.failures.isEmpty)
        #expect(StubURLProtocol.capturedURLs["skipSegments?"] == nil)
    }

    @Test("hashed HTTP 404 returns empty success without fallback (W13 semantics)")
    func fetchSegmentsHashed404ReturnsEmpty() async throws {
        let recorder = TestServiceHealthRecorder()
        // Live-verified hashed 404 body: JSON `[]` (full-ID route sends text).
        StubURLProtocol.responses = ["skipSegments/": (404, Data("[]".utf8))]
        StubURLProtocol.capturedURLs = [:]
        let service = makeService(healthReporter: recorder.reporter)

        let segments = try await service.fetchSegments(videoId: "aqz-KE-bpKQ", categories: [.outro])

        #expect(segments.isEmpty)
        #expect(recorder.lastSuccess?.itemCount == 0)
        #expect(recorder.failures.isEmpty)
        #expect(StubURLProtocol.capturedURLs["skipSegments?"] == nil)
    }

    @Test("hashed HTTP 400 falls back once to the full-ID query")
    func fetchSegmentsHashed400FallsBack() async throws {
        let recorder = TestServiceHealthRecorder()
        let flat: [[String: Any]] = [
            ["segment": [10.0, 30.0], "category": "sponsor", "UUID": "abc123def456"]
        ]
        StubURLProtocol.responses = [
            "skipSegments/": (400, Data("Hash prefix does not match format requirements.".utf8)),
            "skipSegments?": (200, try JSONSerialization.data(withJSONObject: flat)),
        ]
        StubURLProtocol.capturedURLs = [:]
        let service = makeService(healthReporter: recorder.reporter)

        let segments = try await service.fetchSegments(videoId: "aqz-KE-bpKQ", categories: [.sponsor])

        #expect(segments.count == 1)
        #expect(segments.first?.apiUUID == "abc123def456")
        let fallbackURL = StubURLProtocol.capturedURLs["skipSegments?"]?.absoluteString ?? ""
        #expect(fallbackURL.contains("videoID=aqz-KE-bpKQ"))
        #expect(recorder.attempts.count == 1)
        #expect(recorder.lastSuccess?.itemCount == 1)
        #expect(recorder.failures.isEmpty)
    }

    @Test("malformed hashed JSON falls back to the full-ID query")
    func fetchSegmentsHashedMalformedJSONFallsBack() async throws {
        let flat: [[String: Any]] = [
            ["segment": [10.0, 30.0], "category": "sponsor", "UUID": "abc123def456"]
        ]
        StubURLProtocol.responses = [
            "skipSegments/": (200, Data("not-json".utf8)),
            "skipSegments?": (200, try JSONSerialization.data(withJSONObject: flat)),
        ]
        let service = makeService()

        let segments = try await service.fetchSegments(videoId: "aqz-KE-bpKQ", categories: [.sponsor])

        #expect(segments.count == 1)
        #expect(segments.first?.apiUUID == "abc123def456")
    }

    @Test("hashed 500 + fallback 503 surfaces the fallback error")
    func fetchSegmentsHashedFailureFallbackFailureThrows() async {
        StubURLProtocol.responses = [
            "skipSegments/": (500, Data("{}".utf8)),
            "skipSegments?": (503, Data("{}".utf8)),
        ]
        let service = makeService()

        do {
            _ = try await service.fetchSegments(videoId: "aqz-KE-bpKQ", categories: [.sponsor])
            Issue.record("Expected fetchSegments to throw on hashed+fallback HTTP failure")
        } catch let error as ServiceFetchError {
            #expect(error == .httpStatus(503))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("reportIncorrect sends a downvote (type=0) with the segment's UUID")
    func reportIncorrectSendsCorrectVote() async {
        StubURLProtocol.responses = ["voteOnSponsorTime": (200, Data("{}".utf8))]
        StubURLProtocol.capturedURLs = [:]
        StubURLProtocol.capturedMethods = [:]
        let service = makeService()

        let ok = await service.reportIncorrect(uuid: "abc123def456")

        #expect(ok)
        guard let url = StubURLProtocol.capturedURLs["voteOnSponsorTime"],
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else {
            Issue.record("No request captured for voteOnSponsorTime")
            return
        }
        let queryItems = comps.queryItems ?? []
        #expect(queryItems.contains { $0.name == "UUID" && $0.value == "abc123def456" })
        #expect(queryItems.contains { $0.name == "type" && $0.value == "0" })
        #expect(queryItems.contains { $0.name == "userID" })
        #expect(StubURLProtocol.capturedMethods["voteOnSponsorTime"] == "POST")
    }

    @Test("reportIncorrect returns false on an HTTP error")
    func reportIncorrectReturnsFalseOnError() async {
        StubURLProtocol.responses = ["voteOnSponsorTime": (500, Data("{}".utf8))]
        let service = makeService()

        let ok = await service.reportIncorrect(uuid: "abc123def456")

        #expect(!ok)
    }
}
