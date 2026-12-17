import Foundation
import SmartTubeIOSCore
import os

#if canImport(Network)
import Network
#endif

private let networkStatusLog = Logger(subsystem: appSubsystem, category: "NetworkStatus")

// MARK: - NetworkPathSnapshot
//
// Platform-neutral view of one network-path update. `NWPath` is mapped to this
// value at the source boundary so `NetworkStatusMonitor` (and its tests) never
// need to touch the real `NWPathMonitor`.

public struct NetworkPathSnapshot: Equatable, Sendable {
    public let isOnline: Bool
    public let isExpensive: Bool

    public init(isOnline: Bool, isExpensive: Bool = false) {
        self.isOnline = isOnline
        self.isExpensive = isExpensive
    }
}

// MARK: - NetworkPathSource
//
// Injectable seam between `NetworkStatusMonitor` and the platform path monitor.
// Production uses the `NWPathMonitor`-backed source below; unit tests inject a
// fake and drive snapshots directly, so no test ever touches the real monitor
// or the network.

public protocol NetworkPathSource: AnyObject {
    /// Called (from any queue) whenever the platform reports a new path.
    var onUpdate: (@Sendable (NetworkPathSnapshot) -> Void)? { get set }
    func start()
    func stop()
}

#if canImport(Network)
/// `NWPathMonitor`-backed source. A fresh `NWPathMonitor` is created on every
/// `start()` because `cancel()` is terminal — a cancelled monitor cannot be
/// restarted, and the shared monitor is stopped/started as views come and go.
///
/// `@unchecked Sendable`: `onUpdate` is assigned once before `start()` (on the
/// main actor, by `NetworkStatusMonitor`) and `monitor` is only mutated from
/// `start()`/`stop()`; the path handler itself only reads `onUpdate`.
final class NWPathNetworkPathSource: NetworkPathSource, @unchecked Sendable {
    var onUpdate: (@Sendable (NetworkPathSnapshot) -> Void)?

    private var monitor: NWPathMonitor?

    func start() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        self.monitor = monitor
        // `NWPathMonitor.start(queue:)` requires a dispatch queue; `.main` keeps
        // handler delivery on the main queue, from where the monitor hops to the
        // main actor. This is the framework's required executor, not app-level
        // async dispatch (which uses Swift concurrency throughout).
        monitor.pathUpdateHandler = { [weak self] path in
            self?.onUpdate?(
                NetworkPathSnapshot(
                    isOnline: path.status == .satisfied,
                    isExpensive: path.isExpensive
                ))
        }
        monitor.start(queue: .main)
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
    }
}
#endif

// MARK: - NetworkStatusMonitor
//
// `@MainActor @Observable` network state for the UI layer (S3 / PL-01 slice /
// UX-03). Knows whether the device is online, whether the current connection
// is expensive, and posts `didBecomeAvailableNotificationName` exactly on
// offline → online transitions so other layers can auto-retry once.
//
// The shared instance is reference-counted: every visible feed surface calls
// `start()` on appear and `stop()` on disappear, and the underlying platform
// monitor runs only while at least one surface is visible. Extra `stop()`
// calls are no-ops, so overlapping views cannot over-release it.

@MainActor
@Observable
public final class NetworkStatusMonitor {

    /// Literal notification name posted on each offline → online transition.
    /// Another workstream defines the typed Core name for the same string; this
    /// type-local constant keeps the wire value in exactly one place here.
    public static let didBecomeAvailableNotificationName = Notification.Name(
        "com.tufein.networkDidBecomeAvailable"
    )

    public static let shared = NetworkStatusMonitor()

    /// Optimistically `true` until the first real path update arrives, so launch
    /// never flashes an offline banner before the platform has reported.
    public private(set) var isOnline: Bool
    public private(set) var isExpensive: Bool
    /// `true` while at least one `start()` reference is outstanding.
    public private(set) var isMonitoring: Bool = false
    /// Monotonic count of offline → online transitions observed so far. Views
    /// key their retry-once policy to this value.
    public private(set) var onlineTransitionCount: Int = 0

