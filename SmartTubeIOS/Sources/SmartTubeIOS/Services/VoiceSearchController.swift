import Foundation
import Observation
import SmartTubeIOSCore
import os

private let voiceSearchLog = Logger(subsystem: appSubsystem, category: "VoiceSearch")

// MARK: - VoiceAuthorizationStatus

/// Platform-neutral authorisation state for one of the two independent
/// permissions dictation needs: speech recognition (`SFSpeechRecognizer`)
/// and the microphone (`AVAudioSession` record permission on iOS).
///
/// Speech has a real `.restricted` state (parental controls / MDM);
/// the microphone on iOS only distinguishes undetermined/granted/denied,
/// so engines map "no API for restricted" to `.denied` on that side.
public enum VoiceAuthorizationStatus: Equatable, Sendable {
    case notDetermined
    case denied
    case restricted
    case authorized
}

// MARK: - VoiceSearchError

/// Honest failure kinds for voice search. The UI maps each case to its own
/// guidance copy (and a Settings deep-link for the permission cases) instead
/// of a generic "something went wrong".
public enum VoiceSearchError: Error, Equatable, Sendable {
    /// Dictation is not available at all on this platform/device
    /// (no Speech framework, or no recogniser for the current locale).
    case unsupportedPlatform
    /// The user (or a prior prompt) denied speech-recognition authorisation.
    case speechRecognitionDenied
    /// The user denied microphone access.
    case microphoneDenied
    /// Authorisation is restricted by device policy (parental controls/MDM).
    case permissionRestricted
    /// The recogniser exists but reports itself unavailable (e.g. no network
    /// for server-based recognition, or on-device assets missing).
    case recognizerUnavailable
    /// Recognition failed mid-session (network, server, recogniser limits…).
    case recognitionFailed(String)
    /// Configuring/activating the audio session failed.
    case audioSessionFailed(String)

    /// Whether this error is a permission denial/restriction and should route
    /// the UI to the `.permissionDenied` controller state.
    var isPermissionError: Bool {
        switch self {
        case .speechRecognitionDenied, .microphoneDenied, .permissionRestricted:
            return true
        case .unsupportedPlatform, .recognizerUnavailable,
            .recognitionFailed, .audioSessionFailed:
            return false
        }
    }
}

// MARK: - VoiceDictationEngine (seam)

/// Seam between `VoiceSearchController`'s platform-neutral state machine and
/// the real Speech/AVFoundation stack. Production uses
/// `SystemVoiceDictationEngine` (iOS only); unit tests inject a fake so no
/// test ever touches `SFSpeechRecognizer`, `AVAudioEngine` or the microphone.
///
/// Contract:
/// - Methods are called on the main actor (`@MainActor` protocol).
/// - `startListening` throws only for synchronous setup failures
///   (audio-session configuration, recogniser unavailable). Once it returns,
///   failures are reported through `onError`.
/// - The engine must be fully stopped (audio engine halted, tap removed,
///   recognition task cancelled) *before* invoking `onError`, and must not
///   invoke either callback after `stopListening()` returns. Late callbacks
///   are still tolerated (the controller guards on its own state), but the
///   engine should honour this so the microphone never outlives a session.
@MainActor
public protocol VoiceDictationEngine: AnyObject {
    /// False on platforms without dictation (macOS/tvOS stub, missing Speech).
    var supportsDictation: Bool { get }
    /// Whether `SFSpeechRecognizer.supportsOnDeviceRecognition` is true.
    var supportsOnDeviceRecognition: Bool { get }
    /// Whether the recogniser currently reports `isAvailable == true`.
    var isRecognizerAvailable: Bool { get }

    func speechAuthorizationStatus() -> VoiceAuthorizationStatus
    func microphoneAuthorizationStatus() -> VoiceAuthorizationStatus
    func requestSpeechAuthorization() async -> VoiceAuthorizationStatus
    func requestMicrophoneAuthorization() async -> VoiceAuthorizationStatus

    /// Begins capture + recognition. `onTranscript` receives interim
    /// (`isFinal == false`) and final (`isFinal == true`) transcripts;
    /// after a final transcript the engine stops itself.
    func startListening(
        requiresOnDeviceRecognition: Bool,
        onTranscript: @escaping @MainActor (String, Bool) -> Void,
        onError: @escaping @MainActor (VoiceSearchError) -> Void
    ) throws

    /// Stops capture + recognition. Must be idempotent.
    func stopListening()
}

// MARK: - VoiceSearchState

public enum VoiceSearchState: Equatable, Sendable {
    case idle
    case requestingPermission
    case listening
    /// Speech/mic authorisation is denied or restricted; the UI should show
    /// the permission guidance (with a Settings link where applicable).
    case permissionDenied(VoiceSearchError)
    case failed(VoiceSearchError)
}

