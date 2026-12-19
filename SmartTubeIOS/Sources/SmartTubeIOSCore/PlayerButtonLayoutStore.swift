import Foundation
import Observation
import os

private let playerButtonLayoutLog = Logger(subsystem: appSubsystem, category: "PlayerButtonLayout")

// MARK: - PlayerControlButton (W12)
//
// One customizable AVPlayer control-bar button. The customizable set is
// deliberately limited to the buttons that live in the two AVPlayer control
// rows: the top-bar trailing cluster (`PlayerView+TopBar.swift`) and the
// bottom transport row (`PlayerView+TransportControls.swift`).
//
// Declaration order IS today's render order (top cluster left-to-right, then
// the bottom row left-to-right), so `defaultOrder == allCases` reproduces the
// pre-W12 layout exactly when nothing is customized.
//
// Deliberately NOT customizable (always visible, no case here):
// - Back (top-left) — the navigation escape hatch out of the player.
// - Title / channel name — identity + channel navigation, not a control.
// - Play/pause and the centre seek-back / seek-forward buttons — the core
//   transport; hiding play/pause would strand the user with no obvious way
//   to resume playback.
// - Progress bar, current/duration time labels, chapter title — timeline,
//   not buttons (the time labels are structural: see `bottomRowItems`).
// - Quick-access pills (speed / quality / audio track / sleep timer) — a
//   separate row in `PlayerView+ControlElements.swift`, outside this slice.
// - tvOS overlay controls — the Siri Remote focus navigator
//   (`TVPlayerControlNavigator`) routes by fixed rows/columns; the layout
//   applies to the iOS/macOS AVPlayer views only and tvOS always renders
//   its existing controls.
// - TOS (embedded YouTube player) controls — embed-bound; Swift cannot
//   show/hide/reorder them. AVPlayer scope only.
public enum PlayerControlButton: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    // Top-bar trailing cluster (today's left-to-right order).
    case pictureInPicture
    case airPlay
    case more
    // Bottom transport row, left of the time labels / spacer.
    case previousVideo
    case previousChapter
    // Bottom transport row, right of the time labels / spacer.
    case nextChapter
    case landscapeLock
    case audioOnly
    case nextVideo

    public var id: String { rawValue }

    /// Today's (default) render order; `allCases` in declaration order.
    public static var defaultOrder: [PlayerControlButton] { allCases }

    /// Human-readable title used by Settings and accessibility labels.
    public var title: String {
        switch self {
        case .pictureInPicture: return "Picture in Picture"
        case .airPlay: return "AirPlay"
        case .more: return "More"
        case .previousVideo: return "Previous video"
        case .previousChapter: return "Previous chapter"
        case .nextChapter: return "Next chapter"
        case .landscapeLock: return "Landscape Lock"
        case .audioOnly: return "Audio Only"
        case .nextVideo: return "Next video"
        }
    }

    /// Which control row renders this button. Reordering never moves a
    /// button between rows — each row renders its own area's subsequence of
    /// the single stored order (see `PlayerButtonLayout.visibleButtons(in:)`).
    public var area: PlayerControlButtonArea {
        switch self {
        case .pictureInPicture, .airPlay, .more: return .topBar
        case .previousVideo, .previousChapter, .nextChapter, .landscapeLock, .audioOnly, .nextVideo:
            return .bottomBar
        }
    }

    /// True for bottom-row buttons that sit right of the time-label segment
    /// in today's layout. The segment is inserted before the first visible
    /// trailing button (see `PlayerButtonLayout.bottomRowItems`).
    public var isBottomTrailing: Bool {
        switch self {
        case .nextChapter, .landscapeLock, .audioOnly, .nextVideo: return true
        case .pictureInPicture, .airPlay, .more, .previousVideo, .previousChapter: return false
        }
    }
}

public enum PlayerControlButtonArea: Sendable {
    case topBar
    case bottomBar
}

// MARK: - PlayerButtonLayout

/// One item of the bottom transport row, in render order. `.timeLabels` is
/// the structural current-time / spacer / duration segment.
public enum PlayerButtonLayoutBottomItem: Equatable, Sendable {
    case button(PlayerControlButton)
    case timeLabels
}

