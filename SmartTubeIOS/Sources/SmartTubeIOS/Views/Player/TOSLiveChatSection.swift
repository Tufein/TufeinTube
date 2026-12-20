#if os(iOS)
import SmartTubeIOSCore
import SwiftUI

// MARK: - TOSLiveChatSection
//
// Read-only live-chat panel for the watch page. Presentation over
// LiveChatController: while visible, the controller polls continuations
// (YT-07, driven by the parent's onAppear/onDisappear closures); Refresh/
// Retry still fetch immediately.
//
// W17 replay mode (`mode == .replay`): the same panel shows the chat recorded
// during a past stream, paged from the beginning via the verified
// `live_chat/get_live_chat_replay` shape (see the evidence block in
// `InnerTubeAPI+LiveChat.swift`). Replay paging is self-contained here (the
// shared controller only knows the live endpoint), the send composer is
// replaced by an honest disabled note — sending to a past stream is
// meaningless — and Refresh loads the next replay page instead of calling
// `onRefresh`. Live mode (the default) is unchanged.
//
// Integrator wiring (outside this file's scope): the watch page must show
// this section for non-live videos when
// `LiveChatSectionMode.resolve(isLive:isReplay:continuation:) == .replay`,
// passing `mode: .replay` and `replayVideoId:`, and must not start live
// polling for them. Until then the section simply never appears for VODs,
// exactly as before.

struct TOSLiveChatSection: View {
    let controller: LiveChatController
    let mint: Color
    let onRefresh: () -> Void
    /// API used by the composer to send (W12, verified endpoint shapes) and,
    /// in replay mode, to page the recorded chat (W17).
    let api: InnerTubeAPI
    /// `.live` (default) renders the controller-backed panel unchanged;
    /// `.replay` renders the from-the-beginning recorded chat. `.unavailable`
    /// is a selection result for the parent, not a mode to instantiate; it
    /// falls back to the live rendering here.
    var mode: LiveChatSectionMode = .live
    /// Video whose recorded chat is paged in replay mode. Required there;
    /// ignored in live mode.
    var replayVideoId: String? = .none
    var onAppear: () -> Void = {}
    var onDisappear: () -> Void = {}

    @State private var draft = ""
    @State private var replayMessages: [LiveChatMessage] = []
    @State private var replayContinuation: String?
    @State private var replayState: ReplayState = .idle
    @State private var replayLoadedVideoId: String?

    private enum ReplayState {
        case idle
        case loading
        case loaded
        case failed
    }

    var body: some View {
        Group {
            if mode == .replay {
                replayPanel
            } else {
                livePanel
            }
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
        .onAppear {
            onAppear()
            if mode == .replay { loadFirstReplayPageIfNeeded() }
        }
        .onDisappear { onDisappear() }
    }

    private var livePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            content
            composer
        }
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

    // MARK: - Chat replay (W17)