// MARK: - VoiceSearchController

/// Drives microphone dictation for the search field.
///
/// Permission model: dictation needs *both* speech-recognition authorisation
/// and microphone permission. `start()` checks speech first, then the
/// microphone, prompting (once) for whichever is still `.notDetermined`.
/// Denied/restricted at either step lands in `.permissionDenied` with the
/// specific error — never a silent no-op.
///
/// Transcript model: interim and final transcripts are published to
/// `transcript` and forwarded to `onTranscript`. The view streams them into
/// the search query (which drives the existing debounced suggestions flow)
/// but only runs the full search on stop/final, exactly like a typed query
/// only searches on submit — so dictation never double-searches.
///
/// On-device model: `preferOnDeviceRecognition` (default true) asks for
/// `requiresOnDeviceRecognition` when the engine supports it; when it does
/// not, the controller honestly falls back to server-based recognition
/// (`isOnDeviceRecognitionActive == false`) instead of failing.
@MainActor
@Observable
public final class VoiceSearchController {

    public private(set) var state: VoiceSearchState = .idle
    /// Latest transcript (interim or final) of the current/last session.
    public private(set) var transcript: String = ""
    /// Whether the current/last session actually used on-device recognition.
    public private(set) var isOnDeviceRecognitionActive: Bool = false
    /// The on-device preference this controller was created with.
    public let preferOnDeviceRecognition: Bool

    /// Receives every transcript update: `(text, isFinal)`.
    public var onTranscript: (@MainActor (String, Bool) -> Void)?

    private let engine: any VoiceDictationEngine
    /// Bumped on every start/stop so an async `start()` that is still awaiting
    /// a permission prompt can notice a `stop()` and abandon ship.
    private var sessionGeneration = 0

    public init(
        engine: (any VoiceDictationEngine)? = nil,
        preferOnDeviceRecognition: Bool = true
    ) {
        self.engine = engine ?? Self.makeDefaultEngine()
        self.preferOnDeviceRecognition = preferOnDeviceRecognition
    }

    private static func makeDefaultEngine() -> any VoiceDictationEngine {
        #if os(iOS) && canImport(Speech) && canImport(AVFoundation)
        return SystemVoiceDictationEngine()
        #else
        return UnsupportedVoiceDictationEngine()
        #endif
    }

    // MARK: Derived state

    public var isListening: Bool { state == .listening }

    /// The error to surface to the user, if any (denied or failed).
    public var currentError: VoiceSearchError? {
        switch state {
        case .permissionDenied(let error), .failed(let error):
            return error
        case .idle, .requestingPermission, .listening:
            return nil
        }
    }

    /// Whether `supportsOnDeviceRecognition` is available on this device.
    public var onDeviceRecognitionSupported: Bool { engine.supportsOnDeviceRecognition }

    /// Dismisses a surfaced error (e.g. after the user acknowledges the
    /// alert), returning the controller to `.idle`. No-op otherwise.
    public func dismissError() {
        guard currentError != nil else { return }
        state = .idle
    }

    // MARK: Start / stop

    /// Requests any missing permissions and begins dictation.
    /// Idempotent while listening or while a permission prompt is in flight.
    public func start() async {
        guard state != .listening, state != .requestingPermission else { return }
        transcript = ""
        isOnDeviceRecognitionActive = false

        guard engine.supportsDictation else {
            voiceSearchLog.error("Voice dictation unsupported on this platform")
            state = .failed(.unsupportedPlatform)
            return
        }

        sessionGeneration += 1
        let generation = sessionGeneration
        state = .requestingPermission

        // 1. Speech-recognition authorisation.
        var speech = engine.speechAuthorizationStatus()
        if speech == .notDetermined {
            speech = await engine.requestSpeechAuthorization()
        }
        guard generation == sessionGeneration else { return }  // stopped mid-prompt
        guard speech == .authorized else {
            state = .permissionDenied(Self.permissionError(for: speech, isSpeech: true))
            return
        }

        // 2. Microphone permission.
        var microphone = engine.microphoneAuthorizationStatus()
        if microphone == .notDetermined {
            microphone = await engine.requestMicrophoneAuthorization()
        }
        guard generation == sessionGeneration else { return }
        guard microphone == .authorized else {
            state = .permissionDenied(Self.permissionError(for: microphone, isSpeech: false))
            return
        }

        // 3. Recogniser must actually be available right now.
        guard engine.isRecognizerAvailable else {
            state = .failed(.recognizerUnavailable)
            return
        }

        // 4. On-device if preferred *and* supported; otherwise an honest
        //    fallback to server-based recognition (never a hard failure).
        let useOnDevice = preferOnDeviceRecognition && engine.supportsOnDeviceRecognition
        isOnDeviceRecognitionActive = useOnDevice

        do {
            try engine.startListening(
                requiresOnDeviceRecognition: useOnDevice,
                onTranscript: { [weak self] text, isFinal in
                    self?.handleTranscript(text, isFinal: isFinal)
                },
                onError: { [weak self] error in
                    self?.handleEngineError(error)
                }
            )
            guard generation == sessionGeneration else {
                // Stopped while the engine was starting: undo immediately.
                engine.stopListening()
                return
            }
            state = .listening
            voiceSearchLog.debug("Dictation started (onDevice: \(useOnDevice, privacy: .public))")
        } catch let error as VoiceSearchError {
            state = error.isPermissionError ? .permissionDenied(error) : .failed(error)
        } catch {
            state = .failed(.recognitionFailed(error.localizedDescription))
        }
    }

