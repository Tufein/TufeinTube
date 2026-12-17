import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - ServiceHealthStoreTests (VX-04)

@MainActor
@Suite("ServiceHealthStore", .serialized)
struct ServiceHealthStoreTests {

    private func makeStore() -> ServiceHealthStore {
        ServiceHealthStore()
    }

    @Test("fresh service health is unknown")
    func freshIsUnknown() {
        let store = makeStore()
        #expect(store.status(for: .sponsorBlock) == .unknown)
        #expect(store.health(for: .deArrow).lastAttemptAt == nil)
    }

    @Test("success records attempt, timestamp, item count and video id")
    func recordsSuccess() {
        let store = makeStore()
        let t1 = Date(timeIntervalSince1970: 100)
        let t2 = Date(timeIntervalSince1970: 101)
        store.recordAttempt(for: .returnYouTubeDislike, videoId: "vid1", at: t1)
        store.recordSuccess(for: .returnYouTubeDislike, videoId: "vid1", itemCount: 42, at: t2)

        let health = store.health(for: .returnYouTubeDislike)
        #expect(health.status == .healthy)
        #expect(health.lastAttemptAt == t2)
        #expect(health.lastSuccessAt == t2)
        #expect(health.lastFailureAt == nil)
        #expect(health.lastError == nil)
        #expect(health.lastItemCount == 42)
        #expect(health.lastVideoId == "vid1")
        #expect(health.successCount == 1)
        #expect(health.failureCount == 0)
    }

    @Test("failure records error and makes status failing")
    func recordsFailure() {
        let store = makeStore()
        store.recordAttempt(for: .sponsorBlock, videoId: "v", at: Date(timeIntervalSince1970: 1))
        store.recordFailure(
            for: .sponsorBlock, videoId: "v", error: "HTTP 500", at: Date(timeIntervalSince1970: 2))

        let health = store.health(for: .sponsorBlock)
        #expect(health.status == .failing)
        #expect(health.lastError == "HTTP 500")
        #expect(health.lastFailureAt == Date(timeIntervalSince1970: 2))
        #expect(health.failureCount == 1)
        #expect(health.successCount == 0)
    }

    @Test("later success clears the stale error and restores healthy status")
    func successAfterFailure() {
        let store = makeStore()
        store.recordFailure(for: .deArrow, videoId: "v", error: "offline", at: Date(timeIntervalSince1970: 1))
        #expect(store.status(for: .deArrow) == .failing)

        store.recordSuccess(for: .deArrow, videoId: "v", itemCount: 1, at: Date(timeIntervalSince1970: 2))
        let health = store.health(for: .deArrow)
        #expect(health.status == .healthy)
        #expect(health.lastError == nil)
        #expect(health.successCount == 1)
        #expect(health.failureCount == 1)
        #expect(health.lastFailureAt == Date(timeIntervalSince1970: 1))
    }

    @Test("failure after success reports failing")
    func failureAfterSuccess() {
        let store = makeStore()
        store.recordSuccess(for: .sponsorBlock, at: Date(timeIntervalSince1970: 1))
        store.recordFailure(for: .sponsorBlock, error: "timeout", at: Date(timeIntervalSince1970: 2))
        #expect(store.status(for: .sponsorBlock) == .failing)
    }

    @Test("reset clears one service or all services")
    func reset() {
        let store = makeStore()
        store.recordSuccess(for: .sponsorBlock, at: Date(timeIntervalSince1970: 1))
        store.recordSuccess(for: .deArrow, at: Date(timeIntervalSince1970: 1))
        store.reset(.sponsorBlock)
        #expect(store.status(for: .sponsorBlock) == .unknown)
        #expect(store.status(for: .deArrow) == .healthy)
        store.resetAll()
        #expect(store.status(for: .deArrow) == .unknown)
    }

    @Test("static async reporting hops to the main actor store")
    func staticReporting() async {
        await ServiceHealthStore.shared.resetAll()
        await ServiceHealthStore.reportAttempt(for: .deArrow, videoId: "abc")
        await ServiceHealthStore.reportSuccess(for: .deArrow, videoId: "abc", itemCount: 1)
        let health = ServiceHealthStore.shared.health(for: .deArrow)
        #expect(health.status == .healthy)
        #expect(health.lastVideoId == "abc")
        #expect(ServiceKind.allCases.count == 5)
    }

    @Test("InnerTube and BotGuard have display metadata and report through the store")
    func coreServiceKinds() {
        let store = makeStore()
        #expect(ServiceKind.innerTube.displayName == "InnerTube")
        #expect(ServiceKind.botGuard.displayName == "BotGuard")
        #expect(ServiceKind.allCases.contains(.innerTube))
        #expect(ServiceKind.allCases.contains(.botGuard))
        #expect(ServiceKind.innerTube.isCommunityService == false)
        #expect(ServiceKind.botGuard.supportsManualRetry == false)
        #expect(ServiceKind.sponsorBlock.isCommunityService)
        #expect(ServiceKind.sponsorBlock.supportsManualRetry)

        let t1 = Date(timeIntervalSince1970: 200)
        let t2 = Date(timeIntervalSince1970: 201)
        store.recordAttempt(for: .innerTube, videoId: "vid-core", at: t1)
        store.recordSuccess(for: .innerTube, videoId: "vid-core", at: t2)
        store.recordAttempt(for: .botGuard, videoId: "vid-core", at: t1)
        store.recordFailure(for: .botGuard, videoId: "vid-core", error: "WAA timeout", at: t2)

        #expect(store.status(for: .innerTube) == .healthy)
        #expect(store.status(for: .botGuard) == .failing)
        #expect(store.health(for: .botGuard).lastError == "WAA timeout")
        #expect(store.health(for: .innerTube).lastVideoId == "vid-core")
    }
}
