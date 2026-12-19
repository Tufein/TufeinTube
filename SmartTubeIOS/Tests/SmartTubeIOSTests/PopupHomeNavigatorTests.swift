import Foundation
import SmartTubeIOSCore
import Testing

@testable import SmartTubeIOS

// MARK: - PopupHomeNavigatorTests (W9)
//
// The dedupe policy is exercised as a pure function of injected fake
// clock values, and the navigator against a fresh injected
// NotificationCenter per test. No fixed sleeps, no .default center, no
// shared navigator state — every test is parallel-safe.

/// Settable fake monotonic clock (seconds). `@unchecked Sendable`: the
/// navigator reads it through its `@Sendable` clock closure, and tests
/// only mutate it between synchronous main-actor calls.
private final class FakeClock: @unchecked Sendable {
    var now: TimeInterval = 0

    func time() -> TimeInterval { now }
}

/// Records every `.smartTubeOpenSection` post on an injected center.
/// `@unchecked Sendable`: posts are delivered synchronously on the
/// posting (main) thread and tests read it after the call returns.
private final class SectionPostRecorder: @unchecked Sendable {
    private(set) var names: [String] = []
    private(set) var sections: [String?] = []

    var count: Int { sections.count }
    var isEmpty: Bool { sections.isEmpty }

    func record(_ note: Notification) {
        names.append(note.name.rawValue)
        sections.append(note.userInfo?["section"] as? String)
    }
}

@Suite("PopupHomeDedupePolicy (W9)")
struct PopupHomeDedupePolicyTests {

    // Note: `shouldPost` is mutating, so results are bound to locals
    // before `#expect` (same pattern as ReconnectRetryPolicyTests).

    @Test("First call posts; repeats inside the window coalesce")
    func firstCallPostsRepeatsCoalesce() {
        var policy = PopupHomeDedupePolicy()

        let first = policy.shouldPost(at: 10)
        let sameInstant = policy.shouldPost(at: 10)
        let insideWindow = policy.shouldPost(at: 10.5)

        #expect(first)
        #expect(!sameInstant)
        #expect(!insideWindow)
        #expect(policy.generation == 1)
        #expect(policy.lastPostedAt == 10)
    }

    @Test("Call at or after the window posts again")
    func callAfterWindowPostsAgain() {
        var policy = PopupHomeDedupePolicy()

        let first = policy.shouldPost(at: 0)
        let beforeBoundary = policy.shouldPost(at: 0.999)
        let atBoundary = policy.shouldPost(at: 1)

        #expect(first)
        #expect(!beforeBoundary)
        #expect(atBoundary)
        #expect(policy.generation == 2)
        #expect(policy.lastPostedAt == 1)
    }

    @Test("Coalesced calls do not extend the window (anchored to last post)")
    func coalescedCallsDoNotExtendWindow() {
        var policy = PopupHomeDedupePolicy()

        let first = policy.shouldPost(at: 0)
        let coalesced = policy.shouldPost(at: 0.6)
        // 1.0s after the actual post (0), though only 0.4s after the
        // coalesced attempt — the window is anchored to the post.
        let afterWindow = policy.shouldPost(at: 1)

        #expect(first)
        #expect(!coalesced)
        #expect(afterWindow)
        #expect(policy.generation == 2)
    }

    @Test("Custom window is honored")
    func customWindowIsHonored() {
        var policy = PopupHomeDedupePolicy(window: 5)

        let first = policy.shouldPost(at: 100)
        let inside = policy.shouldPost(at: 104.999)
        let atBoundary = policy.shouldPost(at: 105)

        #expect(first)
        #expect(!inside)
        #expect(atBoundary)
        #expect(policy.generation == 2)
    }

    @Test("Clock earlier than the last post coalesces and keeps the post time")
    func backwardsClockCoalesces() {
        var policy = PopupHomeDedupePolicy()

        let first = policy.shouldPost(at: 10)
        let backwards = policy.shouldPost(at: 9)

        #expect(first)
        #expect(!backwards)
        #expect(policy.lastPostedAt == 10)
        #expect(policy.generation == 1)
    }