    /// Stops dictation if active. Idempotent: calling `stop()` when idle (or
    /// repeatedly) is a no-op and never double-stops the engine. Stopping
    /// while a permission prompt is in flight cancels the pending start.
    public func stop() {
        sessionGeneration += 1
        switch state {
        case .listening:
            engine.stopListening()
            state = .idle
        case .requestingPermission:
            state = .idle
        case .idle, .permissionDenied, .failed:
            break
        }
    }

    /// Toggles dictation (mic button).
    public func toggle() async {
        if isListening {
            stop()
        } else {
            await start()
        }
    }

    // MARK: Engine callbacks

    private func handleTranscript(_ text: String, isFinal: Bool) {
        guard state == .listening else { return }
        transcript = text
        onTranscript?(text, isFinal)
        if isFinal {
            // The engine stops itself after a final result; make sure the
            // controller agrees even if a fake/odd engine does not.
            engine.stopListening()
            state = .idle
        }
    }

    private func handleEngineError(_ error: VoiceSearchError) {
        // Ignore late errors (e.g. a cancel error racing a final transcript
        // that already returned us to `.idle`).
        guard state == .listening else { return }
        voiceSearchLog.error("Dictation failed: \(error.localizedDescription, privacy: .public)")
        state = error.isPermissionError ? .permissionDenied(error) : .failed(error)
    }

    // MARK: Mapping

    private static func permissionError(
        for status: VoiceAuthorizationStatus,
        isSpeech: Bool
    ) -> VoiceSearchError {
        switch status {
        case .restricted:
            return .permissionRestricted
        case .denied, .notDetermined:
            // `.notDetermined` here means the request came back without a
            // grant (dismissed prompt); treat it like a denial rather than
            // silently doing nothing.
            return isSpeech ? .speechRecognitionDenied : .microphoneDenied
        case .authorized:
            // Unreachable: callers only map non-authorized statuses.
            return isSpeech ? .speechRecognitionDenied : .microphoneDenied
        }
    }
}

// MARK: - UnsupportedVoiceDictationEngine (stub)

/// Engine used on platforms where dictation is unavailable (macOS, tvOS, or
/// any build without Speech/AVFoundation). Reports `supportsDictation == false`
/// so the controller surfaces `.failed(.unsupportedPlatform)` honestly.
@MainActor
final class UnsupportedVoiceDictationEngine: VoiceDictationEngine {
    var supportsDictation: Bool { false }
    var supportsOnDeviceRecognition: Bool { false }
    var isRecognizerAvailable: Bool { false }

    func speechAuthorizationStatus() -> VoiceAuthorizationStatus { .denied }
    func microphoneAuthorizationStatus() -> VoiceAuthorizationStatus { .denied }

    // swiftlint:disable:next async_without_await
    func requestSpeechAuthorization() async -> VoiceAuthorizationStatus { .denied }
    // swiftlint:disable:next async_without_await
    func requestMicrophoneAuthorization() async -> VoiceAuthorizationStatus { .denied }

    func startListening(
        requiresOnDeviceRecognition: Bool,
        onTranscript: @escaping @MainActor (String, Bool) -> Void,
        onError: @escaping @MainActor (VoiceSearchError) -> Void
    ) throws {
        throw VoiceSearchError.unsupportedPlatform
    }

    func stopListening() {}
}

// MARK: - SystemVoiceDictationEngine (iOS, Speech + AVFoundation)

#if os(iOS) && canImport(Speech) && canImport(AVFoundation)
import AVFoundation
import Speech

/// Production engine: `SFSpeechRecognizer` + `AVAudioEngine` input tap.
///
/// The Speech callback API is callback-based by design; results/errors hop
/// to the main actor (once, with their text already extracted) before being
/// forwarded to the controller, so the controller's `@MainActor` callbacks
/// fire synchronously in-session. A monotonically increasing session token
/// drops any callback that arrives after stop/final — the recognition task
/// reports a "cancelled" error when we cancel it, and that must never
/// surface as a user-visible failure after a successful dictation.
@MainActor
final class SystemVoiceDictationEngine: VoiceDictationEngine {

