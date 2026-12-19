import Foundation
import Observation
import os

private let subscriptionGroupsLog = Logger(subsystem: appSubsystem, category: "SubscriptionGroupsStore")

// MARK: - SubscriptionChannelGroup (W12)
//
// A named, local group of subscribed channels (NewPipe channel groups /
// LibreTube Subscription Groups). Groups are account-independent: they
// store channel IDs only and persist on-device.

public struct SubscriptionChannelGroup: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public var name: String
    /// Channel IDs in insertion order, deduplicated. A channel may belong
    /// to any number of groups (groups overlap additively).
    public var channelIds: [String]

    public init(id: String = UUID().uuidString, name: String, channelIds: [String] = []) {
        self.id = id
        self.name = name
        self.channelIds = Self.deduped(channelIds)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, channelIds
    }

    /// Migration-safe decoding: missing fields fall back to defaults and
    /// stored duplicate channel IDs are collapsed, so older/hand-edited
    /// payloads decode instead of failing the whole store load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        let stored = try container.decodeIfPresent([String].self, forKey: .channelIds) ?? []
        self.channelIds = Self.deduped(stored.filter { !$0.isEmpty })
    }

    static func deduped(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Membership as a set, for feed filtering.
    public var channelIDSet: Set<String> { Set(channelIds) }

    public func contains(channelId: String) -> Bool {
        channelIds.contains(channelId)
    }
}

// MARK: - SubscriptionFeedFilter (W12)
//
// View-local feed-filter derivation for the Subscriptions section.
// `.all` is the default pseudo-group: it matches every video. Selecting a
// `channel` reproduces the pre-W12 single-channel filter (#62); selecting
// a `group` filters to that group's channels, resolved live from the
// current groups so membership edits take effect immediately.

public enum SubscriptionFeedFilter: Equatable, Hashable, Sendable {
    case all
    case channel(id: String)
    case group(id: String)

    /// The selected single channel ID, if a channel filter is active.
    public var channelID: String? {
        if case .channel(let id) = self { return id }
        return nil
    }

    /// The selected group ID, if a group filter is active.
    public var groupID: String? {
        if case .group(let id) = self { return id }
        return nil
    }

    /// Channel-ID set to filter by, or nil for "no filtering" (`.all`).
    /// A group that no longer exists (or is empty) resolves to the empty
    /// set — filter to nothing — rather than silently widening to all.
    public static func resolvedChannelIDs(
        filter: SubscriptionFeedFilter,
        groups: [SubscriptionChannelGroup]
    ) -> Set<String>? {
        switch filter {
        case .all:
            return nil
        case .channel(let id):
            return [id]
        case .group(let id):
            return groups.first { $0.id == id }?.channelIDSet ?? []
        }
    }

    /// Subscribed channel IDs that belong to no group. Groups are additive
    /// filters, so this is a derivation helper (e.g. for a future
    /// "Ungrouped" pseudo-group chip), not a filter applied by default.
    public static func ungroupedChannelIDs(
        subscribedChannelIDs: [String],
        groups: [SubscriptionChannelGroup]
    ) -> Set<String> {
        let grouped = Set(groups.flatMap(\.channelIds))
        return Set(subscribedChannelIDs).subtracting(grouped)
    }
}

// MARK: - SubscriptionGroupsStore (W12)
//
// Persists channel groups on-device in UserDefaults as JSON, following the
// HiddenVideoStore pattern (`@MainActor @Observable`, injectable defaults
// suite) rather than the actor stores, because SwiftUI views read and
// mutate groups synchronously from the Subscriptions filter bar.
//
// There is deliberately no cap on group count or membership size.

@MainActor
@Observable
public final class SubscriptionGroupsStore {

    // MARK: - Singleton

    public static let shared = SubscriptionGroupsStore()

    // MARK: - Storage

    static let defaultsKey = "tufein.subscriptionGroups.v1"

    /// All groups, in creation order.
    public private(set) var groups: [SubscriptionChannelGroup] = []

    private let defaults: UserDefaults

    // MARK: - Init

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.defaultsKey),
            let decoded = try? JSONDecoder().decode([SubscriptionChannelGroup].self, from: data)
        {
            self.groups = decoded
        }
    }

    /// Designated initializer for unit testing with an isolated suite.
    public convenience init(suiteName: String) {
        let suiteDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        self.init(defaults: suiteDefaults)
    }

    // MARK: - Queries

    public func group(id: String) -> SubscriptionChannelGroup? {
        groups.first { $0.id == id }
    }

    public func channelIDs(forGroupID groupID: String) -> Set<String> {
        group(id: groupID)?.channelIDSet ?? []
    }

    public func contains(channelId: String, inGroupID groupID: String) -> Bool {
        group(id: groupID)?.contains(channelId: channelId) ?? false
    }

    // MARK: - Mutations

    /// Creates a group. The name is trimmed; an empty-after-trim name is
    /// rejected (returns nil). Duplicate names are allowed — IDs differ.
    @discardableResult
    public func createGroup(name: String) -> SubscriptionChannelGroup? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let group = SubscriptionChannelGroup(name: trimmed)
        groups.append(group)
        persist()
        return group
    }

    /// Renames a group. Empty-after-trim names and unknown IDs are no-ops.
    @discardableResult
    public func renameGroup(id: String, name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = groups.firstIndex(where: { $0.id == id }) else { return false }
        groups[index].name = trimmed
        persist()
        return true
    }

    /// Deletes a group. Unknown IDs are no-ops.
    public func deleteGroup(id: String) {
        let originalCount = groups.count
        groups.removeAll { $0.id == id }
        if groups.count != originalCount { persist() }
    }

    /// Adds a channel to a group. Idempotent; unknown groups and empty
    /// channel IDs are no-ops. A channel may be in multiple groups.
    public func addChannel(_ channelId: String, toGroupID groupID: String) {
        guard !channelId.isEmpty,
            let index = groups.firstIndex(where: { $0.id == groupID }),
            !groups[index].channelIds.contains(channelId)
        else { return }
        groups[index].channelIds.append(channelId)
        persist()
    }

    /// Removes a channel from a group. No-op if not a member.
    public func removeChannel(_ channelId: String, fromGroupID groupID: String) {
        guard let index = groups.firstIndex(where: { $0.id == groupID }),
            groups[index].channelIds.contains(channelId)
        else { return }
        groups[index].channelIds.removeAll { $0 == channelId }
        persist()
    }

    /// Toggles membership (manage-sheet checkmark rows).
    public func toggleChannel(_ channelId: String, inGroupID groupID: String) {
        if contains(channelId: channelId, inGroupID: groupID) {
            removeChannel(channelId, fromGroupID: groupID)
        } else {
            addChannel(channelId, toGroupID: groupID)
        }
    }

    // MARK: - Persistence

    private func persist() {
        do {
            let data = try JSONEncoder().encode(groups)
            defaults.set(data, forKey: Self.defaultsKey)
        } catch {
            // Groups remain usable in-memory; only durability is lost.
            subscriptionGroupsLog.error(
                "[\(Self.defaultsKey, privacy: .public)] persist failed: \(error.localizedDescription, privacy: .public)"
            )
        }
    }
}
