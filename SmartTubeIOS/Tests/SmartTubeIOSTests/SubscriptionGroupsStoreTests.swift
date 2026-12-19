import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - SubscriptionGroupsStoreTests (W12)
//
// Covers the channel-groups store (CRUD, dedupe, no caps, persistence
// round-trip, migration-safe decode) and the pure SubscriptionFeedFilter
// set derivation used by HomeView's Subscriptions filter. Isolated
// UserDefaults suites only — no network, no sleeps.

private func makeGroupsDefaults() -> (suiteName: String, defaults: UserDefaults) {
    let suiteName = "subscription-groups-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName) ?? .standard
    return (suiteName, defaults)
}

// MARK: - Store CRUD + persistence

@Suite("SubscriptionGroupsStore", .serialized)
@MainActor
struct SubscriptionGroupsStoreTests {

    @Test("create trims names, rejects empty names, allows duplicate names")
    func createSemantics() {
        let (suiteName, defaults) = makeGroupsDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SubscriptionGroupsStore(defaults: defaults)
        #expect(store.createGroup(name: "   ") == nil)
        #expect(store.createGroup(name: "") == nil)
        #expect(store.groups.isEmpty)

        let first = store.createGroup(name: "  Tech  ")
        let second = store.createGroup(name: "Tech")  // duplicate name, distinct ID
        #expect(first?.name == "Tech")
        #expect(second?.name == "Tech")
        #expect(first?.id != second?.id)
        #expect(store.groups.count == 2)
    }

    @Test("rename trims and rejects empty names and unknown IDs")
    func renameSemantics() throws {
        let (suiteName, defaults) = makeGroupsDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SubscriptionGroupsStore(defaults: defaults)
        let group = try #require(store.createGroup(name: "Old"))
        #expect(store.renameGroup(id: group.id, name: "  New Name ") == true)
        #expect(store.group(id: group.id)?.name == "New Name")
        #expect(store.renameGroup(id: group.id, name: "   ") == false)
        #expect(store.group(id: group.id)?.name == "New Name")
        #expect(store.renameGroup(id: "missing", name: "Nope") == false)
    }

    @Test("add/remove/toggle membership dedupes and allows multi-group membership")
    func membershipSemantics() throws {
        let (suiteName, defaults) = makeGroupsDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SubscriptionGroupsStore(defaults: defaults)
        let groupA = try #require(store.createGroup(name: "A"))
        let groupB = try #require(store.createGroup(name: "B"))

        store.addChannel("ch1", toGroupID: groupA.id)
        store.addChannel("ch1", toGroupID: groupA.id)  // duplicate add is a no-op
        store.addChannel("ch2", toGroupID: groupA.id)
        store.addChannel("ch1", toGroupID: groupB.id)  // same channel in another group
        store.addChannel("", toGroupID: groupA.id)  // empty ID ignored
        store.addChannel("chX", toGroupID: "missing")  // unknown group ignored

        #expect(store.group(id: groupA.id)?.channelIds == ["ch1", "ch2"])
        #expect(store.group(id: groupB.id)?.channelIds == ["ch1"])
        #expect(store.contains(channelId: "ch1", inGroupID: groupA.id))
        #expect(store.channelIDs(forGroupID: groupA.id) == ["ch1", "ch2"])
        #expect(store.channelIDs(forGroupID: "missing").isEmpty)

        store.toggleChannel("ch2", inGroupID: groupA.id)
        #expect(store.group(id: groupA.id)?.channelIds == ["ch1"])
        store.toggleChannel("ch2", inGroupID: groupA.id)
        #expect(store.group(id: groupA.id)?.channelIds == ["ch1", "ch2"])

        store.removeChannel("ch1", fromGroupID: groupA.id)
        store.removeChannel("ch1", fromGroupID: groupA.id)  // second removal is a no-op
        #expect(store.group(id: groupA.id)?.channelIds == ["ch2"])
        #expect(store.group(id: groupB.id)?.channelIds == ["ch1"])  // other group untouched
    }

    @Test("delete removes only the targeted group")
    func deleteSemantics() throws {
        let (suiteName, defaults) = makeGroupsDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SubscriptionGroupsStore(defaults: defaults)
        let groupA = try #require(store.createGroup(name: "A"))
        store.createGroup(name: "B")
        store.deleteGroup(id: groupA.id)
        store.deleteGroup(id: "missing")  // no-op, no crash
        #expect(store.groups.map(\.name) == ["B"])
        #expect(store.group(id: groupA.id) == nil)
    }

    @Test("groups and membership persist across a reloaded store (defaults and suiteName)")
    func persistenceRoundTrip() throws {
        let (suiteName, defaults) = makeGroupsDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SubscriptionGroupsStore(defaults: defaults)
        let group = try #require(store.createGroup(name: "News"))
        store.addChannel("ch1", toGroupID: group.id)
        store.addChannel("ch2", toGroupID: group.id)

        let reloaded = SubscriptionGroupsStore(defaults: defaults)
        #expect(reloaded.groups == store.groups)
        #expect(reloaded.group(id: group.id)?.channelIds == ["ch1", "ch2"])

        let suiteStore = SubscriptionGroupsStore(suiteName: suiteName)
        #expect(suiteStore.groups == store.groups)
    }

    @Test("no caps on group count or membership size")
    func capFree() {
        let (suiteName, defaults) = makeGroupsDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SubscriptionGroupsStore(defaults: defaults)
        for index in 0..<60 {
            store.createGroup(name: "Group \(index)")
        }
        #expect(store.groups.count == 60)

        let group = store.groups[0]
        for index in 0..<200 {
            store.addChannel("ch\(index)", toGroupID: group.id)
        }
        #expect(store.group(id: group.id)?.channelIds.count == 200)
        #expect(SubscriptionGroupsStore(defaults: defaults).groups.first?.channelIds.count == 200)
    }