    private var recognizer: SFSpeechRecognizer?
    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var transcriptHandler: (@MainActor (String, Bool) -> Void)?
    private var errorHandler: (@MainActor (VoiceSearchError) -> Void)?
    private var sessionToken = 0

    init() {
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: Locale.current.identifier))
    }

    var supportsDictation: Bool { recognizer != nil }
    var supportsOnDeviceRecognition: Bool { recognizer?.supportsOnDeviceRecognition ?? false }
    var isRecognizerAvailable: Bool { recognizer?.isAvailable ?? false }

    // MARK: Authorisation

    func speechAuthorizationStatus() -> VoiceAuthorizationStatus {
        Self.map(SFSpeechRecognizer.authorizationStatus())
    }

    func requestSpeechAuthorization() async -> VoiceAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: Self.map(status))
            }
        }
    }

    func microphoneAuthorizationStatus() -> VoiceAuthorizationStatus {
        Self.map(AVAudioApplication.shared.recordPermission)
    }

    func requestMicrophoneAuthorization() async -> VoiceAuthorizationStatus {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted ? .authorized : .denied)
            }
        }
    }

    private static func map(_ status: SFSpeechRecognizerAuthorizationStatus) -> VoiceAuthorizationStatus {
        switch status {
        case .authorized: return .authorized
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .denied
        }
    }

    private static func map(_ permission: AVAudioApplication.recordPermission) -> VoiceAuthorizationStatus {
        switch permission {
        case .granted: return .authorized
        case .denied: return .denied
        case .undetermined: return .notDetermined
        @unknown default: return .denied
        }
    }

    // MARK: Recognition session

    func startListening(
        requiresOnDeviceRecognition: Bool,
        onTranscript: @escaping @MainActor (String, Bool) -> Void,
        onError: @escaping @MainActor (VoiceSearchError) -> Void
    ) throws {
        guard let recognizer, recognizer.isAvailable else {
            throw VoiceSearchError.recognizerUnavailable
        }

        teardownAudio()
        sessionToken += 1
        let token = sessionToken
        transcriptHandler = onTranscript
        errorHandler = onError

        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            teardownAudio()
            sessionToken += 1
            transcriptHandler = nil
            errorHandler = nil
            throw VoiceSearchError.audioSessionFailed(error.localizedDescription)
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // Only require on-device when actually supported; the controller has
        // already applied the same rule, this is belt-and-braces so the
        // recogniser can never hard-fail on an unsupported requirement.
        request.requiresOnDeviceRecognition =
            requiresOnDeviceRecognition && recognizer.supportsOnDeviceRecognition
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { buffer, _ in
            request.append(buffer)
        }
        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            teardownAudio()
            sessionToken += 1
            transcriptHandler = nil
            errorHandler = nil
            throw VoiceSearchError.audioSessionFailed(error.localizedDescription)
        }

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            // Extract Sendable values before hopping to the main actor; the
            // `SFResult`/`Error` themselves never cross the boundary.
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let errorMessage = error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let text {
                    self.handleResult(text: text, isFinal: isFinal, token: token)
                } else if let errorMessage {
                    self.handleRecognitionFailure(message: errorMessage, token: token)
                }
            }
        }
    }

    func stopListening() {
        teardownAudio()
        sessionToken += 1
        transcriptHandler = nil
        errorHandler = nil
        try? AVAudioSession.sharedInstance().setActive(
            false, options: .notifyOthersOnDeactivation)
    }

    // MARK: Session plumbing (main actor)

    private func handleResult(text: String, isFinal: Bool, token: Int) {
        guard token == sessionToken, let transcriptHandler else { return }
        transcriptHandler(text, isFinal)
        if isFinal {
            // Normally the controller calls `stopListening()` from its own
            // final-transcript handling (bumping the token); if it didn't,
            // finish the session here so capture never lingers.
            finishSession(token: token)
        }
    }

    private func handleRecognitionFailure(message: String, token: Int) {
        guard token == sessionToken else { return }
        let handler = errorHandler
        teardownAudio()
        sessionToken += 1
        transcriptHandler = nil
        errorHandler = nil
        handler?(.recognitionFailed(message))
    }

    private func finishSession(token: Int) {
        guard token == sessionToken else { return }
        teardownAudio()
        sessionToken += 1
        transcriptHandler = nil
        errorHandler = nil
        try? AVAudioSession.sharedInstance().setActive(
            false, options: .notifyOthersOnDeactivation)
    }

    /// Halts capture and cancels recognition. Idempotent. Does not touch the
    /// session token or callbacks — callers own those.
    private func teardownAudio() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
    }
}
#endif
