import Foundation
import Observation
import SmartTubeIOSCore
import os

private let liveChatLog = Logger(subsystem: appSubsystem, category: "LiveChat")

// MARK: - LiveChatController
//
// Live chat state for the watch page (YT-07, send added W12). One-shot
// `load` and manual `refresh` remain the source-compatible entry points; in
// addition, `startPolling`/`stopPolling` drive a continuation loop while the
// chat section is visible: sleep (server interval or default, doubling up to
// a cap on consecutive failures) → fetch next page → repeat. Requests never
// overlap (the loop awaits each fetch, `startPolling` is idempotent per
// video, a manual refresh during an in-flight fetch is a no-op, and a poll
// tick during an in-flight send is skipped), a generation guard keeps stale
// responses from overwriting newer state, and `send(text:api:)` posts via
// the verified `live_chat/send_message` shape (see
// `InnerTubeAPI.sendLiveChatMessage`), appending the server echo only after
// acceptance. Fetch failures collapse to `.failed` so the UI can show a
// graceful "Chat unavailable" state while keeping any already-fetched
// messages; polling backs off and retries instead of giving up. Send
// failures also land on `.failed` (existing messages kept, polling
// untouched) with the server's reason in `sendErrorMessage`.

@MainActor
@Observable
final class LiveChatController {

    enum State: Equatable {
        case idle
        case loading
        case loaded
        case failed
    }

    /// Pure backoff policy for polling (YT-07), factored out for testing.
    enum PollBackoff {
        /// Delay before the next poll after `failureCount` consecutive
        /// failures (0 = last fetch succeeded). Doubles from the clamped
        /// base interval per failure beyond the first, capped at
        /// `LiveChatController.maxBackoffMs`.
        static func delayMs(failureCount: Int, baseMs: Int) -> Int {
            let base = LiveChatPage.clampedPollIntervalMs(baseMs) ?? LiveChatController.defaultPollIntervalMs
            var delay = base
            var doublings = max(0, failureCount - 1)
            while doublings > 0 {
                delay = min(delay * 2, LiveChatController.maxBackoffMs)
                doublings -= 1
            }
            return min(delay, LiveChatController.maxBackoffMs)
        }
    }

    /// Upper bound on retained messages across repeated manual refreshes.
    static let maxMessages = 200
    /// Poll cadence when the server page carries no `pollIntervalMs`.
    nonisolated static let defaultPollIntervalMs = 5_000
    /// Hard cap for failure backoff, regardless of the server interval.
    nonisolated static let maxBackoffMs = 60_000

    private(set) var state: State = .idle
    private(set) var messages: [LiveChatMessage] = []
    /// Continuation token for the next manual refresh (updated from each page).
    private(set) var continuation: String?
    /// Latest server-suggested poll interval (already clamped by `LiveChatPage`).
    private(set) var pollIntervalMs: Int?
    /// Whether the polling loop is currently running.
    private(set) var isPolling = false
    /// Whether a `send` is currently in flight. Poll ticks and manual
    /// refreshes are skipped while this is true (serialized, never concurrent).
    private(set) var isSendingMessage = false
    /// Reason the last send was refused (timeout, slow mode, not signed in…);
    /// cleared when a new send starts. Mirrors the comment controller's
    /// `writeErrorMessage`: the send failure reason is kept alongside the
    /// shared `.failed` state so the UI can show *why* without losing chat.
    private(set) var sendErrorMessage: String?

    /// Sleep seam for the polling loop, injected by tests so no test waits on
    /// real time. Defaults to `Task.sleep`, which throws on cancellation.
    var sleep: @MainActor (Duration) async throws -> Void = { duration in
        try await Task.sleep(for: duration)
    }

    private var loadedVideoId: String?
    /// Monotonic generation token so a cancelled/slow fetch for an old video
    /// cannot overwrite the state or messages of a newer video.
    private var requestGeneration = 0
    private var pollingTask: Task<Void, Never>?
    private var pollingVideoId: String?
    /// Generation guard for the polling loop itself: bumped on every
    /// start/stop so a superseded loop exits at its next checkpoint.
    private var pollingGeneration = 0

