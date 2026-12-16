import Foundation

@testable import SmartTubeIOSCore

// MARK: - TestServiceHealthRecorder
//
// Thread-safe test double for `ServiceHealthReporter` so service tests never
// mutate the global `ServiceHealthStore.shared` while running in parallel.

final class TestServiceHealthRecorder: @unchecked Sendable {
    struct Entry: Sendable, Equatable {
        let kind: ServiceKind
        let videoId: String?
        let itemCount: Int?
        let error: String?
    }

    private let lock = NSLock()
    private var attemptEntries: [Entry] = []
    private var successEntries: [Entry] = []
    private var failureEntries: [Entry] = []

    private func appendAttempt(_ kind: ServiceKind, _ videoId: String?) {
        lock.withLock {
            attemptEntries.append(Entry(kind: kind, videoId: videoId, itemCount: nil, error: nil))
        }
    }

    private func appendSuccess(_ kind: ServiceKind, _ videoId: String?, _ itemCount: Int?) {
        lock.withLock {
            successEntries.append(Entry(kind: kind, videoId: videoId, itemCount: itemCount, error: nil))
        }
    }

    private func appendFailure(_ kind: ServiceKind, _ videoId: String?, _ error: String) {
        lock.withLock {
            failureEntries.append(Entry(kind: kind, videoId: videoId, itemCount: nil, error: error))
        }
    }

    lazy var reporter = ServiceHealthReporter(
        onAttempt: { [weak self] kind, videoId in
            self?.appendAttempt(kind, videoId)
        },
        onSuccess: { [weak self] kind, videoId, itemCount in
            self?.appendSuccess(kind, videoId, itemCount)
        },
        onFailure: { [weak self] kind, videoId, error in
            self?.appendFailure(kind, videoId, error)
        })

    var attempts: [Entry] { lock.withLock { attemptEntries } }
    var successes: [Entry] { lock.withLock { successEntries } }
    var failures: [Entry] { lock.withLock { failureEntries } }
    var lastSuccess: Entry? { successes.last }
    var lastFailure: Entry? { failures.last }

    func reset() {
        lock.withLock {
            attemptEntries = []
            successEntries = []
            failureEntries = []
        }
    }
}