    @Test("Default window is at least one second")
    func defaultWindowIsAtLeastOneSecond() {
        #expect(PopupHomeDedupePolicy.defaultWindow >= 1)
        #expect(PopupHomeDedupePolicy().window == PopupHomeDedupePolicy.defaultWindow)
    }
}

@Suite("PopupHomeNavigator (W9)")
@MainActor
struct PopupHomeNavigatorTests {

    private func makeNavigator(
        center: NotificationCenter,
        clock: FakeClock
    ) -> PopupHomeNavigator {
        PopupHomeNavigator(
            notificationCenter: center,
            now: { clock.time() }
        )
    }

    private func makeRecorder(
        center: NotificationCenter
    ) -> (recorder: SectionPostRecorder, token: NSObjectProtocol) {
        let recorder = SectionPostRecorder()
        let token = center.addObserver(
            forName: .smartTubeOpenSection,
            object: nil,
            queue: nil
        ) { note in recorder.record(note) }
        return (recorder, token)
    }

    @Test("goHome posts the existing section route with the home section once")
    func goHomePostsExistingSectionRoute() {
        let center = NotificationCenter()
        let (recorder, token) = makeRecorder(center: center)
        defer { center.removeObserver(token) }
        let clock = FakeClock()
        clock.now = 42
        let navigator = makeNavigator(center: center, clock: clock)

        let posted = navigator.goHome(source: .tos)

        #expect(posted)
        #expect(recorder.count == 1)
        #expect(recorder.names == [Notification.Name.smartTubeOpenSection.rawValue])
        #expect(recorder.sections == [BrowseSection.SectionType.home.rawValue])
        #expect(navigator.generation == 1)
    }

    @Test("Repeated calls within the window coalesce across sources")
    func repeatedCallsWithinWindowCoalesceAcrossSources() {
        let center = NotificationCenter()
        let (recorder, token) = makeRecorder(center: center)
        defer { center.removeObserver(token) }
        let clock = FakeClock()
        let navigator = makeNavigator(center: center, clock: clock)

        let first = navigator.goHome(source: .tos)
        clock.now = 0.25
        let secondFromOtherPlayer = navigator.goHome(source: .avPlayer)
        clock.now = 0.5
        let third = navigator.goHome(source: .tos)

        #expect(first)
        #expect(!secondFromOtherPlayer)
        #expect(!third)
        #expect(recorder.count == 1)
        #expect(navigator.generation == 1)
    }

    @Test("A call after the window posts again")
    func callAfterWindowPostsAgain() {
        let center = NotificationCenter()
        let (recorder, token) = makeRecorder(center: center)
        defer { center.removeObserver(token) }
        let clock = FakeClock()
        let navigator = makeNavigator(center: center, clock: clock)

        let first = navigator.goHome(source: .avPlayer)
        clock.now = 0.5
        let coalesced = navigator.goHome(source: .avPlayer)
        clock.now = 1
        let afterWindow = navigator.goHome(source: .avPlayer)

        #expect(first)
        #expect(!coalesced)
        #expect(afterWindow)
        #expect(recorder.count == 2)
        #expect(recorder.sections == ["home", "home"])
        #expect(navigator.generation == 2)
    }

    @Test("Posts go only to the injected center")
    func postsGoOnlyToInjectedCenter() {
        let injectedCenter = NotificationCenter()
        let otherCenter = NotificationCenter()
        let (injectedRecorder, injectedToken) = makeRecorder(center: injectedCenter)
        defer { injectedCenter.removeObserver(injectedToken) }
        let (otherRecorder, otherToken) = makeRecorder(center: otherCenter)
        defer { otherCenter.removeObserver(otherToken) }
        let clock = FakeClock()
        let navigator = makeNavigator(center: injectedCenter, clock: clock)

        let posted = navigator.goHome(source: .tos)

        #expect(posted)
        #expect(injectedRecorder.count == 1)
        #expect(otherRecorder.isEmpty)
    }
}