    public var statusDescription: String {
        if !isOnline { return "Offline" }
        return isExpensive ? "Online (expensive connection)" : "Online"
    }

    @ObservationIgnored private let notificationCenter: NotificationCenter
    @ObservationIgnored private let pathSource: (any NetworkPathSource)?
    @ObservationIgnored private var startCount = 0

    /// - Parameter pathSource: injectable update seam. `nil` selects the
    ///   platform `NWPathMonitor` source (or no source where the Network
    ///   framework is unavailable).
    public init(
        notificationCenter: NotificationCenter = .default,
        pathSource: (any NetworkPathSource)? = nil,
        initialIsOnline: Bool = true,
        initialIsExpensive: Bool = false
    ) {
        self.notificationCenter = notificationCenter
        self.pathSource = pathSource ?? Self.makePlatformPathSource()
        self.isOnline = initialIsOnline
        self.isExpensive = initialIsExpensive
        wirePathSource()
    }

    private static func makePlatformPathSource() -> (any NetworkPathSource)? {
        #if canImport(Network)
        NWPathNetworkPathSource()
        #else
        nil
        #endif
    }

    private func wirePathSource() {
        pathSource?.onUpdate = { [weak self] snapshot in
            Task { @MainActor in
                self?.applyPathUpdate(snapshot)
            }
        }
    }

    // MARK: - Lifecycle (reference-counted, idempotent)

    /// Records a new interested surface. The underlying platform monitor is
    /// started only on the first reference; further calls are no-ops beyond
    /// balancing a later `stop()`.
    public func start() {
        startCount += 1
        guard !isMonitoring else { return }
        isMonitoring = true
        pathSource?.start()
        networkStatusLog.notice("monitoring started")
    }

    /// Releases one surface's reference. The underlying platform monitor is
    /// stopped when the last reference goes away; extra calls are no-ops.
    public func stop() {
        guard startCount > 0 else { return }
        startCount -= 1
        guard startCount == 0 else { return }
        isMonitoring = false
        pathSource?.stop()
        networkStatusLog.notice("monitoring stopped")
    }

    // MARK: - Update seam

    /// Applies one path snapshot. Posts
    /// `didBecomeAvailableNotificationName` exactly when the state moves from
    /// offline to online — online → online updates (interface hops, expense
    /// changes) never re-post.
    ///
    /// Internal (not private) so unit tests can drive deterministic transitions
    /// without the real `NWPathMonitor`.
    func applyPathUpdate(_ snapshot: NetworkPathSnapshot) {
        let wasOnline = isOnline
        isOnline = snapshot.isOnline
        isExpensive = snapshot.isExpensive

        guard wasOnline != isOnline else { return }
        if isOnline {
            onlineTransitionCount += 1
            networkStatusLog.notice("network became available")
            notificationCenter.post(name: Self.didBecomeAvailableNotificationName, object: self)
        } else {
            networkStatusLog.notice("network became unavailable")
        }
    }
}

// MARK: - ReconnectRetryPolicy
//
// Pure retry-once policy keyed to `NetworkStatusMonitor.onlineTransitionCount`.
// Each view owns one instance; `consume(transitionID:canRetry:)` returns
// `true` at most once per transition ID, so an offline → online flap triggers
// exactly one feed retry and never a retry loop. A call with `canRetry == false`
// does not burn the transition.

public struct ReconnectRetryPolicy: Equatable, Sendable {
    public private(set) var lastHandledTransitionID: Int?

    public init() {
        lastHandledTransitionID = nil
    }

    /// Consumes `transitionID` and returns whether the caller should retry now.
    ///
    /// - Parameters:
    ///   - transitionID: the monitor's `onlineTransitionCount` at the transition.
    ///   - canRetry: surface-specific guard (e.g. a query exists, no load is
    ///     already in flight, there is an error or empty content to recover).
    @discardableResult
    public mutating func consume(transitionID: Int, canRetry: Bool) -> Bool {
        guard canRetry, lastHandledTransitionID != transitionID else { return false }
        lastHandledTransitionID = transitionID
        return true
    }

    public mutating func reset() {
        lastHandledTransitionID = nil
    }
}
