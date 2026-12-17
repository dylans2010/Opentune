import AVFoundation
import Speech

/// Live on-device dictation for text prompts (e.g. playlist generation).
/// Uses SFSpeechRecognizer with the audio-engine tap; partial results are
/// streamed through `onUpdate` so the field fills in as the user speaks.
@MainActor
final class PromptDictationController: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var isAuthorized = true

    /// Serializes `append`/`endAudio` between the realtime tap thread and the
    /// main actor so the recognition request is never fed after `endAudio`.
    private final class RequestBox: @unchecked Sendable {
        private let lock = NSLock()
        private var request: SFSpeechAudioBufferRecognitionRequest?
        private var accepting = false

        func install(_ request: SFSpeechAudioBufferRecognitionRequest) {
            lock.lock()
            self.request = request
            accepting = true
            lock.unlock()
        }

        func append(_ buffer: AVAudioPCMBuffer) {
            lock.lock()
            defer { lock.unlock() }
            if accepting { request?.append(buffer) }
        }

        func endAudio() {
            lock.lock()
            accepting = false
            request?.endAudio()
            lock.unlock()
        }

        func clear() {
            lock.lock()
            request = nil
            accepting = false
            lock.unlock()
        }
    }

    private let audioEngine = AVAudioEngine()
    private let requestBox = RequestBox()
    private var recognitionTask: SFSpeechRecognitionTask?
    private var baseText = ""
    private var onUpdate: ((String) -> Void)?
    private var isStarting = false
    private var generation = 0

    deinit {
        // AVAudioEngine teardown is thread-safe; stop whatever is running so a
        // dismissed view cannot leave the mic hot.
        audioEngine.inputNode.removeTap(onBus: 0)
        if audioEngine.isRunning { audioEngine.stop() }
    }

    func start(baseText: String, onUpdate: @escaping (String) -> Void) async {
        guard !isRecording, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        self.baseText = baseText
        self.onUpdate = onUpdate
        generation += 1
        let myGeneration = generation

        let speechStatus = await Self.requestSpeechAuthorization()
        guard myGeneration == generation, speechStatus == .authorized else {
            isAuthorized = false
            return
        }
        isAuthorized = true

        let micStatus = await AVAudioApplication.requestRecordPermission()
        guard myGeneration == generation, micStatus else {
            isAuthorized = false
            return
        }

        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            isAuthorized = false
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            isAuthorized = false
            return
        }

        // `outputFormat(forBus:)` can report a zero-rate/zero-channel format
        // until the engine is prepared; `installTap` raises an Objective-C
        // exception (uncatchable in Swift) on an invalid format, so validate
        // and fall back to the hardware input format before tapping.
        let inputNode = audioEngine.inputNode
        var format = inputNode.outputFormat(forBus: 0)
        if format.sampleRate <= 0 || format.channelCount == 0 {
            format = inputNode.inputFormat(forBus: 0)
        }
        guard format.sampleRate > 0, format.channelCount > 0 else {
            isAuthorized = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        requestBox.install(request)

        inputNode.removeTap(onBus: 0)
        // @Sendable is required: a plain closure formed in this @MainActor
        // method inherits MainActor isolation, and AVAudioEngine invokes the
        // tap on the realtime render thread — the executor assertion then
        // traps with SIGTRAP (dispatch_assert_queue_not).
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable [requestBox] buffer, _ in
            requestBox.append(buffer)
        }

        recognitionTask = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
            // SFSpeechRecognitionResult isn't Sendable; box it so the @Sendable
            // handler can hand it to the MainActor hop without a data race.
            let resultBox = result.map(SendableBox.init)
            Task { @MainActor [weak self] in
                guard let self, self.generation == myGeneration else { return }
                if let result = resultBox?.value {
                    let transcript = result.bestTranscription.formattedString
                    self.onUpdate?(self.baseText + (self.baseText.isEmpty || transcript.isEmpty ? "" : " ") + transcript)
                }
                if error != nil || resultBox?.value.isFinal == true {
                    self.finish()
                }
            }
        }

        do {
            audioEngine.prepare()
            try audioEngine.start()
            isRecording = true
        } catch {
            cleanup()
            isAuthorized = false
        }
    }

    func stop() {
        guard isRecording || isStarting else { return }
        requestBox.endAudio()
        finish()
    }

    private func finish() {
        // Invalidate any in-flight start() so a stop during the async
        // permission/recognizer setup cannot leave the engine running.
        generation += 1
        recognitionTask?.cancel()
        recognitionTask = nil
        cleanup()
        isRecording = false
    }

    private func cleanup() {
        requestBox.clear()
        audioEngine.inputNode.removeTap(onBus: 0)
        if audioEngine.isRunning { audioEngine.stop() }
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {}
    }

    private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let status = SFSpeechRecognizer.authorizationStatus()
        guard status == .notDetermined else { return status }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }
}

/// Lets a @Sendable callback smuggle a non-Sendable SDK object across an
/// actor hop; the box is only read on the MainActor inside the Task.
private struct SendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
