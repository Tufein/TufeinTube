import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - SponsorBlockSubmitSegmentTests (V3-sb-submit)
//
// Covers `SponsorBlockService.submitSegment` against the verified public
// contract (POST /api/skipSegments, JSON body — see SponsorBlockService's
// doc comment for sources) plus the pure
// `SponsorBlockSubmissionValidator` rules. All network traffic is stubbed
// at the URLProtocol seam: no live submissions, no live network.

private final class SubmitStubURLProtocol: URLProtocol, @unchecked Sendable {
    struct CapturedRequest: Sendable {
        let url: String
        let method: String
        let body: Data?
        let userAgentHeader: String?
        let contentTypeHeader: String?
    }

    nonisolated(unsafe) static var statusCode = 200
    nonisolated(unsafe) static var responseBody = Data("{}".utf8)
    nonisolated(unsafe) static var captured: [CapturedRequest] = []

    static func reset(statusCode: Int, body: Data) {
        self.statusCode = statusCode
        self.responseBody = body
        self.captured = []
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
            body = data.isEmpty ? nil : data
        }
        Self.captured.append(
            CapturedRequest(
                url: request.url?.absoluteString ?? "",
                method: request.httpMethod ?? "",
                body: body,
                userAgentHeader: request.value(forHTTPHeaderField: "User-Agent"),
                contentTypeHeader: request.value(forHTTPHeaderField: "Content-Type")))
        guard let url = request.url,
            let httpResponse = HTTPURLResponse(
                url: url, statusCode: Self.statusCode, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"])
        else {
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.responseBody)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("SponsorBlock submitSegment (V3)", .serialized)
struct SponsorBlockSubmitSegmentTests {

    private func makeService(healthReporter: ServiceHealthReporter = .noop) -> SponsorBlockService {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SubmitStubURLProtocol.self]
        let session = URLSession(configuration: config)
        return SponsorBlockService(session: session, healthReporter: healthReporter)
    }

    private func bodyJSON(_ request: SubmitStubURLProtocol.CapturedRequest) throws -> [String: Any] {
        let data = try #require(request.body)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: Request shape

    @Test("submitSegment POSTs the verified JSON contract to /api/skipSegments")
    func submitSendsVerifiedContract() async throws {
        let recorder = TestServiceHealthRecorder()
        SubmitStubURLProtocol.reset(
            statusCode: 200,
            body: Data(#"[{"UUID":"sub-uuid-1","category":"sponsor","segment":[10,20]}]"#.utf8))
        let service = makeService(healthReporter: recorder.reporter)

        let uuid = try await service.submitSegment(
            videoID: "dQw4w9WgXcQ", start: 10, end: 20, category: .sponsor, duration: 212)

        #expect(uuid == "sub-uuid-1")
        #expect(SubmitStubURLProtocol.captured.count == 1)
        let request = try #require(SubmitStubURLProtocol.captured.first)
        #expect(request.method == "POST")
        #expect(request.url == "https://sponsor.ajay.app/api/skipSegments")

        let body = try bodyJSON(request)
        #expect(body["videoID"] as? String == "dQw4w9WgXcQ")
        // Accountless identity: the locally persisted anonymous userID,
        // the same one reportIncorrect sends.
        #expect(body["userID"] as? String == SponsorBlockUserID.current)
        #expect((body["userID"] as? String)?.isEmpty == false)
        #expect(body["userAgent"] as? String == SponsorBlockService.submissionUserAgent)
        #expect((body["userAgent"] as? String)?.hasPrefix("TufeinTube/v") == true)
        #expect(body["service"] as? String == "YouTube")
        #expect((body["videoDuration"] as? NSNumber)?.doubleValue == 212)

        let segments = try #require(body["segments"] as? [[String: Any]])
        #expect(segments.count == 1)
        let segment = try #require(segments.first)
        let times = try #require(segment["segment"] as? [Any])
        #expect(times.count == 2)
        #expect((times[0] as? NSNumber)?.doubleValue == 10)
        #expect((times[1] as? NSNumber)?.doubleValue == 20)
        #expect(segment["category"] as? String == "sponsor")
        #expect(segment["actionType"] as? String == "skip")
        #expect((segment["description"] as? String)?.isEmpty == true)

        #expect(request.userAgentHeader == SponsorBlockService.submissionUserAgent)
        #expect(request.contentTypeHeader == "application/json")

        #expect(recorder.attempts.count == 1)
        #expect(recorder.lastSuccess?.itemCount == 1)
        #expect(recorder.lastSuccess?.videoId == "dQw4w9WgXcQ")
        #expect(recorder.failures.isEmpty)
    }

    @Test("submitSegment sends a poi point segment for poi_highlight")
    func submitPoiHighlight() async throws {
        SubmitStubURLProtocol.reset(
            statusCode: 200,
            body: Data(#"[{"UUID":"poi-uuid","category":"poi_highlight","segment":[30,30]}]"#.utf8))
        let service = makeService()

        let uuid = try await service.submitSegment(
            videoID: "somevideo00", start: 30, end: 30, category: .poiHighlight, duration: 212)

        #expect(uuid == "poi-uuid")
        let request = try #require(SubmitStubURLProtocol.captured.first)
        let body = try bodyJSON(request)
        let segments = try #require(body["segments"] as? [[String: Any]])
        let segment = try #require(segments.first)
        #expect(segment["category"] as? String == "poi_highlight")
        #expect(segment["actionType"] as? String == "poi")
        let times = try #require(segment["segment"] as? [Any])
        #expect((times[0] as? NSNumber)?.doubleValue == 30)
        #expect((times[1] as? NSNumber)?.doubleValue == 30)
    }

    @Test("submitSegment returns nil UUID (no throw) when a 2xx body carries none")
    func submitSuccessWithoutUUID() async throws {
        SubmitStubURLProtocol.reset(statusCode: 200, body: Data("{}".utf8))
        let service = makeService()

        let uuid = try await service.submitSegment(
            videoID: "somevideo00", start: 10, end: 20, category: .intro, duration: 212)

        #expect(uuid == nil)
        #expect(SubmitStubURLProtocol.captured.count == 1)
    }

    // MARK: Validation (pure)

    private typealias ValidationError = SponsorBlockSubmissionValidator.ValidationError

    @Test("validator accepts a well-formed ranged segment")
    func validatorAcceptsValid() {
        #expect(
            SponsorBlockSubmissionValidator.validate(
                start: 10, end: 20, category: .sponsor, duration: 212, minSegmentDuration: 0)
                == nil)
        #expect(
            SponsorBlockSubmissionValidator.validate(
                start: 10, end: 10.5, category: .intro, duration: 212, minSegmentDuration: 0)
                == nil)
    }

    @Test("validator rejects end not after start")
    func validatorRejectsOrdering() {
        #expect(
            SponsorBlockSubmissionValidator.validate(
                start: 20, end: 20, category: .sponsor, duration: 212, minSegmentDuration: 0)
                == ValidationError.endNotAfterStart)
        #expect(
            SponsorBlockSubmissionValidator.validate(
                start: 20, end: 10, category: .sponsor, duration: 212, minSegmentDuration: 0)
                == ValidationError.endNotAfterStart)
    }

    @Test("validator applies the setting minimum and the server's 1s sponsor floor")
    func validatorMinimums() {
        // Setting minimum wins when raised.
        #expect(
            SponsorBlockSubmissionValidator.validate(
                start: 10, end: 13, category: .intro, duration: 212, minSegmentDuration: 5)
                == ValidationError.segmentTooShort(minimum: 5))
        // Sponsor floor of 1s applies even with the setting at 0.
        #expect(
            SponsorBlockSubmissionValidator.validate(
                start: 10, end: 10.5, category: .sponsor, duration: 212, minSegmentDuration: 0)
                == ValidationError.segmentTooShort(minimum: 1))
        // Non-sponsor has no server floor.
        #expect(
            SponsorBlockSubmissionValidator.validate(
                start: 10, end: 10.5, category: .intro, duration: 212, minSegmentDuration: 0)
                == nil)
        #expect(
            SponsorBlockSubmissionValidator.effectiveMinimumDuration(
                category: .sponsor, minSegmentDuration: 0) == 1)
        #expect(
            SponsorBlockSubmissionValidator.effectiveMinimumDuration(
                category: .sponsor, minSegmentDuration: 5) == 5)
        #expect(
            SponsorBlockSubmissionValidator.effectiveMinimumDuration(
                category: .poiHighlight, minSegmentDuration: 5) == 0)
    }

    @Test("validator enforces duration bounds only when duration is known")
    func validatorBounds() {
        #expect(
            SponsorBlockSubmissionValidator.validate(
                start: 200, end: 300, category: .sponsor, duration: 212, minSegmentDuration: 0)
                == ValidationError.exceedsDuration)
        // Unknown/live duration (0): no client-side bounds check.
        #expect(
            SponsorBlockSubmissionValidator.validate(
                start: 200, end: 300, category: .sponsor, duration: 0, minSegmentDuration: 0)
                == nil)
        // End exactly at the duration is allowed.
        #expect(
            SponsorBlockSubmissionValidator.validate(
                start: 200, end: 212, category: .sponsor, duration: 212, minSegmentDuration: 0)
                == nil)
    }

    @Test("validator enforces poi point and minimum-start rules")
    func validatorPoi() {
        #expect(
            SponsorBlockSubmissionValidator.validate(
                start: 30, end: 31, category: .poiHighlight, duration: 212, minSegmentDuration: 0)
                == ValidationError.highlightNotPoint)
        #expect(
            SponsorBlockSubmissionValidator.validate(
                start: 1, end: 1, category: .poiHighlight, duration: 212, minSegmentDuration: 0)
                == ValidationError.highlightTooEarly(minimumStart: 2))
        #expect(
            SponsorBlockSubmissionValidator.validate(
                start: 30, end: 30, category: .poiHighlight, duration: 212, minSegmentDuration: 0)
                == nil)
        #expect(SponsorBlockSubmissionValidator.actionType(for: .poiHighlight) == "poi")
        #expect(SponsorBlockSubmissionValidator.actionType(for: .sponsor) == "skip")
    }

    @Test("validator rejects negative and non-finite times")
    func validatorInvalidTimes() {
        #expect(
            SponsorBlockSubmissionValidator.validate(
                start: -1, end: 10, category: .sponsor, duration: 212, minSegmentDuration: 0)
                == ValidationError.invalidTimes)
        #expect(
            SponsorBlockSubmissionValidator.validate(
                start: 10, end: .nan, category: .sponsor, duration: 212, minSegmentDuration: 0)
                == ValidationError.invalidTimes)
    }

    @Test("submitSegment rejects invalid input before any network call")
    func submitInvalidSkipsNetwork() async {
        SubmitStubURLProtocol.reset(statusCode: 200, body: Data("{}".utf8))
        let service = makeService()

        do {
            _ = try await service.submitSegment(
                videoID: "somevideo00", start: 10, end: 10, category: .sponsor, duration: 212)
            Issue.record("Expected ValidationError for end == start")
        } catch let error as ValidationError {
            #expect(error == .endNotAfterStart)
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
        #expect(SubmitStubURLProtocol.captured.isEmpty)
    }

    // MARK: Error mapping

    @Test("submitSegment maps 4xx validation/rejection statuses to httpStatus")
    func submitMaps4xx() async {
        let service = makeService()
        for code in [400, 403, 409] {
            SubmitStubURLProtocol.reset(statusCode: code, body: Data("rejected".utf8))
            do {
                _ = try await service.submitSegment(
                    videoID: "somevideo00", start: 10, end: 20, category: .sponsor, duration: 212)
                Issue.record("Expected httpStatus(\(code))")
            } catch let error as ServiceFetchError {
                #expect(error == .httpStatus(code))
            } catch {
                Issue.record("Unexpected error for \(code): \(error)")
            }
        }
    }

    @Test("submitSegment maps 5xx to httpStatus and reports health failure")
    func submitMaps5xx() async {
        let recorder = TestServiceHealthRecorder()
        SubmitStubURLProtocol.reset(statusCode: 503, body: Data("{}".utf8))
        let service = makeService(healthReporter: recorder.reporter)

        do {
            _ = try await service.submitSegment(
                videoID: "somevideo00", start: 10, end: 20, category: .sponsor, duration: 212)
            Issue.record("Expected httpStatus(503)")
        } catch let error as ServiceFetchError {
            #expect(error == .httpStatus(503))
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
        #expect(recorder.lastFailure?.error?.contains("503") == true)
        #expect(recorder.lastFailure?.videoId == "somevideo00")
        #expect(recorder.successes.isEmpty)
    }
}