    @Test("corrupt stored data decodes to an empty store instead of crashing")
    func corruptDataFallsBackToEmpty() {
        let (suiteName, defaults) = makeGroupsDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(Data("not json".utf8), forKey: SubscriptionGroupsStore.defaultsKey)
        let store = SubscriptionGroupsStore(defaults: defaults)
        #expect(store.groups.isEmpty)
        // And the store stays usable afterwards.
        #expect(store.createGroup(name: "Fresh") != nil)
        #expect(SubscriptionGroupsStore(defaults: defaults).groups.map(\.name) == ["Fresh"])
    }

    @Test("migration-safe decode tolerates missing fields and stored duplicates")
    func migrationSafeDecode() throws {
        let (suiteName, defaults) = makeGroupsDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Legacy/hand-shaped payload: one group missing `name`, one missing
        // `channelIds`, duplicates and an empty ID in the stored list.
        let json = """
            [
              {"id": "g1", "channelIds": ["ch1", "ch1", "", "ch2"]},
              {"id": "g2", "name": "Named"},
              {"name": "No ID", "channelIds": []}
            ]
            """
        defaults.set(Data(json.utf8), forKey: SubscriptionGroupsStore.defaultsKey)

        let store = SubscriptionGroupsStore(defaults: defaults)
        #expect(store.groups.count == 3)
        #expect(store.group(id: "g1")?.name.isEmpty == true)
        #expect(store.group(id: "g1")?.channelIds == ["ch1", "ch2"])
        #expect(store.group(id: "g2")?.channelIds == [])
        #expect(store.groups.contains { $0.name == "No ID" && !$0.id.isEmpty })
    }
}

// MARK: - SubscriptionFeedFilter derivation (pure)

@Suite("SubscriptionFeedFilter (W12)")
struct SubscriptionFeedFilterTests {

    private func sampleGroups() -> [SubscriptionChannelGroup] {
        [
            SubscriptionChannelGroup(id: "g1", name: "Tech", channelIds: ["ch1", "ch2"]),
            SubscriptionChannelGroup(id: "g2", name: "Empty", channelIds: []),
        ]
    }

    @Test("All resolves to nil (no filtering), channel to its singleton set")
    func allAndChannelResolution() {
        let groups = sampleGroups()
        #expect(SubscriptionFeedFilter.resolvedChannelIDs(filter: .all, groups: groups) == nil)
        #expect(SubscriptionFeedFilter.resolvedChannelIDs(filter: .channel(id: "ch9"), groups: groups) == ["ch9"])
        #expect(SubscriptionFeedFilter.channel(id: "ch9").channelID == "ch9")
        #expect(SubscriptionFeedFilter.channel(id: "ch9").groupID == nil)
    }

    @Test("group resolves to its live membership; empty/missing groups resolve to the empty set")
    func groupResolution() {
        let groups = sampleGroups()
        #expect(SubscriptionFeedFilter.resolvedChannelIDs(filter: .group(id: "g1"), groups: groups) == ["ch1", "ch2"])
        #expect(SubscriptionFeedFilter.resolvedChannelIDs(filter: .group(id: "g2"), groups: groups) == Set<String>())
        #expect(
            SubscriptionFeedFilter.resolvedChannelIDs(filter: .group(id: "deleted"), groups: groups) == Set<String>())
        #expect(SubscriptionFeedFilter.group(id: "g1").groupID == "g1")
        #expect(SubscriptionFeedFilter.group(id: "g1").channelID == nil)
    }

    @Test("ungrouped derivation subtracts every group's membership")
    func ungroupedDerivation() {
        let groups = sampleGroups()
        let ungrouped = SubscriptionFeedFilter.ungroupedChannelIDs(
            subscribedChannelIDs: ["ch1", "ch2", "ch3", "ch4"], groups: groups)
        #expect(ungrouped == ["ch3", "ch4"])
        #expect(SubscriptionFeedFilter.ungroupedChannelIDs(subscribedChannelIDs: [], groups: groups).isEmpty)
        #expect(
            SubscriptionFeedFilter.ungroupedChannelIDs(subscribedChannelIDs: ["ch1"], groups: []) == ["ch1"])
    }

    @Test("membership-derived filter keeps only matching videos, nil channelId never matches")
    func filterApplication() {
        // Mirrors HomeView: keep videos whose channelId is in the resolved set.
        func apply(_ filter: SubscriptionFeedFilter, groups: [SubscriptionChannelGroup], to videos: [Video]) -> [Video]
        {
            guard let ids = SubscriptionFeedFilter.resolvedChannelIDs(filter: filter, groups: groups) else {
                return videos
            }
            return videos.filter { ids.contains($0.channelId ?? "") }
        }

        let videos = [
            Video(id: "v1", title: "v1", channelTitle: "One", channelId: "ch1"),
            Video(id: "v2", title: "v2", channelTitle: "Two", channelId: "ch2"),
            Video(id: "v3", title: "v3", channelTitle: "Three", channelId: "ch3"),
            Video(id: "v4", title: "v4", channelTitle: "Unknown", channelId: nil),
        ]
        let groups = sampleGroups()
        #expect(apply(.all, groups: groups, to: videos).map(\.id) == ["v1", "v2", "v3", "v4"])
        #expect(apply(.group(id: "g1"), groups: groups, to: videos).map(\.id) == ["v1", "v2"])
        #expect(apply(.group(id: "g2"), groups: groups, to: videos).isEmpty)
        #expect(apply(.channel(id: "ch3"), groups: groups, to: videos).map(\.id) == ["v3"])
    }
}
