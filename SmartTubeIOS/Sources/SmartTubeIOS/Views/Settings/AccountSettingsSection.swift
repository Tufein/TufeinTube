import SmartTubeIOSCore
import SwiftUI

// MARK: - AccountSettingsSection

struct AccountSettingsSection: View {
    @Environment(AuthService.self) private var auth
    @Environment(\.appTheme) private var theme
    @Binding var showSignIn: Bool
    @Binding var signInMode: AuthService.SignInMode

    var body: some View {
        Section("Account") {
            if auth.accounts.isEmpty {
                if auth.isSignedIn {
                    summaryRow(
                        name: auth.accountName ?? "Unknown",
                        avatarURL: auth.accountAvatarURL,
                        statusText: "Active"
                    )
                    channelLink
                    addAccountButton
                    signOutButton
                } else {
                    signInButton
                }
            } else {
                ForEach(auth.accounts) { account in
                    accountRow(account)
                }
                if auth.isSignedIn {
                    channelLink
                    addAccountButton
                } else {
                    signInButton
                }
                if let message = auth.sessionErrorMessage {
                    Text(message)
                        .font(DesignTokens.Typography.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Rows

    private var signInButton: some View {
        Button("Sign in with Google") {
            signInMode = .signIn
            showSignIn = true
        }
        .accessibilityIdentifier(AccessibilityID.Settings.signInButton)
    }

    private var addAccountButton: some View {
        Button {
            signInMode = .addAccount
            showSignIn = true
        } label: {
            Label("Add Google Account", systemImage: AppSymbol.add)
        }
        .accessibilityIdentifier(AccessibilityID.Settings.addAccountButton)
    }

    private var signOutButton: some View {
        Button("Sign Out", role: .destructive) { auth.signOut() }
            .accessibilityIdentifier(AccessibilityID.Settings.signOutButton)
    }

    private var channelLink: some View {
        NavigationLink {
            ChannelSwitcherView()
        } label: {
            LabeledContent("Channel", value: auth.activeChannel?.name ?? "")
        }
        .accessibilityIdentifier(AccessibilityID.Settings.channelLink)
    }

    @ViewBuilder
    private func accountRow(_ account: RegisteredAccount) -> some View {
        let isActive = account.id == auth.activeAccountID
        VStack(alignment: .leading, spacing: 6) {
            Button {
                guard !isActive, account.status == .signedIn else { return }
                Task { await auth.switchAccount(to: account.id) }
            } label: {
                HStack(spacing: DesignTokens.Spacing.md) {
                    avatar(url: account.avatarURL, size: avatarSize)
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                        Text(account.accountName ?? "Google Account")
                            .foregroundStyle(.primary)
                        if account.status == .reauthRequired {
                            Text("Sign in required")
                                .font(DesignTokens.Typography.caption)
                                .foregroundStyle(theme.error)
                        } else if isActive {
                            Text("Active")
                                .font(DesignTokens.Typography.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if isActive && account.status == .signedIn {
                        Image(systemName: AppSymbol.checkmark)
                            .foregroundStyle(theme.brandAccent)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isActive || account.status != .signedIn)
            .accessibilityIdentifier(AccessibilityID.Settings.accountRow(account.id))

            HStack(spacing: DesignTokens.Spacing.md) {
                if account.status == .reauthRequired {
                    Button("Sign In Again") {
                        signInMode = .reauth(accountID: account.id)
                        showSignIn = true
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier(AccessibilityID.Settings.accountReauthButton(account.id))
                }
                Spacer()
                Button(isActive ? "Sign Out" : "Remove", role: .destructive) {
                    if isActive {
                        auth.signOut()
                    } else {
                        Task { await auth.removeAccount(account.id) }
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.error)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .contentShape(Rectangle())
                .accessibilityIdentifier(AccessibilityID.Settings.accountRemoveButton(account.id))
            }
        }
    }

    @ViewBuilder
    private func summaryRow(name: String, avatarURL: URL?, statusText: String) -> some View {
        HStack(spacing: DesignTokens.Spacing.md) {
            avatar(url: avatarURL, size: avatarSize)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                Text(name)
                Text(statusText)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func avatar(url: URL?, size: CGFloat) -> some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill()
            case .failure, .empty:
                Circle().fill(DesignTokens.Surface.fill(opacity: 0.3))
                    .overlay(Image(systemName: "person.fill").foregroundStyle(.secondary))
            @unknown default:
                Circle().fill(DesignTokens.Surface.fill(opacity: 0.3))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private var avatarSize: CGFloat {
        #if os(tvOS)
        return 64
        #else
        return 40
        #endif
    }
}
