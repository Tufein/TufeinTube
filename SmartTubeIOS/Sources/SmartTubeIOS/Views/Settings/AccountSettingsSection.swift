import SmartTubeIOSCore
import SwiftUI

// MARK: - AccountSettingsSection

struct AccountSettingsSection: View {
    @Environment(AuthService.self) private var auth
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
                        .font(.footnote)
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
                HStack(spacing: 12) {
                    avatar(url: account.avatarURL, size: avatarSize)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account.accountName ?? "Google Account")
                            .foregroundStyle(.primary)
                        if account.status == .reauthRequired {
                            Text("Sign in required")
                                .font(.caption)
                                .foregroundStyle(.red)
                        } else if isActive {
                            Text("Active")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if isActive && account.status == .signedIn {
                        Image(systemName: AppSymbol.checkmark)
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isActive || account.status != .signedIn)
            .accessibilityIdentifier(AccessibilityID.Settings.accountRow(account.id))

            HStack(spacing: 12) {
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
                .foregroundStyle(.red)
                .accessibilityIdentifier(AccessibilityID.Settings.accountRemoveButton(account.id))
            }
        }
    }

    @ViewBuilder
    private func summaryRow(name: String, avatarURL: URL?, statusText: String) -> some View {
        HStack(spacing: 12) {
            avatar(url: avatarURL, size: avatarSize)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(statusText)
                    .font(.caption)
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
                Circle().fill(Color.secondary.opacity(0.3))
                    .overlay(Image(systemName: "person.fill").foregroundStyle(.secondary))
            @unknown default:
                Circle().fill(Color.secondary.opacity(0.3))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private var avatarSize: CGFloat {
        #if os(tvOS)
        return 64
        #else
        return 40
        #endif
    }
}
