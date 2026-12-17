#if os(iOS)
import XCTest
import SmartTubeIOSCore
@testable import SmartTubeIOS

@MainActor
final class TOSPlayerStateStoreTests: XCTestCase {
    func testStop_SetsVMToNilAndPresentationHidden() {
        let store = TOSPlayerStateStore()
        let video = Video(id: "testVideoId", title: "Test", channelTitle: "Test Channel")
        let api = InnerTubeAPI()

        store.play(video: video, api: api)
        XCTAssertNotNil(store.vm)

        store.stop()
        XCTAssertNil(store.vm)
        XCTAssertEqual(store.presentation, .hidden)
        XCTAssertNil(store.currentVideo)
    }

    func testStop_IsIdempotent() {
        let store = TOSPlayerStateStore()
        let video = Video(id: "testVideoId", title: "Test", channelTitle: "Test Channel")
        let api = InnerTubeAPI()

        store.play(video: video, api: api)
        store.stop()
        store.stop()  // must not crash when vm is already nil
        XCTAssertNil(store.vm)
    }

    func testStop_CancelsInFlightViewModelTasks() throws {
        let store = TOSPlayerStateStore()
        let video = Video(id: "testCancelId", title: "Test", channelTitle: "Test Channel")
        store.play(video: video, api: InnerTubeAPI())
        let vm = try XCTUnwrap(store.vm)
        let task = Task {
            while !Task.isCancelled {
                await Task.yield()
            }
        }
        vm.sponsorTask = task

        store.stop()

        XCTAssertTrue(task.isCancelled)
        XCTAssertNil(store.vm)
        XCTAssertEqual(store.presentation, .hidden)
    }
}
#endif
