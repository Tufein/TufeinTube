import SmartTubeIOSCore
import SwiftUI

// MARK: - ChannelSwitcherView
//
// Lists the signed-in account's channels (primary + Brand Accounts) and switches the
// active one. Feed view models reload on `.activeChannelDidChange`.

struct ChannelSwitcherView: View {
    @Environment(AuthService.self) private var auth
    @Environment(\.appTheme) private var theme
    @State private var showSignIn = false
    @State private var isLoading = false

    var body: some View {
        Group {
            if !auth.isSignedIn {
                notSignedInState
            } else if auth.channels.isEmpty {
                if isLoading {
                    LoadingStateView(accessibilityID: AccessibilityID.ChannelSwitcher.loadingIndicator)
                } else {
                    noChannelsState
                }
            } else {
                List(auth.channels.filter(\.isPrimary) + auth.channels.filter { !$0.isPrimary }) { channel in
                    channelRow(channel)
                }
                .accessibilityIdentifier(AccessibilityID.ChannelSwitcher.list)
            }
        }
        .navigationTitle(Text("Channel", bundle: .module))
        .sheet(isPresented: $showSignIn) { SignInView() }
        .task(id: auth.isSignedIn) {
            await reloadChannels()
        }
    }

    private var notSignedInState: some View {
        ContentUnavailableView {
            Label {
                Text("Not Signed In", bundle: .module)
            } icon: {
                Image(systemName: AppSymbol.channel)
            }
        } description: {
            Text("Sign in to switch between your channels.", bundle: .module)
        } actions: {
            Button {
                showSignIn = true
            } label: {
                Text("Sign in with Google", bundle: .module)
                    .font(DesignTokens.Typography.buttonLabel)
                    .frame(minHeight: DesignTokens.Layout.minTapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier(AccessibilityID.ChannelSwitcher.signInButton)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.ChannelSwitcher.notSignedInState)
    }

    private var noChannelsState: some View {
        ContentUnavailableView {
            Label {
                Text("No Channels", bundle: .module)
            } icon: {
                Image(systemName: AppSymbol.channel)
            }
        } description: {
            Text("Could not load the channels of this account.", bundle: .module)
        } actions: {
            Button {
                Task { await reloadChannels() }
            } label: {
                Label {
                    Text("Retry", bundle: .module)
                } icon: {
                    Image(systemName: AppSymbol.arrowClockwise)
                }
                .font(DesignTokens.Typography.buttonLabel)
                .frame(
                    minWidth: DesignTokens.Layout.minTapTarget,
                    minHeight: DesignTokens.Layout.minTapTarget
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier(AccessibilityID.ChannelSwitcher.retryButton)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.ChannelSwitcher.noChannelsState)
    }

    private func reloadChannels() async {
        isLoading = true
        defer { isLoading = false }
        await auth.loadChannelsIfNeeded()
    }

    private func channelRow(_ channel: YouTubeChannel) -> some View {
        let isSelected = channel.pageId == auth.activePageId
        return Button {
            auth.selectChannel(channel)
        } label: {
            HStack(spacing: DesignTokens.Spacing.md) {
                AsyncImage(url: channel.avatarURL) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        Circle().fill(DesignTokens.Surface.fill(opacity: 0.3))
                            .overlay(Image(systemName: "person.fill").foregroundStyle(.secondary))
                    }
                }
                .frame(width: 40, height: 40)
                .clipShape(Circle())
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    Text(channel.name)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if channel.isPrimary {
                        Text("Primary account", bundle: .module)
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if isSelected {
                    Image(systemName: AppSymbol.checkmark)
                        .foregroundStyle(theme.brandAccent)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: DesignTokens.Layout.minTapTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier(AccessibilityID.ChannelSwitcher.row(channel.pageId))
    }
}
