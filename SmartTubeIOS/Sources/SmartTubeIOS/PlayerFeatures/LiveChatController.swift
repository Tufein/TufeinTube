import Foundation
import Observation
import SmartTubeIOSCore
import os

private let liveChatLog = Logger(subsystem: appSubsystem, category: "LiveChat")

// MARK: - LiveChatController
//
// Read-only live chat state for the watch page. Deliberately one-shot: the
// caller triggers `load(videoId:continuation:api:)` once per video/continuation
// and the user triggers `refresh(videoId:api:)` manually. There is no timer,
// no auto-poll loop, and no send/write path. Failures collapse to `.failed`
// so the UI can show a graceful "Chat unavailable" state while keeping any
// already-fetched messages.

@MainActor
@Observable
final class LiveChatController {

    enum State: Equatable {
        case idle
        case loading
        case loaded
        case failed
    }

    /// Upper bound on retained messages across repeated manual refreshes.
    static let maxMessages = 200

    private(set) var state: State = .idle
    private(set) var messages: [LiveChatMessage] = []
    /// Continuation token for the next manual refresh (updated from each page).
    private(set) var continuation: String?
    private var loadedVideoId: String?
    /// Monotonic generation token so a cancelled/slow fetch for an old video
    /// cannot overwrite the state or messages of a newer video.
    private var requestGeneration = 0

    var isLoading: Bool { state == .loading }
    var hasError: Bool { state == .failed }

    /// Loads the first page for a live video. No-op when the same video is
    /// already loading or loaded; re-entrant calls cannot start duplicate tasks.
    func load(videoId: String, continuation token: String, api: InnerTubeAPI) async {
        if loadedVideoId == videoId, state == .loading || state == .loaded {
            return
        }
        if loadedVideoId != videoId {
            loadedVideoId = videoId
            messages = []
            continuation = nil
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
        await fetchPage(token: trimmed, generation: requestGeneration, api: api)
    }

    /// Manual refresh / retry: requests the next page with the latest
    /// continuation token and appends new messages (deduplicated by id).
    func refresh(videoId: String, api: InnerTubeAPI) async {
        guard state != .loading else { return }
        if loadedVideoId != videoId {
            loadedVideoId = videoId
            messages = []
        }
        guard let trimmed = continuation?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmed.isEmpty
        else {
            requestGeneration += 1
            state = .failed
            return
        }
        state = .loading
        requestGeneration += 1
        await fetchPage(token: trimmed, generation: requestGeneration, api: api)
    }

    private func fetchPage(token: String, generation: Int, api: InnerTubeAPI) async {
        do {
            let page = try await api.fetchLiveChatPage(continuation: token)
            guard generation == requestGeneration else { return }
            if Task.isCancelled {
                restoreStateAfterCancellation()
                return
            }
            append(page.messages)
            if let next = page.continuation?.trimmingCharacters(in: .whitespacesAndNewlines),
                !next.isEmpty
            {
                continuation = next
            }
            state = .loaded
        } catch {
            guard generation == requestGeneration else { return }
            if Task.isCancelled {
                restoreStateAfterCancellation()
                return
            }
            liveChatLog.notice(
                "Live chat fetch failed for videoId=\(self.loadedVideoId ?? "nil", privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
            state = .failed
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