/// User-customized AVPlayer control-bar layout: a single ordered list of
/// button IDs plus the hidden set. Mirrors the W3 watch-action
/// normalization pattern (`AppSettings.WatchPageAction.normalizedOrder`):
/// duplicates dropped (first wins), missing known buttons appended in
/// default relative order — with one strengthening: unknown persisted IDs
/// are dropped per-entry (decoded as raw strings first) instead of failing
/// the whole decode, so a future button removed from the app can never
/// reset the user's surviving preferences.
public struct PlayerButtonLayout: Codable, Sendable, Equatable {
    public private(set) var order: [PlayerControlButton]
    public private(set) var hidden: [PlayerControlButton]

    public init(order: [PlayerControlButton], hidden: [PlayerControlButton]) {
        self.order = Self.normalizedOrder(order)
        self.hidden = Self.normalizedHidden(hidden)
    }

    /// Today's layout: default order, everything visible.
    public static let defaultLayout = PlayerButtonLayout(
        order: PlayerControlButton.defaultOrder, hidden: [])

    private enum CodingKeys: String, CodingKey {
        case order
        case hidden
    }

    /// Lenient decode: each field decodes independently as raw strings;
    /// unknown IDs are dropped, a missing or type-mismatched field falls
    /// back to its default without losing the other field.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawOrder = (try? container.decode([String].self, forKey: .order)) ?? []
        let rawHidden = (try? container.decode([String].self, forKey: .hidden)) ?? []
        order = Self.normalizedOrder(rawOrder.compactMap(PlayerControlButton.init(rawValue:)))
        hidden = Self.normalizedHidden(rawHidden.compactMap(PlayerControlButton.init(rawValue:)))
    }

    // MARK: Normalization (pure)

    /// Drops duplicates, keeping the first occurrence of each button.
    public static func deduplicated(_ buttons: [PlayerControlButton]) -> [PlayerControlButton] {
        var result: [PlayerControlButton] = []
        for button in buttons where !result.contains(button) { result.append(button) }
        return result
    }

    /// Normalizes a requested order into a full permutation: duplicates
    /// dropped (first wins), then any missing known buttons appended in
    /// default relative order.
    public static func normalizedOrder(_ order: [PlayerControlButton]) -> [PlayerControlButton] {
        var result = deduplicated(order)
        for button in PlayerControlButton.allCases where !result.contains(button) {
            result.append(button)
        }
        return result
    }

    /// Deduplicates a hidden set, keeping the first occurrence of each button.
    public static func normalizedHidden(_ hidden: [PlayerControlButton]) -> [PlayerControlButton] {
        deduplicated(hidden)
    }

    // MARK: Derivation (pure)

    /// Visible buttons in their configured global order: normalized order
    /// minus the hidden set.
    public var visibleOrder: [PlayerControlButton] {
        let hiddenSet = Set(hidden)
        return Self.normalizedOrder(order).filter { !hiddenSet.contains($0) }
    }

    /// All buttons (visible and hidden) of one control row, in configured order.
    public func orderedButtons(in area: PlayerControlButtonArea) -> [PlayerControlButton] {
        Self.normalizedOrder(order).filter { $0.area == area }
    }

    /// Visible buttons of one control row, in configured order — the list
    /// the top bar / bottom row iterate when rendering.
    public func visibleButtons(in area: PlayerControlButtonArea) -> [PlayerControlButton] {
        visibleOrder.filter { $0.area == area }
    }

    /// Bottom-row render items: the visible bottom buttons in configured
    /// order, with the time-label segment inserted immediately before the
    /// first visible trailing button (today's position, which is before
    /// `nextChapter`). When no trailing button is visible the segment is
    /// appended after the leading buttons; when no bottom button is
    /// visible it is the only item. When the video has no chapters the
    /// chapter buttons are additionally skipped by the view layer, which
    /// leaves the segment in exactly today's position.
    public var bottomRowItems: [PlayerButtonLayoutBottomItem] {
        let visibleBottom = visibleButtons(in: .bottomBar)
        var items: [PlayerButtonLayoutBottomItem] = []
        var insertedSegment = false
        for button in visibleBottom {
            if button.isBottomTrailing, !insertedSegment {
                items.append(.timeLabels)
                insertedSegment = true
            }
            items.append(.button(button))
        }
        if !insertedSegment { items.append(.timeLabels) }
        return items
    }

    public func isVisible(_ button: PlayerControlButton) -> Bool {
        !hidden.contains(button)
    }
}