    private var replayPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            replayHeader
            Text("Chat replay — sending is disabled for past streams.")
                .font(.caption)
                .foregroundStyle(.secondary)
                // Literal flagged for AccessibilityID centralisation.
                .accessibilityIdentifier(AccessibilityID.WatchPage.liveChatReplayNote)
            replayContent
        }
    }

    private var replayHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: AppSymbol.liveChat)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(mint)
            Text("Chat replay")
                .font(.headline)
            if replayState == .loading, !replayMessages.isEmpty {
                ProgressView().controlSize(.small)
            }
            Spacer(minLength: 0)
            Button(action: replayRefreshTapped) {
                HStack(spacing: 4) {
                    Image(systemName: AppSymbol.refresh)
                        .font(.system(size: 11, weight: .semibold))
                    Text("Refresh")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(replayState == .loading ? Color.secondary : mint)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .disabled(replayRefreshDisabled)
            .accessibilityLabel("Refresh chat replay")
            // Literal flagged for AccessibilityID centralisation.
            .accessibilityIdentifier(AccessibilityID.WatchPage.liveChatReplayRefreshButton)
        }
    }

    private var replayRefreshDisabled: Bool {
        if replayState == .loading { return true }
        // Nothing more to page once the last replay page has loaded; a failed
        // first load stays retryable via Refresh (and the Retry button).
        return replayState == .loaded && replayContinuation == nil
    }

    @ViewBuilder
    private var replayContent: some View {
        if replayMessages.isEmpty {
            replayEmptyContent
        } else {
            replayMessagesList
            if replayState == .failed {
                Text("Chat replay unavailable")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier(AccessibilityID.WatchPage.liveChatStatus)
            } else if replayState == .loaded, replayContinuation == nil {
                Text("End of chat replay")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    // Literal flagged for AccessibilityID centralisation.
                    .accessibilityIdentifier(AccessibilityID.WatchPage.liveChatReplayEnd)
            }
        }
    }

    @ViewBuilder
    private var replayEmptyContent: some View {
        switch replayState {
        case .idle, .loading:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Loading chat replay…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AccessibilityID.WatchPage.liveChatStatus)
        case .failed:
            VStack(alignment: .leading, spacing: 6) {
                Text("Chat replay unavailable")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier(AccessibilityID.WatchPage.liveChatStatus)
                Button(action: retryReplay) {
                    Text("Retry")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(mint)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.WatchPage.liveChatRetryButton)
            }
        case .loaded:
            Text("No chat replay messages yet")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier(AccessibilityID.WatchPage.liveChatStatus)
        }
    }

    private var replayMessagesList: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(replayMessages) { message in
                        messageRow(message)
                            .id(message.id)
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(minHeight: 140, maxHeight: 300)
            .onChange(of: replayMessages.last?.id) { _, newID in
                guard let newID else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(newID, anchor: .bottom)
                }
            }
        }
    }

    // MARK: Replay paging

    /// First replay page for `replayVideoId`, once per video. A header-only
    /// first page (YouTube.js re-polls immediately in that case) advances one
    /// extra page so the section does not open on an empty "loaded" state.
    private func loadFirstReplayPageIfNeeded() {
        guard let videoId = replayVideoId?.trimmingCharacters(in: .whitespacesAndNewlines),
            !videoId.isEmpty, replayLoadedVideoId != videoId, replayState != .loading
        else { return }
        replayLoadedVideoId = videoId
        replayState = .loading
        Task {
            do {
                guard let page = try await api.fetchLiveChatReplayPage(videoId: videoId) else {
                    // No recorded chat for this video: honest unavailable, never
                    // an invented empty replay.
                    replayState = .failed
                    return
                }
                applyReplayPage(page)
                if replayMessages.isEmpty, let next = page.continuation,
                    !next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    let followUp = try? await api.fetchLiveChatReplayPage(continuation: next)
                {
                    applyReplayPage(followUp)
                }
                replayState = .loaded
            } catch {
                replayState = .failed
            }
        }
    }

    private func replayRefreshTapped() {
        if replayMessages.isEmpty {
            retryReplay()
        } else {
            loadMoreReplayPage()
        }
    }

    private func retryReplay() {
        guard replayState != .loading else { return }
        replayLoadedVideoId = nil
        replayContinuation = nil
        replayState = .idle
        loadFirstReplayPageIfNeeded()
    }

    /// Next replay page from the beginning, appended in order (the section's
    /// existing Refresh affordance). No-op while loading or at the end.
    private func loadMoreReplayPage() {
        guard replayState != .loading,
            let token = replayContinuation?.trimmingCharacters(in: .whitespacesAndNewlines),
            !token.isEmpty
        else { return }
        replayState = .loading
        Task {
            do {
                let page = try await api.fetchLiveChatReplayPage(continuation: token)
                applyReplayPage(page)
                replayState = .loaded
            } catch {
                replayState = .failed
            }
        }
    }

    private func applyReplayPage(_ page: LiveChatPage) {
        var seen = Set(replayMessages.map(\.id))
        let fresh = page.messages.filter { seen.insert($0.id).inserted }
        if !fresh.isEmpty {
            replayMessages.append(contentsOf: fresh)
            // Same retention bound as the live controller.
            if replayMessages.count > LiveChatController.maxMessages {
                replayMessages.removeFirst(replayMessages.count - LiveChatController.maxMessages)
            }
        }
        if let next = page.continuation?.trimmingCharacters(in: .whitespacesAndNewlines),
            !next.isEmpty
        {
            replayContinuation = next
        }
    }
}
#endif
