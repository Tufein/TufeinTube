import SmartTubeIOSCore
import SwiftUI

// MARK: - SubscriptionGroupsManageView (W12)
//
// Manage named channel groups (create / rename / delete, toggle channels
// in and out) for the Subscriptions filter chips in HomeView. Presented
// as a sheet from the Subscriptions section; groups themselves live in
// SubscriptionGroupsStore (Core). The `channels` list is supplied by
// HomeView (subscribed channels already in scope) — this view never
// fetches.
//
// NEW accessibility identifiers (literals, flagged for registration in
// AccessibilityID by the integrator — AccessibilityID.swift is outside
// this task's file scope):
//   subscriptionGroups.createButton, subscriptionGroups.newGroupField,
//   subscriptionGroups.groupRow.<groupId>, subscriptionGroups.renameButton.<groupId>,
//   subscriptionGroups.channelRow.<channelId>, home.subscriptionGroupsManageButton

struct SubscriptionGroupsManageView: View {
    /// Subscribed channels available to toggle, sorted by title.
    let channels: [(id: String, title: String)]

    @State private var store: SubscriptionGroupsStore
    @State private var selectedGroupID: String?
    @State private var newGroupName = ""
    @State private var renameGroupID: String?
    @State private var renameDraft = ""
    @State private var groupPendingDeletion: SubscriptionChannelGroup?
    @Environment(\.dismiss) private var dismiss

    init(channels: [(id: String, title: String)], store: SubscriptionGroupsStore = .shared) {
        self.channels = channels
        _store = State(initialValue: store)
        _selectedGroupID = State(initialValue: store.groups.first?.id)
    }

    private var selectedGroup: SubscriptionChannelGroup? {
        guard let selectedGroupID else { return store.groups.first }
        return store.group(id: selectedGroupID) ?? store.groups.first
    }

    var body: some View {
        NavigationStack {
            List {
                createSection
                groupsSection
                channelsSection
            }
            .navigationTitle("Channel groups")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .frame(minHeight: DesignTokens.Layout.minTapTarget)
                }
            }
        }
        .alert(
            "Rename group",
            isPresented: Binding(
                get: { renameGroupID != nil },
                set: { if !$0 { renameGroupID = nil } }
            )
        ) {
            TextField("Group name", text: $renameDraft)
            Button("Cancel", role: .cancel) { renameGroupID = nil }
            Button("Save") {
                if let renameGroupID {
                    store.renameGroup(id: renameGroupID, name: renameDraft)
                }
                renameGroupID = nil
            }
        }
        .alert(
            "Delete group?",
            isPresented: Binding(
                get: { groupPendingDeletion != nil },
                set: { if !$0 { groupPendingDeletion = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) { groupPendingDeletion = nil }
            Button("Delete", role: .destructive) {
                if let groupPendingDeletion {
                    store.deleteGroup(id: groupPendingDeletion.id)
                    if selectedGroupID == groupPendingDeletion.id {
                        selectedGroupID = store.groups.first?.id
                    }
                }
                groupPendingDeletion = nil
            }
        } message: {
            if let groupPendingDeletion {
                Text("“\(groupPendingDeletion.name)” and its channel picks will be removed. Videos are not affected.")
            }
        }
        .accessibilityIdentifier("subscriptionGroups.manageView")
    }

    // MARK: - Sections

    private var createSection: some View {
        Section {
            HStack(spacing: 12) {
                TextField("New group name", text: $newGroupName)
                    .accessibilityIdentifier("subscriptionGroups.newGroupField")
                Button("Create") {
                    if let group = store.createGroup(name: newGroupName) {
                        selectedGroupID = group.id
                        newGroupName = ""
                    }
                }
                .disabled(newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("subscriptionGroups.createButton")
            }
            .frame(minHeight: DesignTokens.Layout.minTapTarget)
        }
    }

    private var groupsSection: some View {
        Section {
            if store.groups.isEmpty {
                Text(
                    channels.isEmpty
                        ? "Follow channels, then create a group for them."
                        : "No groups yet. Name one above, then pick its channels below."
                )
                .font(DesignTokens.Typography.subheadline)
                .foregroundStyle(.secondary)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
            } else {
                ForEach(store.groups) { group in
                    groupRow(group)
                        .accessibilityIdentifier("subscriptionGroups.groupRow.\(group.id)")
                }
            }
        } header: {
            Text("Groups")
        }
    }

    @ViewBuilder
    private var channelsSection: some View {
        if let group = selectedGroup {
            Section {
                if channels.isEmpty {
                    Text("No subscribed channels to add yet.")
                        .font(DesignTokens.Typography.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(minHeight: DesignTokens.Layout.minTapTarget)
                } else {
                    ForEach(channels, id: \.id) { channel in
                        channelRow(channel, in: group)
                    }
                }
            } header: {
                Text("Channels in \(group.name)")
            } footer: {
                Text("Channels can belong to several groups. “All Channels” always shows everything.")
            }
        }
    }

    // MARK: - Rows

    private func groupRow(_ group: SubscriptionChannelGroup) -> some View {
        let isSelected = selectedGroup?.id == group.id
        return HStack(spacing: 12) {
            Button {
                selectedGroupID = group.id
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "folder")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.name)
                            .font(DesignTokens.Typography.subheadlineSemibold)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text("\(group.channelIds.count) channel\(group.channelIds.count == 1 ? "" : "s")")
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if isSelected {
                        Image(systemName: AppSymbol.checkmark)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(group.name)
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])

            Button {
                renameGroupID = group.id
                renameDraft = group.name
            } label: {
                Image(systemName: "pencil")
                    .frame(width: DesignTokens.Layout.minTapTarget, height: DesignTokens.Layout.minTapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Rename \(group.name)")
            .accessibilityIdentifier("subscriptionGroups.renameButton.\(group.id)")

            #if os(tvOS)
            Button(role: .destructive) {
                groupPendingDeletion = group
            } label: {
                Image(systemName: "trash")
                    .frame(width: DesignTokens.Layout.minTapTarget, height: DesignTokens.Layout.minTapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete \(group.name)")
            .accessibilityIdentifier("subscriptionGroups.deleteButton.\(group.id)")
            #endif
        }
        #if os(iOS) || os(macOS)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                groupPendingDeletion = group
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        #endif
    }

    private func channelRow(_ channel: (id: String, title: String), in group: SubscriptionChannelGroup) -> some View {
        let isMember = group.contains(channelId: channel.id)
        return Button {
            store.toggleChannel(channel.id, inGroupID: group.id)
        } label: {
            HStack(spacing: 12) {
                Text(channel.title.isEmpty ? channel.id : channel.title)
                    .font(DesignTokens.Typography.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: isMember ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isMember ? Color.secondary : Color.secondary.opacity(0.5))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: DesignTokens.Layout.minTapTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(channel.title.isEmpty ? channel.id : channel.title)
        .accessibilityAddTraits(isMember ? [.isSelected] : [])
        .accessibilityIdentifier("subscriptionGroups.channelRow.\(channel.id)")
    }
}
