import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - Return YouTube Dislike formatting & cache tests (VX-04)

@Suite("ReturnYouTubeDislike formatting")
struct ReturnYouTubeDislikeFormattingTests {

    private let enUS = Locale(identifier: "en_US")

    @Test("exact count uses grouping separators; compact uses K/M/B")
    func exactAndCompactCounts() {
        let vote = ReturnYouTubeDislikeVote(id: "v", likes: 12_345, dislikes: 678)
        #expect(vote.likeCountText(exact: true, locale: enUS) == "12,345")
        #expect(vote.dislikeCountText(exact: true, locale: enUS) == "678")
        #expect(vote.likeCountText(exact: false) == "12K")
        #expect(vote.dislikeCountText(exact: false) == "678")
        #expect(ReturnYouTubeDislikeVote.formattedCount(1_250_000, exact: false) == "1.2M")
        #expect(ReturnYouTubeDislikeVote.formattedCount(1_250_000, exact: true, locale: enUS) == "1,250,000")
    }

    @Test("percentages and summary text")
    func percentages() {
        let vote = ReturnYouTubeDislikeVote(id: "v", likes: 960, dislikes: 40)
        #expect(vote.likePercentageText(locale: enUS) == "96%")
        #expect(vote.dislikePercentageText(locale: enUS) == "4%")
        #expect(vote.percentageSummaryText(locale: enUS) == "96% / 4%")
    }

    @Test("percentages preserve a decimal when rounding would lose precision")
    func fractionalPercentages() {
        let vote = ReturnYouTubeDislikeVote(id: "v", likes: 12345, dislikes: 678)
        #expect(vote.likePercentageText(locale: enUS) == "94.8%")
        #expect(vote.dislikePercentageText(locale: enUS) == "5.2%")
    }

    @Test("like-to-dislike ratio for high and low ratios")
    func ratioText() {
        let high = ReturnYouTubeDislikeVote(id: "h", likes: 960, dislikes: 40)
        #expect(high.likeToDislikeRatio == 24)
        #expect(high.likeToDislikeRatioText == "24 : 1")

        let low = ReturnYouTubeDislikeVote(id: "l", likes: 10, dislikes: 30)
        #expect(low.likePercentageText(locale: enUS) == "25%")
        #expect(low.dislikePercentageText(locale: enUS) == "75%")
        #expect(low.likeToDislikeRatioText == "1 : 3")
    }

    @Test("zero votes are safe")
    func zeroVotes() {
        let empty = ReturnYouTubeDislikeVote(id: "e", likes: nil, dislikes: nil)
        #expect(empty.likePercentageText(locale: enUS) == "0%")
        #expect(empty.dislikePercentageText(locale: enUS) == "0%")
        #expect(empty.likeToDislikeRatio == nil)
        #expect(empty.likeToDislikeRatioText == "\u{2014}")
        #expect(empty.likeCountText(exact: true, locale: enUS) == "0")
    }
}

// MARK: - Service tests

private final class RYDStubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var statusCode = 200
    nonisolated(unsafe) private static var body = Data()
    nonisolated(unsafe) private static var requestCount = 0

    static func reset(status: Int, body: Data) {
        lock.withLock {
            statusCode = status
            self.body = body
            requestCount = 0
        }
    }

    static func forgetCount() {
        lock.withLock { requestCount = 0 }
    }

    static func count() -> Int {
        lock.withLock { requestCount }
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let requestURL = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let (status, data) = Self.lock.withLock { () -> (Int, Data) in
            Self.requestCount += 1
            return (Self.statusCode, Self.body)
        }
        guard
            let response = HTTPURLResponse(
                url: requestURL, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class RYDTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ date: Date = Date(timeIntervalSince1970: 1000)) {
        self.current = date
    }

    var now: Date {
        lock.withLock { current }
    }

    func advance(_ seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(seconds) }
    }
}

@Suite("ReturnYouTubeDislikeService cache", .serialized)
struct ReturnYouTubeDislikeServiceCacheTests {

