import Foundation
import SmartTubeIOSCore
import os

#if os(iOS)
import Photos
#endif

private let photoSaverLog = Logger(subsystem: appSubsystem, category: "PhotoSaver")

// MARK: - PhotoAccessStatus

/// Platform-neutral projection of `PHAuthorizationStatus` (Photos, add-only
/// access). Raw values mirror `PHAuthorizationStatus`'s documented cases
/// (notDetermined/restricted/denied/authorized/limited) so the production
/// mapping is a single `rawValue` hop and the mapping itself stays pure and
/// unit-testable without a photo library.
public enum PhotoAccessStatus: Equatable, Sendable {
    case notDetermined
    case restricted
    case denied
    case authorized
    case limited
    case unknown

    public var isGranted: Bool {
        self == .authorized || self == .limited
    }

    public init(photoKitRawValue: Int) {
        switch photoKitRawValue {
        case 0: self = .notDetermined
        case 1: self = .restricted
        case 2: self = .denied
        case 3: self = .authorized
        case 4: self = .limited
        default: self = .unknown
        }
    }
}

// MARK: - PhotoSaverError

/// Typed failures surfaced by `PhotoSaver.save(imageData:)` so callers can
/// show honest feedback instead of a generic failure.
public enum PhotoSaverError: Error, Equatable, Sendable {
    /// Add-only Photos access is denied, restricted, or still undetermined
    /// after the system prompt. The user can allow it in
    /// Settings → Privacy & Security → Photos.
    case accessDenied
    /// The caller handed over no image bytes to write.
    case emptyImageData
    /// Saving to Photos is only wired up on iOS (mirrors the downloads
    /// photo-save path, which is likewise iOS-only).
    case unsupportedPlatform
    /// `PHPhotoLibrary.performChanges` reported a failure carrying this
    /// underlying description.
    case writeFailed(String)
}

// MARK: - PhotoLibraryWriting

/// Seam over `PHPhotoLibrary` so `PhotoSaver`'s authorization/error mapping
/// can be unit-tested with a fake — no live photo library (and no simulator
/// Photos behavior) involved.
public protocol PhotoLibraryWriting: Sendable {
    func authorizationStatus() -> PhotoAccessStatus
    func requestAuthorization() async -> PhotoAccessStatus
    func writeImageData(_ data: Data) async throws
}

/// Production `PHPhotoLibrary` writer (iOS only; other platforms fail
/// closed with `.restricted` / `.unsupportedPlatform`, matching how
/// `VideoDownloadService` treats non-iOS photo saves).
///
/// Duplication note for the integrator: the add-only authorization request
/// and the `performChanges` continuation below deliberately mirror
/// `VideoDownloadService.requestPhotoAddAccess` /
/// `saveToPhotoLibrary(fileURL:)` (which saves *files* / videos and is
/// compiled out unless `ENABLE_DOWNLOADS`). This helper saves raw image
/// *data* for screenshots; if the two ever need to converge, that service
/// is the place to unify them.
public struct SystemPhotoLibraryWriter: PhotoLibraryWriting {

    public init() {}

    public func authorizationStatus() -> PhotoAccessStatus {
        #if os(iOS)
        PhotoAccessStatus(photoKitRawValue: PHPhotoLibrary.authorizationStatus(for: .addOnly).rawValue)
        #else
        .restricted
        #endif
    }

    public func requestAuthorization() async -> PhotoAccessStatus {
        #if os(iOS)
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        return PhotoAccessStatus(photoKitRawValue: status.rawValue)
        #else
        return .restricted
        #endif
    }

    /// Nonisolated (this type carries no actor isolation): Photos invokes
    /// the `performChanges` closures on its own serial queue, and
    /// actor-isolated closures there crash on a libdispatch queue assertion
    /// — the same reason `VideoDownloadService.saveToPhotoLibrary` is
    /// `nonisolated`.
    public func writeImageData(_ data: Data) async throws {
        #if os(iOS)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges(
                {
                    // No `creationRequestForAsset(fromImageData:)` exists on
                    // PHAssetChangeRequest — the data-based creation API is
                    // PHAssetCreationRequest + addResource (iOS-typechecked).
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .photo, data: data, options: nil)
                },
                completionHandler: { success, error in
                    if let error {
                        let nsErr = error as NSError
                        photoSaverLog.error(
                            "[screenshot] ❌ PHPhotoLibrary save error: domain=\(nsErr.domain, privacy: .public) code=\(nsErr.code, privacy: .public) desc=\(nsErr.localizedDescription, privacy: .public)"
                        )
                        continuation.resume(throwing: PhotoSaverError.writeFailed(error.localizedDescription))
                    } else if success {
                        continuation.resume()
                    } else {
                        // success=false, error=nil: permission lost between
                        // the authorization check and the write.
                        photoSaverLog.error(
                            "[screenshot] ❌ PHPhotoLibrary performChanges returned success=false with no error — likely permission denied"
                        )
                        continuation.resume(throwing: PhotoSaverError.accessDenied)
                    }
                })
        }
        #else
        throw PhotoSaverError.unsupportedPlatform
        #endif
    }
}

// MARK: - PhotoSaver

/// Saves an encoded image (PNG/JPEG bytes) to the user's Photos library
/// with add-only permission — the app never reads the library.
///
/// Authorization flow mirrors `VideoDownloadService.requestPhotoAddAccess`:
/// already-authorized (including limited) writes immediately; undetermined
/// asks the system once; denied/restricted/unknown fail closed as
/// `.accessDenied` *without* prompting or attempting a write.
@MainActor
public struct PhotoSaver {

    private let writer: any PhotoLibraryWriting

    public init(writer: any PhotoLibraryWriting = SystemPhotoLibraryWriter()) {
        self.writer = writer
    }

    /// - Throws: `PhotoSaverError` (`.accessDenied`, `.emptyImageData`,
    ///   `.unsupportedPlatform`, `.writeFailed`).
    public func save(imageData data: Data) async throws {
        guard !data.isEmpty else {
            throw PhotoSaverError.emptyImageData
        }
        switch writer.authorizationStatus() {
        case .authorized, .limited:
            break
        case .notDetermined:
            photoSaverLog.notice("[screenshot] Requesting Photos add-only permission")
            let result = await writer.requestAuthorization()
            guard result.isGranted else {
                photoSaverLog.error("[screenshot] ❌ Photos permission not granted after request")
                throw PhotoSaverError.accessDenied
            }
        case .denied, .restricted, .unknown:
            photoSaverLog.error("[screenshot] ❌ Photos add-only access not granted")
            throw PhotoSaverError.accessDenied
        }
        do {
            try await writer.writeImageData(data)
        } catch let error as PhotoSaverError {
            throw error
        } catch {
            throw PhotoSaverError.writeFailed(error.localizedDescription)
        }
        photoSaverLog.notice("[screenshot] ✅ saved \(data.count, privacy: .public) bytes to Photos")
    }
}
