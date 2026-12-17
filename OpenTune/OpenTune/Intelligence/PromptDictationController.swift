import AVFoundation
import Speech

/// Live on-device dictation for text prompts (e.g. playlist generation).
/// Uses SFSpeechRecognizer with the audio-engine tap; partial results are
/// streamed through `onUpdate` so the field fills in as the user speaks.
@MainActor
final class PromptDictationController: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var isAuthorized = true

    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var baseText = ""
    private var onUpdate: ((String) -> Void)?

    deinit {
        // Engine teardown happens on the main actor via stop().
    }

    func start(baseText: String, onUpdate: @escaping (String) -> Void) async {
        guard !isRecording else { return }
        self.baseText = baseText
        self.onUpdate = onUpdate

        let speechStatus = await Self.requestSpeechAuthorization()
        guard speechStatus == .authorized else {
            isAuthorized = false
            return
        }
        isAuthorized = true

        let micStatus = await AVAudioApplication.requestRecordPermission()
        guard micStatus else {
            isAuthorized = false
            return
        }

        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            isAuthorized = false
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            isAuthorized = false
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.request = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let result {
                    let transcript = result.bestTranscription.formattedString
                    self.onUpdate?(self.baseText + (self.baseText.isEmpty || transcript.isEmpty ? "" : " ") + transcript)
                }
                if error != nil || result?.isFinal == true {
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
        guard isRecording else { return }
        request?.endAudio()
        finish()
    }

    private func finish() {
        recognitionTask?.cancel()
        recognitionTask = nil
        cleanup()
        isRecording = false
    }

    private func cleanup() {
        audioEngine.inputNode.removeTap(onBus: 0)
        if audioEngine.isRunning { audioEngine.stop() }
        request = nil
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {}
    }

    private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }
}