    private func makeService(
        ttl: TimeInterval = 60,
        maxEntries: Int = 2,
        clock: RYDTestClock = RYDTestClock(),
        healthReporter: ServiceHealthReporter = .noop
    ) -> ReturnYouTubeDislikeService {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RYDStubURLProtocol.self]
        let session = URLSession(configuration: config)
        return ReturnYouTubeDislikeService(
            session: session, cacheTTL: ttl, maxEntries: maxEntries,
            now: { clock.now }, healthReporter: healthReporter)
    }

    private func voteBody(id: String, likes: Int = 100, dislikes: Int = 25) -> Data {
        Data(
            """
            {"id":"\(id)","likes":\(likes),"dislikes":\(dislikes),"viewCount":1000}
            """.utf8)
    }

    @Test("successful fetch is cached until TTL expires")
    func ttlExpiry() async {
        RYDStubURLProtocol.reset(status: 200, body: voteBody(id: "v1"))
        let clock = RYDTestClock()
        let service = makeService(ttl: 60, maxEntries: 10, clock: clock)

        let first = await service.fetchVoteResult(for: "v1")
        #expect(first.vote?.likeCount == 100)
        #expect(await service.cachedVote(for: "v1")?.likeCount == 100)
        #expect(RYDStubURLProtocol.count() == 1)

        clock.advance(30)
        // Cache hit — no second network request.
        let cached = await service.fetchVoteResult(for: "v1")
        #expect(cached.vote?.likeCount == 100)
        #expect(RYDStubURLProtocol.count() == 1)

        clock.advance(31)
        #expect(await service.cachedVote(for: "v1") == nil)
        let fresh = await service.fetchVoteResult(for: "v1")
        #expect(fresh.vote?.likeCount == 100)
        #expect(RYDStubURLProtocol.count() == 2)
    }

    @Test("cache evicts the oldest entry beyond maxEntries")
    func maxEntriesEviction() async {
        let clock = RYDTestClock()
        let service = makeService(ttl: 3600, maxEntries: 2, clock: clock)

        RYDStubURLProtocol.reset(status: 200, body: voteBody(id: "a"))
        _ = await service.fetchVoteResult(for: "a")
        clock.advance(1)
        RYDStubURLProtocol.reset(status: 200, body: voteBody(id: "b"))
        _ = await service.fetchVoteResult(for: "b")
        clock.advance(1)
        RYDStubURLProtocol.reset(status: 200, body: voteBody(id: "c"))
        _ = await service.fetchVoteResult(for: "c")

        #expect(await service.cachedVote(for: "a") == nil)
        #expect(await service.cachedVote(for: "b") != nil)
        #expect(await service.cachedVote(for: "c") != nil)
        let stats = await service.cacheStats()
        #expect(stats.count == 2)
        #expect(stats.maxEntries == 2)
        #expect(stats.ttl == 3600)
    }

    @Test("clearCache and cacheStats report and reset entries")
    func statsAndClear() async {
        RYDStubURLProtocol.reset(status: 200, body: voteBody(id: "a"))
        let service = makeService(ttl: 120, maxEntries: 5)
        _ = await service.fetchVoteResult(for: "a")
        RYDStubURLProtocol.reset(status: 200, body: voteBody(id: "b"))
        _ = await service.fetchVoteResult(for: "b")

        let before = await service.cacheStats()
        #expect(before.count == 2)
        #expect(before.maxEntries == 5)
        #expect(before.ttl == 120)

        await service.clearCache()
        let after = await service.cacheStats()
        #expect(after.isEmpty)
        #expect(await service.cachedVote(for: "a") == nil)
    }

    @Test("HTTP failure is a failure result and is NOT cached")
    func failureNotCached() async {
        RYDStubURLProtocol.reset(status: 500, body: Data("{}".utf8))
        let service = makeService()

        let result = await service.fetchVoteResult(for: "bad")
        if case .failure(let message) = result {
            #expect(message.contains("500"))
        } else {
            Issue.record("Expected failure result, got \(result)")
        }
        #expect(await service.cachedVote(for: "bad") == nil)
        var stats = await service.cacheStats()
        #expect(stats.isEmpty)

        RYDStubURLProtocol.reset(status: 200, body: voteBody(id: "bad"))
        let retry = await service.fetchVoteResult(for: "bad")
        #expect(retry.vote?.likeCount == 100)
        stats = await service.cacheStats()
        #expect(stats.count == 1)
    }

    @Test("deleted or zero-vote response is empty and not cached as a vote")
    func deletedNotCached() async {
        RYDStubURLProtocol.reset(status: 200, body: Data("{\"deleted\":true}".utf8))
        let service = makeService()

        let result = await service.fetchVoteResult(for: "deleted")
        #expect(result == .empty)
        #expect(await service.cachedVote(for: "deleted") == nil)
        let stats = await service.cacheStats()
        #expect(stats.isEmpty)
    }

    @Test("malformed JSON is a failure and not cached")
    func decodingFailureNotCached() async {
        RYDStubURLProtocol.reset(status: 200, body: Data("not json".utf8))
        let service = makeService()

        let result = await service.fetchVoteResult(for: "broken")
        if case .failure = result {
            // expected
        } else {
            Issue.record("Expected decoding failure, got \(result)")
        }
        let stats = await service.cacheStats()
        #expect(stats.isEmpty)
    }

    @Test("fetchVote compatibility wrapper returns vote on success and nil on failure")
    func fetchVoteWrapper() async {
        RYDStubURLProtocol.reset(status: 200, body: voteBody(id: "ok"))
        let service = makeService()
        #expect(await service.fetchVote(for: "ok")?.dislikeCount == 25)

        RYDStubURLProtocol.reset(status: 503, body: Data("{}".utf8))
        #expect(await service.fetchVote(for: "down") == nil)
    }

    @Test("service reports success and failure to its health reporter")
    func healthReporting() async {
        let recorder = TestServiceHealthRecorder()
        RYDStubURLProtocol.reset(status: 200, body: voteBody(id: "vid", likes: 80, dislikes: 20))
        let service = makeService(healthReporter: recorder.reporter)
        _ = await service.fetchVoteResult(for: "vid")
        #expect(recorder.attempts.count == 1)
        #expect(recorder.attempts.first?.kind == .returnYouTubeDislike)
        #expect(recorder.attempts.first?.videoId == "vid")
        #expect(recorder.lastSuccess?.itemCount == 100)
        #expect(recorder.lastSuccess?.videoId == "vid")
        #expect(recorder.failures.isEmpty)

        RYDStubURLProtocol.reset(status: 500, body: Data("{}".utf8))
        _ = await service.fetchVoteResult(for: "vid2")
        #expect(recorder.attempts.count == 2)
        #expect(recorder.lastFailure?.videoId == "vid2")
        #expect(recorder.lastFailure?.error?.contains("500") == true)
    }
}