// MARK: - PlayerButtonLayoutStore

/// Persists the player's customized control-bar layout locally (own
/// `UserDefaults` key, independent of `AppSettings` — the search-region
/// agent owns that file). Main-actor confined `@Observable` like
/// `HiddenVideoStore` so SwiftUI views reading `layout` re-render when the
/// user reorders/hides buttons in Settings.
@MainActor
@Observable
public final class PlayerButtonLayoutStore {
    public static let shared = PlayerButtonLayoutStore()

    static let defaultsKey = "tufein.playerButtonLayout"

    public private(set) var layout: PlayerButtonLayout

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.layout = Self.load(from: defaults)
    }

    /// Designated initializer for unit testing with an isolated defaults suite.
    public convenience init(suiteName: String) {
        let suiteDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        self.init(defaults: suiteDefaults)
    }

    /// Loads the persisted layout, falling back to today's layout when
    /// nothing is stored or decoding fails outright.
    static func load(from defaults: UserDefaults) -> PlayerButtonLayout {
        guard let data = defaults.data(forKey: defaultsKey),
            let decoded = try? JSONDecoder().decode(PlayerButtonLayout.self, from: data)
        else { return .defaultLayout }
        return decoded
    }

    /// Replaces the layout (normalized) and persists it.
    public func update(_ newLayout: PlayerButtonLayout) {
        layout = PlayerButtonLayout(order: newLayout.order, hidden: newLayout.hidden)
        persist()
    }

    /// Shows or hides one button, preserving its position in the order.
    public func setVisible(_ button: PlayerControlButton, _ visible: Bool) {
        if visible {
            guard layout.hidden.contains(button) else { return }
            layout = PlayerButtonLayout(
                order: layout.order, hidden: layout.hidden.filter { $0 != button })
        } else {
            guard !layout.hidden.contains(button) else { return }
            layout = PlayerButtonLayout(
                order: layout.order, hidden: layout.hidden + [button])
        }
        persist()
    }

    public func isVisible(_ button: PlayerControlButton) -> Bool {
        layout.isVisible(button)
    }

    /// Swaps `button` with its neighbour **in the same control row** in the
    /// given direction (`-1` up/left, `+1` down/right). Buttons never cross
    /// rows: a top-bar button cannot be moved into the bottom row or vice
    /// versa, and a button already at its row's edge does not move. This
    /// matches what Settings offers, so every enabled move button visibly
    /// does something in the player.
    public func move(_ button: PlayerControlButton, by offset: Int) {
        guard offset == -1 || offset == 1 else { return }
        var order = PlayerButtonLayout.normalizedOrder(layout.order)
        guard let index = order.firstIndex(of: button) else { return }
        let neighbourIndex: Int?
        if offset < 0 {
            neighbourIndex = index > 0 ? order[..<index].lastIndex(where: { $0.area == button.area }) : nil
        } else if index + 1 < order.count {
            neighbourIndex = order[(index + 1)...].firstIndex(where: { $0.area == button.area })
        } else {
            neighbourIndex = nil
        }
        guard let neighbourIndex else { return }
        order.swapAt(index, neighbourIndex)
        layout = PlayerButtonLayout(order: order, hidden: layout.hidden)
        persist()
    }

    /// Restores today's order with everything visible and clears the
    /// persisted value.
    public func reset() {
        layout = .defaultLayout
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    // MARK: - Persistence

    private func persist() {
        if layout == .defaultLayout {
            defaults.removeObject(forKey: Self.defaultsKey)
            return
        }
        do {
            let data = try JSONEncoder().encode(layout)
            defaults.set(data, forKey: Self.defaultsKey)
        } catch {
            playerButtonLayoutLog.error(
                "[\(Self.defaultsKey, privacy: .public)] persist failed: \(error.localizedDescription, privacy: .public)"
            )
        }
    }
}
