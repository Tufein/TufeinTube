import Foundation
import Testing

@testable import SmartTubeIOS

// MARK: - VoiceSearchControllerTests (W11)
//
// The controller's state machine is exercised against a fake
// `VoiceDictationEngine` seam — no test touches `SFSpeechRecognizer`,
// `AVAudioEngine`, real authorisation prompts, or the microphone, and
// nothing sleeps (the one in-flight-prompt test polls with `Task.yield`
// until the fake reports the request is pending, then releases it).

@MainActor
final class FakeVoiceDictationEngine: VoiceDictationEngine {
    var supportsDictation = true
    var supportsOnDeviceRecognition = true
    var isRecognizerAvailable = true

    var speechStatus: VoiceAuthorizationStatus = .authorized
    var microphoneStatus: VoiceAuthorizationStatus = .authorized
    var speechRequestResult: VoiceAuthorizationStatus = .authorized
    var microphoneRequestResult: VoiceAuthorizationStatus = .authorized

    private(set) var speechRequestCount = 0
    private(set) var microphoneRequestCount = 0
    private(set) var startOnDeviceFlags: [Bool] = []
    private(set) var stopCount = 0
    var startError: VoiceSearchError?

    /// When true, `requestSpeechAuthorization()` suspends until the test
    /// calls `resumeGatedSpeechRequest(_:)`.
    var gateSpeechRequest = false
    private var speechContinuation: CheckedContinuation<VoiceAuthorizationStatus, Never>?

    private var transcriptHandler: (@MainActor (String, Bool) -> Void)?
    private var errorHandler: (@MainActor (VoiceSearchError) -> Void)?

    func speechAuthorizationStatus() -> VoiceAuthorizationStatus { speechStatus }
    func microphoneAuthorizationStatus() -> VoiceAuthorizationStatus { microphoneStatus }

    func requestSpeechAuthorization() async -> VoiceAuthorizationStatus {
        speechRequestCount += 1
        if gateSpeechRequest {
            return await withCheckedContinuation { continuation in
                speechContinuation = continuation
            }
        }
        return speechRequestResult
    }

    func resumeGatedSpeechRequest(_ status: VoiceAuthorizationStatus) {
        speechContinuation?.resume(returning: status)
        speechContinuation = nil
    }

    // swiftlint:disable:next async_without_await
    func requestMicrophoneAuthorization() async -> VoiceAuthorizationStatus {
        microphoneRequestCount += 1
        return microphoneRequestResult
    }

    func startListening(
        requiresOnDeviceRecognition: Bool,
        onTranscript: @escaping @MainActor (String, Bool) -> Void,
        onError: @escaping @MainActor (VoiceSearchError) -> Void
    ) throws {
        if let startError { throw startError }
        startOnDeviceFlags.append(requiresOnDeviceRecognition)
        transcriptHandler = onTranscript
        errorHandler = onError
    }

    func stopListening() {
        stopCount += 1
        // Handlers are intentionally kept so tests can prove the controller
        // ignores late callbacks after stop.
    }

    /// Simulates the recogniser delivering a partial/final transcript.
    func emitTranscript(_ text: String, isFinal: Bool) {
        transcriptHandler?(text, isFinal)
    }

    /// Simulates a mid-session recognition failure.
    func failSession(_ error: VoiceSearchError) {
        errorHandler?(error)
    }
}

@Suite("VoiceSearchController (W11)")
struct VoiceSearchControllerTests {

    // MARK: - Permission matrix

    @Test("Speech denied → permissionDenied(.speechRecognitionDenied), engine never starts")
    @MainActor func speechDenied() async {
        let engine = FakeVoiceDictationEngine()
        engine.speechStatus = .denied
        let controller = VoiceSearchController(engine: engine)

        await controller.start()

        #expect(controller.state == .permissionDenied(.speechRecognitionDenied))
        #expect(controller.currentError == .speechRecognitionDenied)
        #expect(engine.startOnDeviceFlags.isEmpty)
        #expect(engine.speechRequestCount == 0)  // already determined: no prompt
    }

    @Test("Speech restricted → permissionDenied(.permissionRestricted)")
    @MainActor func speechRestricted() async {
        let engine = FakeVoiceDictationEngine()
        engine.speechStatus = .restricted
        let controller = VoiceSearchController(engine: engine)

        await controller.start()

        #expect(controller.state == .permissionDenied(.permissionRestricted))
        #expect(engine.startOnDeviceFlags.isEmpty)
    }

