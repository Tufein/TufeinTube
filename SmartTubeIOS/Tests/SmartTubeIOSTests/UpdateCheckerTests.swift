import Foundation
import Testing

@testable import SmartTubeIOS

// MARK: - UpdateCheckerTests (W12 feature #7)
//
// Covers the version-compare rules, the defensive GitHub release parsing,
// and the checker's state transitions through an injected URLProtocol stub.
// No live network, no sleeps; the suite is serialized because the stub's
// static routes are shared (per AGENTS.md parallel-safety rules).

private final class UpdateCheckStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var response: (statusCode: Int, body: Data) = (200, Data("{}".utf8))
    nonisolated(unsafe) static var capturedURL: URL?
    nonisolated(unsafe) static var capturedMethod: String?

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.capturedURL = request.url
        Self.capturedMethod = request.httpMethod
        guard let url = request.url,
            let httpResponse = HTTPURLResponse(
                url: url,
                statusCode: Self.response.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )
        else {
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.response.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("UpdateChecker (W12)", .serialized)
@MainActor
struct UpdateCheckerTests {

    // MARK: Fixtures

    private func releaseJSON(tag: String, htmlURL: String? = nil) -> Data {
        var fields = [#""tag_name": "\#(tag)""#]
        if let htmlURL {
            fields.append(#""html_url": "\#(htmlURL)""#)
        }
        return Data(("{" + fields.joined(separator: ", ") + "}").utf8)
    }

    private func makeChecker(currentVersion: String, statusCode: Int, body: Data) -> UpdateChecker {
        UpdateCheckStubURLProtocol.response = (statusCode, body)
        UpdateCheckStubURLProtocol.capturedURL = nil
        UpdateCheckStubURLProtocol.capturedMethod = nil
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [UpdateCheckStubURLProtocol.self]
        return UpdateChecker(
            session: URLSession(configuration: config),
            currentVersion: currentVersion
        )
    }

    // MARK: Version comparison table

    @Test("Version comparison follows numeric components, missing = 0")
    func versionComparisonTable() {
        struct VersionCase {
            let candidate: String
            let installed: String
            let expected: ComparisonResult
        }
        let cases: [VersionCase] = [
            VersionCase(candidate: "1.2.2", installed: "1.3.0", expected: .orderedAscending),
            VersionCase(candidate: "1.3.0", installed: "1.2.2", expected: .orderedDescending),
            VersionCase(candidate: "2.0.0", installed: "2.0.0", expected: .orderedSame),
            VersionCase(candidate: "1.10", installed: "1.9", expected: .orderedDescending),
            VersionCase(candidate: "1.9", installed: "1.10", expected: .orderedAscending),
            VersionCase(candidate: "2.0", installed: "2.0.0", expected: .orderedSame),
            VersionCase(candidate: "2.0.1", installed: "2.0", expected: .orderedDescending),
            VersionCase(candidate: "v2.0.1", installed: "2.0.0", expected: .orderedDescending),
            VersionCase(candidate: "V2.0.0", installed: "2.0.0", expected: .orderedSame),
            VersionCase(candidate: " 2.0.1 ", installed: "2.0.0", expected: .orderedDescending),
        ]
        for entry in cases {
            #expect(
                UpdateChecker.compareVersions(entry.candidate, entry.installed) == entry.expected,
                "\(entry.candidate) vs \(entry.installed)")
            #expect(
                UpdateChecker.isNewerVersion(entry.candidate, than: entry.installed)
                    == (entry.expected == .orderedDescending),
                "\(entry.candidate) newer than \(entry.installed)")
        }
    }

    @Test("Non-numeric suffixes are tolerated and ignored numerically")
    func nonNumericSuffixTolerated() {
        #expect(UpdateChecker.parseVersionComponents("1.2.3-beta") == [1, 2, 3])
        #expect(UpdateChecker.compareVersions("1.2.3-beta", "1.2.3") == .orderedSame)
        #expect(UpdateChecker.isNewerVersion("1.2.4-beta", than: "1.2.3"))
        #expect(UpdateChecker.parseVersionComponents("1.2.x") == [1, 2, 0])
        #expect(UpdateChecker.parseVersionComponents("1..2") == [1, 0, 2])
    }

    @Test("Malformed versions parse to nil and are never newer")
    func malformedVersions() {
        for raw in ["", "v", "abc", "vabc", ".1.2", "release-1.2"] {
            #expect(UpdateChecker.parseVersionComponents(raw) == nil, "\(raw) should be malformed")
            #expect(UpdateChecker.compareVersions(raw, "1.0.0") == nil)
            #expect(UpdateChecker.compareVersions("1.0.0", raw) == nil)
            #expect(!UpdateChecker.isNewerVersion(raw, than: "0.0.1"))
        }
        #expect(UpdateChecker.parseVersionComponents("v2.0.1") == [2, 0, 1])
        #expect(UpdateChecker.parseVersionComponents("2") == [2])
        #expect(UpdateChecker.normalizedVersionString("v2.0.1") == "2.0.1")
        #expect(UpdateChecker.normalizedVersionString("abc") == nil)
    }

    // MARK: Response parsing fixtures

    @Test("Full release payload parses tag, name, html_url and published_at")
    func parsesFullPayload() {
        let json = #"""
            {
              "tag_name": "v2.0.1",
              "name": "TufeinTube 2.0.1",
              "html_url": "https://github.com/Tufein/TufeinTube/releases/tag/v2.0.1",
              "published_at": "2026-12-19T10:00:00Z"
            }
            """#
        let release = UpdateChecker.parseRelease(Data(json.utf8))
        #expect(release?.tagName == "v2.0.1")
        #expect(release?.name == "TufeinTube 2.0.1")
        #expect(
            release?.htmlURL
                == URL(string: "https://github.com/Tufein/TufeinTube/releases/tag/v2.0.1"))
        #expect(release?.publishedAt == "2026-12-19T10:00:00Z")
        #expect(release?.versionString == "2.0.1")
    }

    @Test("Missing optional fields still parse from tag_name alone")
    func parsesMissingFields() {
        let release = UpdateChecker.parseRelease(releaseJSON(tag: "v1.3.0"))
        #expect(release?.tagName == "v1.3.0")
        #expect(release?.name == nil)
        #expect(release?.htmlURL == nil)
        #expect(release?.publishedAt == nil)
        #expect(release?.versionString == "1.3.0")
    }

    @Test("Wrongly-typed optional fields degrade to nil, not failure")
    func parsesWronglyTypedOptionals() {
        let json = #"{"tag_name": "v1.3.0", "name": 42, "html_url": "not a url", "published_at": true}"#
        let release = UpdateChecker.parseRelease(Data(json.utf8))
        #expect(release?.tagName == "v1.3.0")
        #expect(release?.name == nil)
        #expect(release?.htmlURL == nil)
        #expect(release?.publishedAt == nil)
    }

    @Test("Missing or empty tag_name, and non-object payloads, do not parse")
    func rejectsUnusablePayloads() {
        #expect(UpdateChecker.parseRelease(Data(#"{"name": "x"}"#.utf8)) == nil)
        #expect(UpdateChecker.parseRelease(Data(#"{"tag_name": ""}"#.utf8)) == nil)
        #expect(UpdateChecker.parseRelease(Data(#"{"tag_name": 7}"#.utf8)) == nil)
        #expect(UpdateChecker.parseRelease(Data("not-json".utf8)) == nil)
        #expect(UpdateChecker.parseRelease(Data("[]".utf8)) == nil)
    }

    @Test("draft/prerelease fields are ignored (latest endpoint is stable-only)")
    func ignoresDraftAndPrereleaseFields() {
        // /releases/latest never returns drafts or prereleases, so the parser
        // must not react to these flags if a fixture (or a future API change)
        // carries them — the tag alone decides.
        let json = #"{"tag_name": "v2.0.1", "draft": true, "prerelease": true}"#
        let release = UpdateChecker.parseRelease(Data(json.utf8))
        #expect(release?.versionString == "2.0.1")
    }

    @Test("Malformed tag parses as a release but yields no version")
    func malformedTagYieldsNoVersion() {
        let release = UpdateChecker.parseRelease(releaseJSON(tag: "abc"))
        #expect(release?.tagName == "abc")
        #expect(release?.versionString == nil)
    }

    // MARK: Checker fetch via URLProtocol stub

    @Test("Newer tag transitions to updateAvailable with the release URL")
    func checkFindsNewerVersion() async throws {
        let releaseURL = "https://github.com/Tufein/TufeinTube/releases/tag/v2.0.1"
        let expectedURL = try #require(URL(string: releaseURL))
        let checker = makeChecker(
            currentVersion: "2.0.0",
            statusCode: 200,
            body: releaseJSON(tag: "v2.0.1", htmlURL: releaseURL)
        )

        #expect(checker.state == .idle)
        await checker.check()

        #expect(checker.state == .updateAvailable(version: "2.0.1", url: expectedURL))
        #expect(UpdateCheckStubURLProtocol.capturedURL == UpdateChecker.latestReleaseURL)
        #expect(UpdateCheckStubURLProtocol.capturedMethod == "GET")
    }

    @Test("Same or older tag transitions to upToDate")
    func checkReportsUpToDate() async {
        let same = makeChecker(
            currentVersion: "2.0.0", statusCode: 200, body: releaseJSON(tag: "v2.0.0"))
        await same.check()
        #expect(same.state == .upToDate)

        let older = makeChecker(
            currentVersion: "2.0.0", statusCode: 200, body: releaseJSON(tag: "v1.9.9"))
        await older.check()
        #expect(older.state == .upToDate)
    }

    @Test("Newer tag without html_url falls back to the tag release page")
    func checkFallsBackToTagURL() async throws {
        let expectedURL = try #require(
            URL(string: "https://github.com/Tufein/TufeinTube/releases/tag/v2.0.1"))
        let checker = makeChecker(
            currentVersion: "2.0.0", statusCode: 200, body: releaseJSON(tag: "v2.0.1"))
        await checker.check()
        #expect(checker.state == .updateAvailable(version: "2.0.1", url: expectedURL))
    }

    @Test("HTTP error transitions to failed with the status in the message")
    func checkHTTPErrorFails() async {
        let checker = makeChecker(
            currentVersion: "2.0.0", statusCode: 500, body: Data("{}".utf8))
        await checker.check()
        guard case .failed(let message) = checker.state else {
            Issue.record("Expected .failed, got \(checker.state)")
            return
        }
        #expect(message.contains("500"))
    }

    @Test("Malformed body and malformed tag both transition to failed")
    func checkMalformedFails() async {
        let garbage = makeChecker(
            currentVersion: "2.0.0", statusCode: 200, body: Data("not-json".utf8))
        await garbage.check()
        guard case .failed = garbage.state else {
            Issue.record("Expected .failed for malformed body, got \(garbage.state)")
            return
        }

        let badTag = makeChecker(
            currentVersion: "2.0.0", statusCode: 200, body: releaseJSON(tag: "abc"))
        await badTag.check()
        guard case .failed = badTag.state else {
            Issue.record("Expected .failed for malformed tag, got \(badTag.state)")
            return
        }
    }
}