    var isLoading: Bool { state == .loading }
    var hasError: Bool { state == .failed }

    /// Effective cadence for the next poll: server interval or the default.
    var currentPollIntervalMs: Int {
        LiveChatPage.clampedPollIntervalMs(pollIntervalMs) ?? Self.defaultPollIntervalMs
    }

    // MARK: - One-shot / manual API (source-compatible)

    /// Loads the first page for a live video. No-op when the same video is
    /// already loading or loaded; re-entrant calls cannot start duplicate tasks.
    func load(videoId: String, continuation token: String, api: InnerTubeAPI) async {
        if loadedVideoId == videoId, state == .loading || state == .loaded {
            return
        }
        if loadedVideoId != videoId {
            // Loading a different video ends any polling for the old one.
            if let pollingVideoId, pollingVideoId != videoId { stopPolling() }
            loadedVideoId = videoId
            messages = []
            continuation = nil
            pollIntervalMs = nil
        }
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            requestGeneration += 1
            state = .failed
            return
        }
        continuation = trimmed
        state = .loading
        requestGeneration += 1
        _ = await fetchPage(token: trimmed, generation: requestGeneration, api: api)
    }

    /// Manual refresh / retry: requests the next page with the latest
    /// continuation token and appends new messages (deduplicated by id).
    /// Safe to call while polling is sleeping — it fetches immediately.
    func refresh(videoId: String, api: InnerTubeAPI) async {
        _ = await fetchNextPage(videoId: videoId, api: api)
    }

    // MARK: - Sending (W12)

    /// Sends one chat message for the currently loaded live video. Guards
    /// (all no-ops returning `false` with no request): empty/whitespace
    /// text, no loaded video (not live / never loaded), a send already in
    /// flight (dedupe), or a fetch already in flight. The poll loop is
    /// serialized against the send: ticks are skipped while sending, and a
    /// generation guard discards the echo if the video changed mid-send.
    ///
    /// On confirmed acceptance the server echo is appended (not optimistic:
    /// proven echo semantics — Koda/masterchat/YouTube.js all read the
    /// accepted message back from the response, and the normal id dedupe
    /// absorbs the copy a later poll returns). On refusal the existing
    /// controller error state is used: `state` becomes `.failed` (messages
    /// kept, polling keeps its cadence and recovers it on the next good
    /// poll) and `sendErrorMessage` carries the reason. Never throws.
    func send(text: String, api: InnerTubeAPI) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let videoId = loadedVideoId, !isSendingMessage, state != .loading else {
            return false
        }
        let targetVideoId = videoId
        let generation = requestGeneration
        isSendingMessage = true
        sendErrorMessage = nil
        defer { isSendingMessage = false }
        do {
            let echo = try await api.sendLiveChatMessage(videoId: targetVideoId, text: trimmed)
            guard generation == requestGeneration, loadedVideoId == targetVideoId, !Task.isCancelled else {
                return false
            }
            append(echo)
            if state == .failed { state = .loaded }
            return true
        } catch {
            guard generation == requestGeneration, loadedVideoId == targetVideoId, !Task.isCancelled else {
                return false
            }
            sendErrorMessage = error.localizedDescription
            state = .failed
            liveChatLog.notice(
                "Live chat send failed for videoId=\(targetVideoId, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
            return false
        }
    }

    // MARK: - Polling lifecycle (YT-07)

    /// Starts the continuation polling loop for `videoId` if it is not already
    /// running for that video (idempotent; never overlaps requests). When an
    /// initial `initialToken` is supplied and this video's first page has not
    /// loaded yet, that page is fetched before the loop starts. Starting
    /// polling for a different video stops the previous loop first.
    func startPolling(videoId: String, continuation initialToken: String? = nil, api: InnerTubeAPI) {
        if pollingTask != nil, pollingVideoId == videoId {
            return
        }
        stopPolling()
        pollingVideoId = videoId
        pollingGeneration += 1
        let generation = pollingGeneration
        isPolling = true
        let token = initialToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        pollingTask = Task { [weak self] in
            guard let self else { return }
            if let token, !token.isEmpty {
                await self.load(videoId: videoId, continuation: token, api: api)
            }
            await self.pollLoop(videoId: videoId, api: api, generation: generation)
            if generation == self.pollingGeneration {
                self.isPolling = false
                self.pollingTask = nil
                self.pollingVideoId = nil
            }
        }
    }

    /// Stops the polling loop (idempotent). An in-flight fetch is cancelled;
    /// its completion restores the pre-fetch state like any cancellation.
    func stopPolling() {
        pollingGeneration += 1
        pollingTask?.cancel()
        pollingTask = nil
        pollingVideoId = nil
        isPolling = false
    }

    private enum FetchOutcome {
        case success
        case failed
        /// Another fetch (manual or initial load) is already in flight.
        case skipped
    }

    private func pollLoop(videoId: String, api: InnerTubeAPI, generation: Int) async {
        var consecutiveFailures = 0
        while generation == pollingGeneration, !Task.isCancelled {
            let baseMs = currentPollIntervalMs
            let delayMs =
                consecutiveFailures == 0
                ? baseMs
                : PollBackoff.delayMs(failureCount: consecutiveFailures, baseMs: baseMs)
            do {
                try await sleep(.milliseconds(Int64(delayMs)))
            } catch {
                return
            }
            guard generation == pollingGeneration, !Task.isCancelled else { return }
            switch await fetchNextPage(videoId: videoId, api: api) {
            case .success:
                consecutiveFailures = 0
            case .failed:
                consecutiveFailures += 1
            case .skipped:
                // A manual refresh is in flight; keep the cadence unchanged.
                break
            }
        }
    }

    private func fetchNextPage(videoId: String, api: InnerTubeAPI) async -> FetchOutcome {
        // Serialized against sends (W12): a poll tick or manual refresh
        // during an in-flight send is skipped, cadence unchanged.
        guard state != .loading, !isSendingMessage else { return .skipped }
        if loadedVideoId != videoId {
            loadedVideoId = videoId
            messages = []
            pollIntervalMs = nil
        }
        guard let trimmed = continuation?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmed.isEmpty
        else {
            requestGeneration += 1
            state = .failed
            return .failed
        }
        state = .loading
        requestGeneration += 1
        let succeeded = await fetchPage(token: trimmed, generation: requestGeneration, api: api)
        return succeeded ? .success : .failed
    }

    // MARK: - Fetch

    /// Fetches one page and applies it when `generation` is still current.
    /// Returns whether the page was applied successfully.
    @discardableResult
    private func fetchPage(token: String, generation: Int, api: InnerTubeAPI) async -> Bool {
        do {
            let page = try await api.fetchLiveChatPage(continuation: token)
            guard generation == requestGeneration else { return false }
            if Task.isCancelled {
                restoreStateAfterCancellation()
                return false
            }
            append(page.messages)
            if let next = page.continuation?.trimmingCharacters(in: .whitespacesAndNewlines),
                !next.isEmpty
            {
                continuation = next
            }
            if let intervalMs = page.pollIntervalMs {
                pollIntervalMs = intervalMs
            }
            state = .loaded
            return true
        } catch {
            guard generation == requestGeneration else { return false }
            if Task.isCancelled {
                restoreStateAfterCancellation()
                return false
            }
            liveChatLog.notice(
                "Live chat fetch failed for videoId=\(self.loadedVideoId ?? "nil", privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
            state = .failed
            return false
        }
    }

    private func restoreStateAfterCancellation() {
        state = messages.isEmpty ? .idle : .loaded
    }

    private func append(_ incoming: [LiveChatMessage]) {
        var seen = Set(messages.map(\.id))
        let fresh = incoming.filter { seen.insert($0.id).inserted }
        guard !fresh.isEmpty else { return }
        messages.append(contentsOf: fresh)
        if messages.count > Self.maxMessages {
            messages.removeFirst(messages.count - Self.maxMessages)
        }
    }
}