    @Test("Microphone denied → permissionDenied(.microphoneDenied), engine never starts")
    @MainActor func microphoneDenied() async {
        let engine = FakeVoiceDictationEngine()
        engine.microphoneStatus = .denied
        let controller = VoiceSearchController(engine: engine)

        await controller.start()

        #expect(controller.state == .permissionDenied(.microphoneDenied))
        #expect(engine.startOnDeviceFlags.isEmpty)
    }

    @Test("Not-determined prompts once per permission, then listens when granted")
    @MainActor func notDeterminedThenGranted() async {
        let engine = FakeVoiceDictationEngine()
        engine.speechStatus = .notDetermined
        engine.microphoneStatus = .notDetermined
        let controller = VoiceSearchController(engine: engine)

        await controller.start()

        #expect(controller.state == .listening)
        #expect(controller.isListening)
        #expect(engine.speechRequestCount == 1)
        #expect(engine.microphoneRequestCount == 1)
        #expect(engine.startOnDeviceFlags == [true])
    }

    @Test("Prompt answered with denial → permissionDenied for that permission")
    @MainActor func promptDenied() async {
        let engine = FakeVoiceDictationEngine()
        engine.speechStatus = .notDetermined
        engine.speechRequestResult = .denied
        let controller = VoiceSearchController(engine: engine)

        await controller.start()

        #expect(controller.state == .permissionDenied(.speechRecognitionDenied))
        #expect(engine.microphoneRequestCount == 0)  // mic never reached
        #expect(engine.startOnDeviceFlags.isEmpty)
    }

    @Test("Unsupported platform → failed(.unsupportedPlatform) without prompting")
    @MainActor func unsupported() async {
        let engine = FakeVoiceDictationEngine()
        engine.supportsDictation = false
        let controller = VoiceSearchController(engine: engine)

        await controller.start()

        #expect(controller.state == .failed(.unsupportedPlatform))
        #expect(engine.speechRequestCount == 0)
        #expect(engine.startOnDeviceFlags.isEmpty)
    }

    @Test("Recognizer unavailable → failed(.recognizerUnavailable), engine never starts")
    @MainActor func recognizerUnavailable() async {
        let engine = FakeVoiceDictationEngine()
        engine.isRecognizerAvailable = false
        let controller = VoiceSearchController(engine: engine)

        await controller.start()

        #expect(controller.state == .failed(.recognizerUnavailable))
        #expect(engine.startOnDeviceFlags.isEmpty)
    }

    @Test("Engine start failure surfaces as failed state")
    @MainActor func engineStartFailure() async {
        let engine = FakeVoiceDictationEngine()
        engine.startError = .audioSessionFailed("busy")
        let controller = VoiceSearchController(engine: engine)

        await controller.start()

        #expect(controller.state == .failed(.audioSessionFailed("busy")))
    }

    @Test("dismissError returns a denied/failed controller to idle")
    @MainActor func dismissError() async {
        let engine = FakeVoiceDictationEngine()
        engine.speechStatus = .denied
        let controller = VoiceSearchController(engine: engine)

        await controller.start()
        #expect(controller.state == .permissionDenied(.speechRecognitionDenied))

        controller.dismissError()
        #expect(controller.state == .idle)
        #expect(controller.currentError == nil)
    }

    // MARK: - Transcripts

    @Test("Interim transcripts stream without stopping; final transcript stops once")
    @MainActor func interimAndFinalTranscripts() async {
        let engine = FakeVoiceDictationEngine()
        let controller = VoiceSearchController(engine: engine)
        var received: [(String, Bool)] = []
        controller.onTranscript = { text, isFinal in received.append((text, isFinal)) }

        await controller.start()
        #expect(controller.state == .listening)

        engine.emitTranscript("hello", isFinal: false)
        #expect(controller.transcript == "hello")
        #expect(controller.state == .listening)
        #expect(engine.stopCount == 0)

        engine.emitTranscript("hello world", isFinal: true)
        #expect(controller.transcript == "hello world")
        #expect(controller.state == .idle)
        #expect(engine.stopCount == 1)

        #expect(received.count == 2)
        #expect(received[0].0 == "hello" && received[0].1 == false)
        #expect(received[1].0 == "hello world" && received[1].1 == true)
    }

