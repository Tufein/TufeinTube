import Foundation
import Testing

@testable import SmartTubeIOS

// MARK: - NetworkStatusMonitorTests (S3 / PL-01 / UX-03)
//
// All transitions are driven through the injected `NetworkPathSource` seam or
// `applyPathUpdate(_:)` directly — no real `NWPathMonitor`, no network, and no
// fixed sleeps (the one async seam test polls a condition with `Task.yield`).

private final class NotificationCounter: @unchecked Sendable {
    var count = 0
    var isEmpty: Bool { count < 1 }
}

private final class FakeNetworkPathSource: NetworkPathSource, @unchecked Sendable {
    var onUpdate: (@Sendable (NetworkPathSnapshot) -> Void)?
    private(set) var startCount = 0
    private(set) var stopCount = 0

    func start() { startCount += 1 }
    func stop() { stopCount += 1 }

    func emit(_ snapshot: NetworkPathSnapshot) {
        onUpdate?(snapshot)
    }
}

@Suite("NetworkStatusMonitor (S3 PL-01)")
@MainActor
struct NetworkStatusMonitorTests {

    private func makeCounter(
        center: NotificationCenter
    ) -> (counter: NotificationCounter, token: NSObjectProtocol) {
        let counter = NotificationCounter()
        let token = center.addObserver(
            forName: NetworkStatusMonitor.didBecomeAvailableNotificationName,
            object: nil,
            queue: nil
        ) { _ in counter.count += 1 }
        return (counter, token)
    }

    @Test("Notification name matches the cross-workstream wire string")
    func notificationNameWireValue() {
        #expect(
            NetworkStatusMonitor.didBecomeAvailableNotificationName.rawValue
                == "com.tufein.networkDidBecomeAvailable")
    }

    @Test("Offline to online posts exactly once per transition")
    func offlineToOnlinePostsOncePerTransition() {
        let center = NotificationCenter()
        let (counter, token) = makeCounter(center: center)
        defer { center.removeObserver(token) }

        let monitor = NetworkStatusMonitor(
            notificationCenter: center,
            pathSource: FakeNetworkPathSource(),
            initialIsOnline: true
        )

        monitor.applyPathUpdate(NetworkPathSnapshot(isOnline: false))
        #expect(counter.isEmpty)
        #expect(monitor.onlineTransitionCount == 0)

        monitor.applyPathUpdate(NetworkPathSnapshot(isOnline: true))
        #expect(counter.count == 1)
        #expect(monitor.onlineTransitionCount == 1)

        // Online -> online (interface hop / expense change) must not re-post.
        monitor.applyPathUpdate(NetworkPathSnapshot(isOnline: true, isExpensive: true))
        #expect(counter.count == 1)
        #expect(monitor.onlineTransitionCount == 1)

        monitor.applyPathUpdate(NetworkPathSnapshot(isOnline: false))
        monitor.applyPathUpdate(NetworkPathSnapshot(isOnline: true))
        #expect(counter.count == 2)
        #expect(monitor.onlineTransitionCount == 2)
    }

    @Test("Online to online and offline to offline never post")
    func steadyStateUpdatesDoNotPost() {
        let center = NotificationCenter()
        let (counter, token) = makeCounter(center: center)
        defer { center.removeObserver(token) }

        let monitor = NetworkStatusMonitor(
            notificationCenter: center,
            pathSource: FakeNetworkPathSource(),
            initialIsOnline: true
        )

        monitor.applyPathUpdate(NetworkPathSnapshot(isOnline: true))
        monitor.applyPathUpdate(NetworkPathSnapshot(isOnline: true, isExpensive: true))
        monitor.applyPathUpdate(NetworkPathSnapshot(isOnline: false))
        monitor.applyPathUpdate(NetworkPathSnapshot(isOnline: false))

        #expect(counter.isEmpty)
        #expect(monitor.onlineTransitionCount == 0)
        #expect(!monitor.isOnline)
    }

    @Test("Starting online does not post an initial availability notification")
    func initialOnlineDoesNotPost() {
        let center = NotificationCenter()
        let (counter, token) = makeCounter(center: center)
        defer { center.removeObserver(token) }

        let monitor = NetworkStatusMonitor(
            notificationCenter: center,
            pathSource: FakeNetworkPathSource(),
            initialIsOnline: true
        )
        monitor.start()
        monitor.applyPathUpdate(NetworkPathSnapshot(isOnline: true))

        #expect(counter.isEmpty)
        #expect(monitor.isOnline)
        monitor.stop()
    }

    @Test("Snapshot updates isOnline, isExpensive, and statusDescription")
    func snapshotStateAndDescription() {
        let monitor = NetworkStatusMonitor(
            notificationCenter: NotificationCenter(),
            pathSource: FakeNetworkPathSource(),
            initialIsOnline: true
        )

        #expect(monitor.isOnline)
        #expect(!monitor.isExpensive)
        #expect(monitor.statusDescription == "Online")

        monitor.applyPathUpdate(NetworkPathSnapshot(isOnline: true, isExpensive: true))
        #expect(monitor.isOnline)
        #expect(monitor.isExpensive)
        #expect(monitor.statusDescription == "Online (expensive connection)")

        monitor.applyPathUpdate(NetworkPathSnapshot(isOnline: false, isExpensive: true))
        #expect(!monitor.isOnline)
        #expect(monitor.statusDescription == "Offline")

        monitor.applyPathUpdate(NetworkPathSnapshot(isOnline: true))
        #expect(monitor.isOnline)
        #expect(!monitor.isExpensive)
        #expect(monitor.statusDescription == "Online")
    }

    @Test("Start/stop are reference-counted and idempotent for the shared monitor")
    func startStopReferenceCounting() {
        let source = FakeNetworkPathSource()
        let monitor = NetworkStatusMonitor(
            notificationCenter: NotificationCenter(),
            pathSource: source
        )

        // Extra stops before any start are no-ops.
        monitor.stop()
        #expect(source.stopCount == 0)
        #expect(!monitor.isMonitoring)

        monitor.start()
        monitor.start()
        #expect(source.startCount == 1)
        #expect(monitor.isMonitoring)

        // One stop only releases one reference; the source keeps running.
        monitor.stop()
        #expect(source.stopCount == 0)
        #expect(monitor.isMonitoring)

        monitor.stop()
        #expect(source.stopCount == 1)
        #expect(!monitor.isMonitoring)

        // Over-release stays a no-op; a later start restarts cleanly.
        monitor.stop()
        #expect(source.stopCount == 1)

        monitor.start()
        #expect(source.startCount == 2)
        #expect(monitor.isMonitoring)
        monitor.stop()
    }

    @Test("Injected source updates reach the monitor without a real NWPathMonitor")
    func injectedSourceUpdatesApply() async {
        let source = FakeNetworkPathSource()
        let monitor = NetworkStatusMonitor(
            notificationCenter: NotificationCenter(),
            pathSource: source,
            initialIsOnline: true
        )

        source.emit(NetworkPathSnapshot(isOnline: false, isExpensive: false))

        // Poll the condition (no fixed sleep): the source hop schedules work
        // on the main actor, which `Task.yield` lets run.
        for _ in 0..<100 where monitor.isOnline {
            await Task.yield()
        }
        #expect(!monitor.isOnline)
        #expect(monitor.statusDescription == "Offline")
    }
}

