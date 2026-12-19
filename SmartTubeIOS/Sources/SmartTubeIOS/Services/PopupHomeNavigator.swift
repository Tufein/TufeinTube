import Foundation
import SmartTubeIOSCore
import os

private let popupNavigationLog = Logger(subsystem: appSubsystem, category: "PopupNavigation")

// MARK: - PopupHomeDedupePolicy
//
// Pure "exactly once per swipe release" decision for `PopupHomeNavigator`.
//
// The policy remembers the time of the last actual post and a monotonic
// `generation` counter (one increment per actual post). A call at `now`
// posts iff no post has happened yet or at least `window` seconds have
// elapsed since the last *actual* post; coalesced calls do not extend the
// window. Times are plain `TimeInterval` values from an injected monotonic
// clock (production: `ProcessInfo.processInfo.systemUptime`), so tests
// drive the policy with fake clock values — no sleeps, no wall clock.
//
// A `now` earlier than the last post (impossible for a monotonic clock)
// is treated as inside the window: it coalesces and leaves the recorded
// post time untouched.

public struct PopupHomeDedupePolicy: Equatable, Sendable {
    /// Default coalescing window (seconds). At least one second: every
    /// duplicate fire belonging to one swipe release (gesture handler,
    /// PiP-start callback, lifecycle coupling) lands well inside it.
    public static let defaultWindow: TimeInterval = 1

    public let window: TimeInterval
    /// Injected-clock time of the last actual post, `nil` before the first.
    public private(set) var lastPostedAt: TimeInterval?
    /// Number of actual posts decided so far.
    public private(set) var generation: Int = 0

    public init(window: TimeInterval = PopupHomeDedupePolicy.defaultWindow) {
        self.window = window
    }

    /// Records an attempted navigation at `now` and returns whether the
    /// caller should actually post.
    @discardableResult
    public mutating func shouldPost(at now: TimeInterval) -> Bool {
        if let lastPostedAt, now - lastPostedAt < window {
            return false
        }
        lastPostedAt = now
        generation += 1
        return true
    }
}

// MARK: - PopupHomeNavigator
//
// Shared go-Home helper for successful pop-up (PiP / mini fallback)
// swipe-down releases — W9 §1: "de app selecteert de Home-tab (bestaande
// smartTubeOpenSection-route; HomeView kiest zelf zijn sectie)".
//
// CALL CONTRACT (for the TOS and AVPlayer agents):
// - Call `PopupHomeNavigator.shared.goHome(source:)` AFTER `minimize()`
//   for the release — i.e. only once the pop-up has started (PiP) or the
//   mini fallback is on screen — and exactly once per successful
//   swipe-down release (threshold met). The gesture policy
//   (`GesturePolicy` / `PopupStartDecision`) stays the source of truth
//   for whether a release succeeded; this helper is not gesture policy.
// - NEVER call on spring-back (release below threshold), on a failed or
//   cancelled gesture, or for an already-active PiP. Shorts never calls.
// - goHome posts the identical route AppEntry.handleOpenURL posts for a
//   `.section` deep link: name `.smartTubeOpenSection`, userInfo
//   `["section": BrowseSection.SectionType.home.rawValue]`, object nil.
//   MainTabView (RootView) switches `selectedTab` to `.home` and HomeView
//   picks the `.home` section itself. No new notification name is minted.
// - Dedupe: production callers use the shared instance, so duplicate
//   fires for the same release (from either player, or from a player
//   plus its lifecycle coupling) coalesce into one post within
//   `PopupHomeDedupePolicy.defaultWindow` (1s, monotonic clock). A later
//   genuine release after the window posts again. Inject a dedicated
//   instance only in tests.
// - `@MainActor`: call from the main actor, like the player view models
//   and views that own the release paths. Receivers are iOS-only today
//   (RootView/HomeView `#if os(iOS)`), so the post is a no-op elsewhere.

@MainActor
public final class PopupHomeNavigator {

    /// Which player surface completed the pop-up release; log attribution.
    public enum Source: String, Sendable {
        case tos
        case avPlayer
    }

    /// Production instance: one process-wide dedupe window across both
    /// players. Tests inject their own instance with a fake center/clock.
    public static let shared = PopupHomeNavigator()

    private let notificationCenter: NotificationCenter
    private let now: @Sendable () -> TimeInterval
    private var dedupePolicy: PopupHomeDedupePolicy

    /// Number of actual posts so far (the dedupe generation).
    public var generation: Int { dedupePolicy.generation }

    /// - Parameters:
    ///   - notificationCenter: poster seam; `.default` in production.
    ///   - now: monotonic clock in seconds; `systemUptime` in production.
    ///   - dedupeWindow: coalescing window, default
    ///     `PopupHomeDedupePolicy.defaultWindow` (1s).
    public init(
        notificationCenter: NotificationCenter = .default,
        now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        dedupeWindow: TimeInterval = PopupHomeDedupePolicy.defaultWindow
    ) {
        self.notificationCenter = notificationCenter
        self.now = now
        self.dedupePolicy = PopupHomeDedupePolicy(window: dedupeWindow)
    }

    /// Navigates Home via the existing section route, at most once per
    /// dedupe window. Returns whether a notification was actually posted
    /// (false when coalesced into the current release's window).
    @discardableResult
    public func goHome(source: Source) -> Bool {
        guard dedupePolicy.shouldPost(at: now()) else { return false }
        notificationCenter.post(
            name: .smartTubeOpenSection,
            object: nil,
            userInfo: ["section": BrowseSection.SectionType.home.rawValue]
        )
        let generation = dedupePolicy.generation
        popupNavigationLog.notice(
            "goHome posted source=\(source.rawValue, privacy: .public) generation=\(generation, privacy: .public)"
        )
        return true
    }
}
