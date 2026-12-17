#if !os(tvOS)
import Foundation
import Testing

@testable import SmartTubeIOSCore
@testable import SmartTubeIOS

private final class ShortsSponsorVoteStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var statusCode = 200
    nonisolated(unsafe) static var capturedURL: URL?

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        Self.capturedURL = url
        guard
            let response = HTTPURLResponse(
                url: url, statusCode: Self.statusCode, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - ShortsSponsorBlockUndoTests (PL-07)
//
// Mirrors TOSSponsorBlockUndoTests for the Shorts embed view model: `.skip`
// optimistically populates `recentAutoSkip` (before the iframe seek lands), undo
// seeks back while keeping `activeSkipEnd` as the in-progress guard, the dismiss
// task expires/cancels cleanly, and report-incorrect refuses segments without an
// `apiUUID` (synthetic/UI-test segments) without making a network call.

@Suite("Shorts SponsorBlock undo/report parity (PL-07)", .serialized)
@MainActor
struct ShortsSponsorBlockUndoTests {

    private func makeVM(segments: [SponsorSegment]) -> ShortsEmbedPlayerViewModel {
        let vm = ShortsEmbedPlayerViewModel(api: InnerTubeAPI())
        var settings = AppSettings()
        settings.sponsorBlockEnabled = true
        settings.sponsorBlockActions = [.sponsor: .skip]
        vm.updateSettings(settings)
        vm.duration = 60
        vm.sponsorSegments = segments
        return vm
    }

    private func makeIsolatedDefaults() throws -> (UserDefaults, String) {
        let suite = "ShortsSponsorBlockUndoTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, suite)
    }

    @Test("an auto-skip optimistically populates recentAutoSkip and schedules dismissal")
    func autoSkipPopulatesRecentAutoSkip() {
        let seg = SponsorSegment(start: 10, end: 30, category: .sponsor)
        let vm = makeVM(segments: [seg])

        vm.checkSponsorSkip(at: 15)

        #expect(vm.recentAutoSkip == seg)
        #expect(vm.activeSkipEnd == 30)
        #expect(vm.currentToastSegment == nil)
        #expect(vm.undoAutoSkipDismissTask != nil)
    }

    @Test("undoAutoSkip clears recentAutoSkip/cancels dismissal without touching activeSkipEnd")
    func undoClearsToastButKeepsSkipInProgressFlag() {
        let seg = SponsorSegment(start: 10, end: 30, category: .sponsor)
        let vm = makeVM(segments: [seg])
        vm.checkSponsorSkip(at: 15)
        let dismissTask = vm.undoAutoSkipDismissTask
        #expect(vm.recentAutoSkip != nil)

        vm.undoAutoSkip()

        #expect(vm.recentAutoSkip == nil, "the undo toast must dismiss once tapped")
        #expect(dismissTask?.isCancelled == true, "undo must cancel the pending expiry task")
        #expect(vm.undoAutoSkipDismissTask == nil)
        #expect(
            vm.activeSkipEnd == 30,
            "undo must NOT clear activeSkipEnd — that's the flag isSkipInProgress reads to stop the engine re-triggering a skip the instant the undone seek lands back inside the segment"
        )
    }

    @Test("re-checking at the undone position does not re-trigger a skip")
    func recheckAfterUndoDoesNotReskip() {
        let seg = SponsorSegment(start: 10, end: 30, category: .sponsor)
        let vm = makeVM(segments: [seg])
        vm.checkSponsorSkip(at: 15)
        vm.undoAutoSkip()

        // Simulate the "tick" handler re-checking once playback resumes from the
        // undone position (back inside the segment, e.g. t=10).
        vm.checkSponsorSkip(at: 10)

        #expect(vm.activeSkipEnd == 30)
        #expect(
            vm.recentAutoSkip == nil,
            "re-entering the segment right after undo must not immediately re-skip and re-show the undo toast"
        )
    }

    @Test("undoAutoSkip without a recent auto-skip is a no-op")
    func undoWithoutRecentAutoSkipIsNoOp() {
        let vm = makeVM(segments: [])
        vm.undoAutoSkip()
        #expect(vm.recentAutoSkip == nil)
        #expect(vm.activeSkipEnd == nil)
    }

    @Test("the undo toast expires after its dismiss duration without undoing the skip")
    func undoToastExpires() async {
        let seg = SponsorSegment(start: 10, end: 30, category: .sponsor)
        let vm = makeVM(segments: [seg])
        vm.undoAutoSkipToastDuration = .milliseconds(1)
        vm.checkSponsorSkip(at: 15)
        let dismissTask = vm.undoAutoSkipDismissTask
        #expect(dismissTask != nil)

        // Awaiting the task itself is deterministic — no fixed sleep/polling.
        await dismissTask?.value

        #expect(vm.recentAutoSkip == nil)
        #expect(vm.undoAutoSkipDismissTask == nil)
        #expect(vm.activeSkipEnd == 30, "toast expiry only dismisses the toast; playback stays past the segment")
    }

    @Test("a newer auto-skip is not cleared by the previous canceled dismissal task")
    func newAutoSkipSurvivesOldDismissalTask() async {
        let first = SponsorSegment(start: 10, end: 30, category: .sponsor)
        let second = SponsorSegment(start: 40, end: 55, category: .sponsor)
        let vm = makeVM(segments: [first, second])
        vm.checkSponsorSkip(at: 15)
        let oldTask = vm.undoAutoSkipDismissTask
        vm.undoAutoSkip()
        // Past `activeSkipEnd` (30), so the engine can skip the second segment.
        vm.checkSponsorSkip(at: 45)
        let newTask = vm.undoAutoSkipDismissTask
        #expect(vm.recentAutoSkip == second)
        #expect(oldTask?.isCancelled == true)

        await oldTask?.value

        #expect(vm.recentAutoSkip == second, "the canceled first toast task must not clear the newer toast")
        newTask?.cancel()
    }

    @Test("reportIncorrectSegment returns false without network for missing/empty apiUUID")
    func reportIncorrectSegmentSkipsWithoutApiUUID() async {
        let vm = makeVM(segments: [])
        let nilUUID = SponsorSegment(start: 10, end: 30, category: .sponsor, apiUUID: nil)
        let emptyUUID = SponsorSegment(start: 10, end: 30, category: .sponsor, apiUUID: "")

        #expect(await vm.reportIncorrectSegment(nilUUID) == false)
        #expect(await vm.reportIncorrectSegment(emptyUUID) == false)
    }

    @Test("reportIncorrectSegment forwards the segment apiUUID to the vote endpoint")
    func reportIncorrectSegmentForwardsApiUUID() async throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ShortsSponsorVoteStubURLProtocol.self]
        let service = SponsorBlockService(
            session: URLSession(configuration: config), healthReporter: .noop)
        let vm = ShortsEmbedPlayerViewModel(
            api: InnerTubeAPI(),
            mutePreferenceStore: ShortsMutePreferenceStore(defaults: defaults),
            historyStore: LocalWatchHistoryStore(defaults: defaults),
            sponsorService: service
        )
        ShortsSponsorVoteStubURLProtocol.statusCode = 200
        ShortsSponsorVoteStubURLProtocol.capturedURL = nil
        let seg = SponsorSegment(start: 10, end: 30, category: .sponsor, apiUUID: "uuid-abc123")

        let ok = await vm.reportIncorrectSegment(seg)

        #expect(ok == true)
        let url = try #require(ShortsSponsorVoteStubURLProtocol.capturedURL)
        let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(queryItems.contains { $0.name == "UUID" && $0.value == "uuid-abc123" })
        #expect(queryItems.contains { $0.name == "type" && $0.value == "0" })
    }

    @Test("reportIncorrectSegment returns false when the vote request fails")
    func reportIncorrectSegmentFailureReturnsFalse() async throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ShortsSponsorVoteStubURLProtocol.self]
        let service = SponsorBlockService(
            session: URLSession(configuration: config), healthReporter: .noop)
        let vm = ShortsEmbedPlayerViewModel(
            api: InnerTubeAPI(),
            mutePreferenceStore: ShortsMutePreferenceStore(defaults: defaults),
            historyStore: LocalWatchHistoryStore(defaults: defaults),
            sponsorService: service
        )
        ShortsSponsorVoteStubURLProtocol.statusCode = 500
        let seg = SponsorSegment(start: 10, end: 30, category: .sponsor, apiUUID: "uuid-fail")

        let ok = await vm.reportIncorrectSegment(seg)

        #expect(ok == false)
    }

    @Test("skipToastSegment clears the manual skip prompt")
    func skipToastSegmentClearsToast() {
        let vm = makeVM(segments: [])
        vm.currentToastSegment = SponsorSegment(start: 5, end: 10, category: .intro)

        vm.skipToastSegment()

        #expect(vm.currentToastSegment == nil)
    }

    @Test("checkSponsorSkip does nothing when SponsorBlock is disabled")
    func disabledSponsorBlockDoesNotSetRecentAutoSkip() {
        let seg = SponsorSegment(start: 10, end: 30, category: .sponsor)
        let vm = ShortsEmbedPlayerViewModel(api: InnerTubeAPI())
        var settings = AppSettings()
        settings.sponsorBlockEnabled = false
        settings.sponsorBlockActions = [.sponsor: .skip]
        vm.updateSettings(settings)
        vm.duration = 60
        vm.sponsorSegments = [seg]

        vm.checkSponsorSkip(at: 15)

        #expect(vm.recentAutoSkip == nil)
    }

    @Test("loadShort clears an undo toast and cancels its dismissal task")
    func loadShortClearsUndoToast() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let vm = ShortsEmbedPlayerViewModel(
            api: InnerTubeAPI(),
            mutePreferenceStore: ShortsMutePreferenceStore(defaults: defaults),
            historyStore: LocalWatchHistoryStore(defaults: defaults)
        )
        var settings = AppSettings()
        settings.sponsorBlockEnabled = true
        settings.sponsorBlockActions = [.sponsor: .skip]
        vm.updateSettings(settings)
        vm.duration = 60
        vm.sponsorSegments = [SponsorSegment(start: 10, end: 30, category: .sponsor)]
        vm.checkSponsorSkip(at: 15)
        let dismissTask = vm.undoAutoSkipDismissTask
        #expect(vm.recentAutoSkip != nil)

        vm.loadShort(video: Video(id: "nextShort", title: "Next", channelTitle: "Channel"))

        #expect(vm.recentAutoSkip == nil)
        #expect(dismissTask?.isCancelled == true)
        #expect(vm.undoAutoSkipDismissTask == nil)
        #expect(vm.currentToastSegment == nil)
        #expect(vm.activeSkipEnd == nil)
        vm.stop()
    }
}
#endif
