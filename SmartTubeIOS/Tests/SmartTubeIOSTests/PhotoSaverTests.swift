import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - PhotoSaverTests (V3 player screenshot)
//
// `PhotoSaver`'s authorization/error mapping against a fake
// `PhotoLibraryWriting` — no live photo library, no simulator Photos
// behavior, no sleeps. Capture itself (WKWebView snapshot /
// AVAssetImageGenerator) needs live players and is not exercised here.

private final class FakePhotoLibraryWriter: PhotoLibraryWriting, @unchecked Sendable {
    private struct State {
        var status: PhotoAccessStatus
        var requestResult: PhotoAccessStatus
        var writeFailureMessage: String?
        var writeTypedError: PhotoSaverError?
        var requestCount = 0
        var writeCount = 0
        var writtenData: Data?
    }

    private let lock = NSLock()
    private var state: State

    init(
        status: PhotoAccessStatus,
        requestResult: PhotoAccessStatus = .denied,
        writeFailureMessage: String? = nil,
        writeTypedError: PhotoSaverError? = nil
    ) {
        state = State(
            status: status,
            requestResult: requestResult,
            writeFailureMessage: writeFailureMessage,
            writeTypedError: writeTypedError)
    }

    var requestCount: Int { lock.withLock { state.requestCount } }
    var writeCount: Int { lock.withLock { state.writeCount } }
    var writtenData: Data? { lock.withLock { state.writtenData } }

    func authorizationStatus() -> PhotoAccessStatus {
        lock.withLock { state.status }
    }

    // swiftlint:disable:next async_without_await
    func requestAuthorization() async -> PhotoAccessStatus {
        lock.withLock {
            state.requestCount += 1
            return state.requestResult
        }
    }

    // swiftlint:disable:next async_without_await
    func writeImageData(_ data: Data) async throws {
        try lock.withLock {
            state.writeCount += 1
            state.writtenData = data
            if let writeTypedError = state.writeTypedError {
                throw writeTypedError
            }
            if let writeFailureMessage = state.writeFailureMessage {
                throw NSError(
                    domain: "FakePhotoLibrary", code: 7,
                    userInfo: [NSLocalizedDescriptionKey: writeFailureMessage])
            }
        }
    }
}

private let tinyPNGData = Data([0x89, 0x50, 0x4E, 0x47])

@Suite("PhotoAccessStatus mapping")
struct PhotoAccessStatusMappingTests {

    @Test("PHAuthorizationStatus raw values map to the matching case")
    func rawValuesMap() {
        #expect(PhotoAccessStatus(photoKitRawValue: 0) == .notDetermined)
        #expect(PhotoAccessStatus(photoKitRawValue: 1) == .restricted)
        #expect(PhotoAccessStatus(photoKitRawValue: 2) == .denied)
        #expect(PhotoAccessStatus(photoKitRawValue: 3) == .authorized)
        #expect(PhotoAccessStatus(photoKitRawValue: 4) == .limited)
        #expect(PhotoAccessStatus(photoKitRawValue: 99) == .unknown)
        #expect(PhotoAccessStatus(photoKitRawValue: -1) == .unknown)
    }

    @Test("Only authorized and limited count as granted")
    func grantedCases() {
        #expect(PhotoAccessStatus.authorized.isGranted)
        #expect(PhotoAccessStatus.limited.isGranted)
        #expect(!PhotoAccessStatus.notDetermined.isGranted)
        #expect(!PhotoAccessStatus.denied.isGranted)
        #expect(!PhotoAccessStatus.restricted.isGranted)
        #expect(!PhotoAccessStatus.unknown.isGranted)
    }
}

@Suite("PhotoSaver authorization and error mapping")
@MainActor
struct PhotoSaverTests {

    @Test("Already authorized writes without requesting permission")
    func authorizedWritesDirectly() async throws {
        let writer = FakePhotoLibraryWriter(status: .authorized)
        let saver = PhotoSaver(writer: writer)

        try await saver.save(imageData: tinyPNGData)

        #expect(writer.requestCount == 0)
        #expect(writer.writeCount == 1)
        #expect(writer.writtenData == tinyPNGData)
    }

    @Test("Limited access also writes without requesting")
    func limitedWritesDirectly() async throws {
        let writer = FakePhotoLibraryWriter(status: .limited)
        let saver = PhotoSaver(writer: writer)

        try await saver.save(imageData: tinyPNGData)

        #expect(writer.requestCount == 0)
        #expect(writer.writeCount == 1)
    }

    @Test("Undetermined asks once and writes when granted")
    func undeterminedThenGrantedWrites() async throws {
        let writer = FakePhotoLibraryWriter(status: .notDetermined, requestResult: .authorized)
        let saver = PhotoSaver(writer: writer)

        try await saver.save(imageData: tinyPNGData)

        #expect(writer.requestCount == 1)
        #expect(writer.writeCount == 1)
        #expect(writer.writtenData == tinyPNGData)
    }

    @Test("Undetermined then denied throws accessDenied and never writes")
    func undeterminedThenDeniedThrows() async {
        let writer = FakePhotoLibraryWriter(status: .notDetermined, requestResult: .denied)
        let saver = PhotoSaver(writer: writer)

        await #expect(throws: PhotoSaverError.accessDenied) {
            try await saver.save(imageData: tinyPNGData)
        }
        #expect(writer.requestCount == 1)
        #expect(writer.writeCount == 0)
    }

    @Test("Denied, restricted and unknown fail closed without prompting or writing")
    func deniedFamilyFailsClosed() async {
        for status in [PhotoAccessStatus.denied, .restricted, .unknown] {
            let writer = FakePhotoLibraryWriter(status: status, requestResult: .authorized)
            let saver = PhotoSaver(writer: writer)

            await #expect(throws: PhotoSaverError.accessDenied) {
                try await saver.save(imageData: tinyPNGData)
            }
            #expect(writer.requestCount == 0)
            #expect(writer.writeCount == 0)
        }
    }

    @Test("Empty image data throws emptyImageData before touching the library")
    func emptyDataThrows() async {
        let writer = FakePhotoLibraryWriter(status: .authorized)
        let saver = PhotoSaver(writer: writer)

        await #expect(throws: PhotoSaverError.emptyImageData) {
            try await saver.save(imageData: Data())
        }
        #expect(writer.requestCount == 0)
        #expect(writer.writeCount == 0)
    }

    @Test("A generic library failure maps to writeFailed with its description")
    func genericWriteFailureMaps() async {
        let writer = FakePhotoLibraryWriter(status: .authorized, writeFailureMessage: "disk full (fake)")
        let saver = PhotoSaver(writer: writer)

        await #expect(throws: PhotoSaverError.writeFailed("disk full (fake)")) {
            try await saver.save(imageData: tinyPNGData)
        }
        #expect(writer.writeCount == 1)
    }

    @Test("A typed PhotoSaverError from the writer passes through unchanged")
    func typedWriteFailurePassesThrough() async {
        let writer = FakePhotoLibraryWriter(status: .authorized, writeTypedError: .unsupportedPlatform)
        let saver = PhotoSaver(writer: writer)

        await #expect(throws: PhotoSaverError.unsupportedPlatform) {
            try await saver.save(imageData: tinyPNGData)
        }
        #expect(writer.writeCount == 1)
    }
}
