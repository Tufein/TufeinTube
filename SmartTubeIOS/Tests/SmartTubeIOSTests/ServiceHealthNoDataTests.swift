import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - ServiceHealthNoDataTests (W13)
//
// Pure state-derivation tests for the "No data yet" classification: a
// successful-but-empty response (item count zero, e.g. SponsorBlock 404 with
// no segments) is healthy-empty, while genuine failures (5xx/timeout/DNS)
// stay `.failing`. Each test uses a local store instance so the suite stays
// parallel-safe and never touches `ServiceHealthStore.shared`.

@MainActor
@Suite("ServiceHealth no-data classification")
struct ServiceHealthNoDataTests {

    private func date(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: seconds)
    }

    @Test("no-data-only: zero-count success for community services is healthy-empty")
    func noDataOnly() {
        for kind in [ServiceKind.sponsorBlock, .deArrow, .returnYouTubeDislike] {
            let store = ServiceHealthStore()
            store.recordAttempt(for: kind, videoId: "vid-empty", at: date(1))
            store.recordSuccess(for: kind, videoId: "vid-empty", itemCount: 0, at: date(2))

            let health = store.health(for: kind)
            #expect(health.status == .noData)
            #expect(store.status(for: kind) == .noData)
            #expect(health.status.label == "No data yet")
            #expect(health.status.isHealthyEmpty)
            #expect(!health.status.isFailure)
            #expect(health.lastItemCount == 0)
            #expect(health.lastError == nil)
            #expect(health.successCount == 1)
            #expect(health.failureCount == 0)
        }
    }

    @Test("success-only with items is healthy")
    func successOnlyWithItems() {
        let store = ServiceHealthStore()
        store.recordSuccess(for: .sponsorBlock, videoId: "vid-data", itemCount: 3, at: date(1))

        let health = store.health(for: .sponsorBlock)
        #expect(store.status(for: .sponsorBlock) == .healthy)
        #expect(health.status.label == "Working")
        #expect(!health.status.isHealthyEmpty)
        #expect(!health.status.isFailure)
    }

    @Test("success with unknown (nil) item count is healthy, not no-data")
    func successWithUnknownCountIsHealthy() {
        let store = ServiceHealthStore()
        store.recordSuccess(for: .sponsorBlock, videoId: "vid-nil", itemCount: nil, at: date(1))
        #expect(store.status(for: .sponsorBlock) == .healthy)
    }

    @Test("failure-only: real failures stay failing regardless of error text")
    func failureOnly() {
        for message in [
            "HTTP 500", "HTTP 503", "The request timed out.", "The Internet connection appears to be offline.",
        ] {
            let store = ServiceHealthStore()
            store.recordAttempt(for: .sponsorBlock, videoId: "vid-fail", at: date(1))
            store.recordFailure(for: .sponsorBlock, videoId: "vid-fail", error: message, at: date(2))

            let health = store.health(for: .sponsorBlock)
            #expect(store.status(for: .sponsorBlock) == .failing)
            #expect(health.status.label == "Failing")
            #expect(health.status.isFailure)
            #expect(!health.status.isHealthyEmpty)
            #expect(health.lastError == message)
            #expect(health.failureCount == 1)
            #expect(health.successCount == 0)
        }
    }

    @Test("mixed recent failure then success with items recovers to healthy")
    func failureThenSuccessWithItemsRecovers() {
        let store = ServiceHealthStore()
        store.recordFailure(for: .deArrow, videoId: "v", error: "HTTP 500", at: date(1))
        #expect(store.status(for: .deArrow) == .failing)

        store.recordSuccess(for: .deArrow, videoId: "v", itemCount: 1, at: date(2))
        let health = store.health(for: .deArrow)
        #expect(store.status(for: .deArrow) == .healthy)
        #expect(health.lastError == nil)
        #expect(health.failureCount == 1)
        #expect(health.successCount == 1)
    }

    @Test("mixed recent failure then empty success recovers to no-data, not failing")
    func failureThenEmptySuccessRecoversToNoData() {
        let store = ServiceHealthStore()
        store.recordFailure(for: .sponsorBlock, videoId: "v", error: "HTTP 500", at: date(1))
        #expect(store.status(for: .sponsorBlock) == .failing)

        store.recordSuccess(for: .sponsorBlock, videoId: "v", itemCount: 0, at: date(2))
        let health = store.health(for: .sponsorBlock)
        #expect(store.status(for: .sponsorBlock) == .noData)
        #expect(health.status.isHealthyEmpty)
        #expect(!health.status.isFailure)
        #expect(health.lastError == nil)
        #expect(health.failureCount == 1)
        #expect(health.successCount == 1)
        #expect(health.lastFailureAt == date(1))
    }

    @Test("empty success then real failure is failing")
    func emptySuccessThenFailure() {
        let store = ServiceHealthStore()
        store.recordSuccess(for: .sponsorBlock, videoId: "v", itemCount: 0, at: date(1))
        #expect(store.status(for: .sponsorBlock) == .noData)

        store.recordFailure(for: .sponsorBlock, videoId: "v", error: "HTTP 503", at: date(2))
        #expect(store.status(for: .sponsorBlock) == .failing)
        #expect(store.health(for: .sponsorBlock).lastError == "HTTP 503")
    }

    @Test("most recent outcome wins: data success then empty success is no-data")
    func dataSuccessThenEmptySuccess() {
        let store = ServiceHealthStore()
        store.recordSuccess(for: .sponsorBlock, videoId: "v1", itemCount: 2, at: date(1))
        store.recordSuccess(for: .sponsorBlock, videoId: "v2", itemCount: 0, at: date(2))
        #expect(store.status(for: .sponsorBlock) == .noData)
        #expect(store.health(for: .sponsorBlock).successCount == 2)
    }

    @Test("most recent outcome wins: empty success then data success is healthy")
    func emptySuccessThenDataSuccess() {
        let store = ServiceHealthStore()
        store.recordSuccess(for: .returnYouTubeDislike, videoId: "v1", itemCount: 0, at: date(1))
        store.recordSuccess(for: .returnYouTubeDislike, videoId: "v2", itemCount: 42, at: date(2))
        #expect(store.status(for: .returnYouTubeDislike) == .healthy)
    }

    @Test("attempt without outcome and never-attempted are unknown")
    func attemptOnlyIsUnknown() {
        let store = ServiceHealthStore()
        #expect(store.status(for: .sponsorBlock) == .unknown)
        #expect(store.status(for: .sponsorBlock).label == "Not checked yet")

        store.recordAttempt(for: .sponsorBlock, videoId: "v", at: date(1))
        #expect(store.status(for: .sponsorBlock) == .unknown)
        #expect(!store.status(for: .sponsorBlock).isFailure)
        #expect(!store.status(for: .sponsorBlock).isHealthyEmpty)
    }

    @Test("failure at the same timestamp as an empty success stays failing")
    func failureTieStaysFailing() {
        let store = ServiceHealthStore()
        store.recordSuccess(for: .sponsorBlock, videoId: "v", itemCount: 0, at: date(1))
        store.recordFailure(for: .sponsorBlock, videoId: "v", error: "timeout", at: date(1))
        #expect(store.status(for: .sponsorBlock) == .failing)
    }

    @Test("core services: nil-count success is healthy and zero-count success is not no-data")
    func coreServicesUnaffected() {
        let store = ServiceHealthStore()
        store.recordSuccess(for: .innerTube, videoId: "v", itemCount: nil, at: date(1))
        store.recordSuccess(for: .botGuard, videoId: "v", itemCount: nil, at: date(1))
        #expect(store.status(for: .innerTube) == .healthy)
        #expect(store.status(for: .botGuard) == .healthy)

        store.recordSuccess(for: .innerTube, videoId: "v", itemCount: 0, at: date(2))
        #expect(store.status(for: .innerTube) == .healthy)

        store.recordFailure(for: .botGuard, videoId: "v", error: "WAA timeout", at: date(2))
        #expect(store.status(for: .botGuard) == .failing)
    }

    @Test("manual retry is only meaningful for a failing community service with a video id")
    func retryGate() {
        let failing = ServiceHealthStore()
        failing.recordFailure(for: .sponsorBlock, videoId: "v", error: "HTTP 500", at: date(1))
        #expect(failing.canManuallyRetry(for: .sponsorBlock))
        #expect(failing.health(for: .sponsorBlock).canManuallyRetry(for: .sponsorBlock))

        let empty = ServiceHealthStore()
        empty.recordSuccess(for: .sponsorBlock, videoId: "v", itemCount: 0, at: date(1))
        #expect(!empty.canManuallyRetry(for: .sponsorBlock))

        let healthy = ServiceHealthStore()
        healthy.recordSuccess(for: .sponsorBlock, videoId: "v", itemCount: 2, at: date(1))
        #expect(!healthy.canManuallyRetry(for: .sponsorBlock))

        let noVideo = ServiceHealthStore()
        noVideo.recordFailure(for: .deArrow, error: "HTTP 500", at: date(1))
        #expect(!noVideo.canManuallyRetry(for: .deArrow))

        let core = ServiceHealthStore()
        core.recordFailure(for: .innerTube, videoId: "v", error: "HTTP 500", at: date(1))
        #expect(!core.canManuallyRetry(for: .innerTube))

        let deArrowFailing = ServiceHealthStore()
        deArrowFailing.recordFailure(for: .deArrow, videoId: "v", error: "HTTP 500", at: date(1))
        #expect(deArrowFailing.canManuallyRetry(for: .deArrow))
    }

    @Test("pure struct derivation from recorded fields")
    func pureStructDerivation() {
        var health = ServiceHealth()
        #expect(health.status == .unknown)

        health.lastAttemptAt = date(1)
        health.lastSuccessAt = date(2)
        health.lastItemCount = 0
        #expect(health.status == .noData)
        #expect(health.status(for: .sponsorBlock) == .noData)
        #expect(health.status(for: .innerTube) == .healthy)

        health.lastFailureAt = date(3)
        health.lastError = "HTTP 500"
        #expect(health.status == .failing)
        #expect(health.status(for: .sponsorBlock) == .failing)
    }

    @Test("status labels distinguish no-data from failure")
    func statusLabels() {
        #expect(ServiceHealthStatus.unknown.label == "Not checked yet")
        #expect(ServiceHealthStatus.healthy.label == "Working")
        #expect(ServiceHealthStatus.noData.label == "No data yet")
        #expect(ServiceHealthStatus.failing.label == "Failing")
        #expect(ServiceHealthStatus.noData.rawValue == "noData")
    }
}
