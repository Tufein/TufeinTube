import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - URLProtocol stub for InnerTube Service Health instrumentation

private final class InnerTubeHealthStubProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var statusCode = 200

    static func setStatusCode(_ code: Int) {
        lock.withLock { statusCode = code }
    }

    static func currentStatusCode() -> Int {
        lock.withLock { statusCode }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let code = Self.currentStatusCode()
        let body = Data((code == 200 ? "{}" : "{\"error\":{\"code\":\(code)}}").utf8)
        guard
            let response = HTTPURLResponse(
                url: url, statusCode: code, httpVersion: "HTTP/1.1",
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

@Suite("Service Health InnerTube instrumentation", .serialized)
struct ServiceHealthInnerTubeInstrumentationTests {

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [InnerTubeHealthStubProtocol.self]
        return URLSession(configuration: config)
    }

    @Test("InnerTubeHTTP requests report attempt/success/failure through recorder seam")
    func reportsInnerTubeOutcomes() async {
        let recorder = TestServiceHealthRecorder()
        let api = InnerTubeAPI(
            authToken: nil, session: makeSession(), healthReporter: recorder.reporter)

        InnerTubeHealthStubProtocol.setStatusCode(200)
        _ = try? await api.fetchPlayerInfo(videoId: "health-vid-1")
        #expect(recorder.attempts.contains { $0.kind == .innerTube && $0.videoId == "health-vid-1" })
        #expect(recorder.successes.contains { $0.kind == .innerTube && $0.videoId == "health-vid-1" })
        #expect(recorder.failures.isEmpty)

        recorder.reset()
        InnerTubeHealthStubProtocol.setStatusCode(500)
        _ = try? await api.fetchPlayerInfo(videoId: "health-vid-2")
        #expect(recorder.attempts.contains { $0.kind == .innerTube && $0.videoId == "health-vid-2" })
        #expect(
            recorder.failures.contains {
                $0.kind == .innerTube && $0.videoId == "health-vid-2" && $0.error == "HTTP 500"
            })
        #expect(recorder.successes.isEmpty)
    }
}