    @Test("Late transcript after stop is ignored")
    @MainActor func lateTranscriptAfterStopIgnored() async {
        let engine = FakeVoiceDictationEngine()
        let controller = VoiceSearchController(engine: engine)
        var received: [String] = []
        controller.onTranscript = { text, _ in received.append(text) }

        await controller.start()
        engine.emitTranscript("draft", isFinal: false)
        controller.stop()
        #expect(controller.state == .idle)

        engine.emitTranscript("too late", isFinal: true)

        #expect(controller.transcript == "draft")
        #expect(received == ["draft"])
    }

    @Test("Mid-session recognition error → failed state, transcript kept")
    @MainActor func recognitionErrorWhileListening() async {
        let engine = FakeVoiceDictationEngine()
        let controller = VoiceSearchController(engine: engine)

        await controller.start()
        engine.emitTranscript("partial", isFinal: false)
        engine.failSession(.recognitionFailed("network down"))

        #expect(controller.state == .failed(.recognitionFailed("network down")))
        #expect(controller.transcript == "partial")
    }

    @Test("Late error after final transcript does not overwrite success")
    @MainActor func lateErrorAfterFinalIgnored() async {
        let engine = FakeVoiceDictationEngine()
        let controller = VoiceSearchController(engine: engine)

        await controller.start()
        engine.emitTranscript("done", isFinal: true)
        #expect(controller.state == .idle)

        engine.failSession(.recognitionFailed("cancelled"))

        #expect(controller.state == .idle)
        #expect(controller.currentError == nil)
    }

    // MARK: - Stop / start idempotence

    @Test("stop() is idempotent — engine stopped exactly once per session")
    @MainActor func stopIdempotence() async {
        let engine = FakeVoiceDictationEngine()
        let controller = VoiceSearchController(engine: engine)

        controller.stop()  // idle stop: no engine call
        #expect(engine.stopCount == 0)
        #expect(controller.state == .idle)

        await controller.start()
        controller.stop()
        controller.stop()
        controller.stop()

        #expect(engine.stopCount == 1)
        #expect(controller.state == .idle)
    }

    @Test("start() while already listening is a no-op")
    @MainActor func startWhileListeningIsNoOp() async {
        let engine = FakeVoiceDictationEngine()
        let controller = VoiceSearchController(engine: engine)

        await controller.start()
        await controller.start()

        #expect(controller.state == .listening)
        #expect(engine.startOnDeviceFlags.count == 1)
    }

    @Test("stop() during a permission prompt abandons the pending start")
    @MainActor func stopDuringPermissionPrompt() async {
        let engine = FakeVoiceDictationEngine()
        engine.speechStatus = .notDetermined
        engine.gateSpeechRequest = true
        let controller = VoiceSearchController(engine: engine)

        let startTask = Task { await controller.start() }
        // Wait (by yielding, never sleeping) until the prompt is in flight.
        while engine.speechRequestCount == 0 {
            await Task.yield()
        }
        #expect(controller.state == .requestingPermission)

        controller.stop()
        engine.resumeGatedSpeechRequest(.authorized)
        await startTask.value

        #expect(controller.state == .idle)
        #expect(engine.startOnDeviceFlags.isEmpty)
    }

    // MARK: - On-device preference

    @Test("On-device preferred + supported → requiresOnDeviceRecognition true")
    @MainActor func onDevicePreferredAndSupported() async {
        let engine = FakeVoiceDictationEngine()
        let controller = VoiceSearchController(engine: engine, preferOnDeviceRecognition: true)

        await controller.start()

        #expect(engine.startOnDeviceFlags == [true])
        #expect(controller.isOnDeviceRecognitionActive)
    }

    @Test("On-device preferred but unsupported → honest fallback to server recognition")
    @MainActor func onDevicePreferenceFallback() async {
        let engine = FakeVoiceDictationEngine()
        engine.supportsOnDeviceRecognition = false
        let controller = VoiceSearchController(engine: engine, preferOnDeviceRecognition: true)

        await controller.start()

        #expect(controller.state == .listening)
        #expect(engine.startOnDeviceFlags == [false])
        #expect(controller.isOnDeviceRecognitionActive == false)
        #expect(controller.onDeviceRecognitionSupported == false)
    }

    @Test("On-device not preferred → server recognition even when supported")
    @MainActor func onDeviceNotPreferred() async {
        let engine = FakeVoiceDictationEngine()
        let controller = VoiceSearchController(engine: engine, preferOnDeviceRecognition: false)

        await controller.start()

        #expect(engine.startOnDeviceFlags == [false])
        #expect(controller.isOnDeviceRecognitionActive == false)
    }
}