@Suite("ReconnectRetryPolicy (S3 PL-01)")
struct ReconnectRetryPolicyTests {

    // Note: `consume` is mutating, so results are bound to locals before
    // `#expect` (the macro evaluates its expression through an immutable
    // binding and cannot call mutating members inline).

    @Test("Retries exactly once per transition ID")
    func oncePerTransition() {
        var policy = ReconnectRetryPolicy()

        let first = policy.consume(transitionID: 1, canRetry: true)
        let second = policy.consume(transitionID: 1, canRetry: true)
        let third = policy.consume(transitionID: 1, canRetry: true)
        #expect(first)
        #expect(!second)
        #expect(!third)

        let nextTransition = policy.consume(transitionID: 2, canRetry: true)
        let repeated = policy.consume(transitionID: 2, canRetry: true)
        #expect(nextTransition)
        #expect(!repeated)
        #expect(policy.lastHandledTransitionID == 2)
    }

    @Test("canRetry == false does not burn the transition")
    func canRetryFalseDoesNotBurn() {
        var policy = ReconnectRetryPolicy()

        let blocked = policy.consume(transitionID: 7, canRetry: false)
        #expect(!blocked)
        #expect(policy.lastHandledTransitionID == nil)

        let allowed = policy.consume(transitionID: 7, canRetry: true)
        let repeated = policy.consume(transitionID: 7, canRetry: true)
        #expect(allowed)
        #expect(!repeated)
    }

    @Test("Reset clears the handled transition")
    func resetClears() {
        var policy = ReconnectRetryPolicy()

        let first = policy.consume(transitionID: 3, canRetry: true)
        #expect(first)

        policy.reset()
        #expect(policy.lastHandledTransitionID == nil)

        let afterReset = policy.consume(transitionID: 3, canRetry: true)
        #expect(afterReset)
    }
}

@Suite("NetworkStatusBannerCopy (UX-03)")
struct NetworkStatusBannerCopyTests {

    @Test("Banner copy is calm and pinned")
    func bannerCopy() {
        #expect(NetworkStatusBannerCopy.offlineTitle == "You're offline")
        #expect(NetworkStatusBannerCopy.onlineTitle == "Back online…")
        #expect(!NetworkStatusBannerCopy.offlineMessage.isEmpty)
        #expect(!NetworkStatusBannerCopy.onlineMessage.isEmpty)
        #expect(!NetworkStatusBannerCopy.offlineAccessibilityLabel.isEmpty)
        #expect(!NetworkStatusBannerCopy.onlineAccessibilityLabel.isEmpty)
    }

    @Test("Banner accessibility identifier matches the naming scheme")
    func bannerAccessibilityID() {
        #expect(NetworkStatusBannerCopy.accessibilityID == "networkStatus.banner")
        #expect(NetworkStatusBannerCopy.offlineSymbol == "wifi.slash")
        #expect(NetworkStatusBannerCopy.onlineSymbol == "wifi")
    }
}
