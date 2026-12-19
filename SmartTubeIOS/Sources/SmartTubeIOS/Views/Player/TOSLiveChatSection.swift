#if os(iOS)
import SmartTubeIOSCore
import SwiftUI

// MARK: - TOSLiveChatSection
//
// Read-only live-chat panel for the watch page. Presentation over
// LiveChatController: while visible, the controller polls continuations
// (YT-07, driven by the parent's onAppear/onDisappear closures); Refresh/
// Retry still fetch immediately. There is no message composer here.

struct TOSLiveChatSection: View {
    let controller: LiveChatController
    let mint: Color
    let onRefresh: () -> Void
    /// API used by the composer to send (W12, verified endpoint shapes).
    let api: InnerTubeAPI
    var onAppear: () -> Void = {}
    var onDisappear: () -> Void = {}

    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            content
            composer
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.1), lineWidth: 0.8)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.WatchPage.liveChatSection)
        .onAppear { onAppear() }
        .onDisappear { onDisappear() }
    }

    /// Message composer (W12): sends through the controller's verified
    /// send path; disabled while sending or when the draft is empty.
    /// Failures keep the draft and surface `sendErrorMessage`.
    private var composer: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                TextField("Message", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .disabled(controller.isSendingMessage)
                    .accessibilityLabel(Text("Live chat message"))
                    .accessibilityIdentifier("tosWatchPage.liveChatComposerField")
                    .onSubmit { sendDraft() }
                Button(action: sendDraft) {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(mint)
                .disabled(controller.isSendingMessage || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel(Text("Send message"))
                .accessibilityIdentifier("tosWatchPage.liveChatSendButton")
            }
            if let error = controller.sendErrorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("tosWatchPage.liveChatSendError")
            }
        }
    }

    private func sendDraft() {
        let text = draft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !controller.isSendingMessage else {
            return
        }
        Task {
            if await controller.send(text: text, api: api) {
                draft = ""
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: AppSymbol.liveChat)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(mint)
            Text("Live chat")
                .font(.headline)
            if controller.isLoading, !controller.messages.isEmpty {
                ProgressView().controlSize(.small)
            }
            Spacer(minLength: 0)
            Button(action: onRefresh) {
                HStack(spacing: 4) {
                    Image(systemName: AppSymbol.refresh)
                        .font(.system(size: 11, weight: .semibold))
                    Text("Refresh")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(controller.isLoading ? Color.secondary : mint)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .disabled(controller.isLoading)
            .accessibilityLabel("Refresh live chat")
            .accessibilityIdentifier(AccessibilityID.WatchPage.liveChatRefreshButton)
        }
    }

    @ViewBuilder
    private var content: some View {
        if controller.messages.isEmpty {
            emptyContent
        } else {
            messagesList
            if controller.hasError {
                Text("Chat unavailable")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier(AccessibilityID.WatchPage.liveChatStatus)
            }
        }
    }

    @ViewBuilder
    private var emptyContent: some View {
        switch controller.state {
        case .idle, .loading:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Loading live chat…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AccessibilityID.WatchPage.liveChatStatus)
        case .failed:
            VStack(alignment: .leading, spacing: 6) {
                Text("Chat unavailable")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier(AccessibilityID.WatchPage.liveChatStatus)
                Button(action: onRefresh) {
                    Text("Retry")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(mint)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.WatchPage.liveChatRetryButton)
            }
        case .loaded:
            Text("No live chat messages yet")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier(AccessibilityID.WatchPage.liveChatStatus)
        }
    }

    private var messagesList: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(controller.messages) { message in
                        messageRow(message)
                            .id(message.id)
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(minHeight: 140, maxHeight: 300)
            .onChange(of: controller.messages.last?.id) { _, newID in
                guard let newID else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(newID, anchor: .bottom)
                }
            }
        }
    }

    private func messageRow(_ message: LiveChatMessage) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Text(message.author)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(message.isPaid ? Color.yellow : mint)
                    .lineLimit(1)
                if let amount = message.paidAmountText {
                    Text(amount)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color(red: 0.8, green: 0.2, blue: 0.25), in: Capsule())
                }
            }
            Text(message.text)
                .font(.caption)
                .foregroundStyle(.primary.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(message.author): \(message.text)")
        .accessibilityIdentifier(AccessibilityID.WatchPage.liveChatMessage)
    }
}
#endif
