import AVFoundation
import Foundation
import OpenTuneCore

// MARK: - Apple Speech fallback engine
//
// Offline render via `AVSpeechSynthesizer.write(_:toBufferCallback:)` —
// no live playback coupling, no network, no download. This is the engine
// the DJ uses whenever the optional voice model is absent or off, so the
// DJ always works.
//
// Completion gotcha (verified 2026-12-03, arraypress/swift-tts CLAUDE.md):
// `write` delivers a zero-length buffer at the end of *every* stretch, not
// only at the end, so completion is driven by the delegate's `didFinish`,
// never by an empty buffer. Buffers are accumulated across empty buffers
// and `didCancel` surfaces as `.cancelled`.

final class AppleSpeechVoiceEngine: DJVoiceEngine, @unchecked Sendable {
    var kind: DJVoiceEngineKind { .appleSpeech }

    var isAvailable: Bool { !AVSpeechSynthesisVoice.speechVoices().isEmpty }

    private let lock = NSLock()
    private var _cancelled = false
    private var _currentRenderer: AppleSpeechRenderer?

    func synthesize(_ request: DJVoiceRequest) async throws -> DJVoiceAudio {
        setCancelled(false)
        if isCancelled() || Task.isCancelled { throw DJVoiceError.cancelled }
        let trimmed = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DJVoiceError.generationFailed("The DJ line is empty.") }
        guard let voice = Self.voice(forLanguage: request.language) else {
            throw DJVoiceError.voiceUnavailable(request.language)
        }
        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.voice = voice
        utterance.rate = Float(min(max(0.5 * request.speechRate, 0.0), 1.0))
        let renderer = await MainActor.run { AppleSpeechRenderer() }
        setCurrentRenderer(renderer)
        do {
            let rendered = try await renderer.render(utterance: utterance)
            clearCurrentRenderer(renderer)
            if isCancelled() || Task.isCancelled { throw DJVoiceError.cancelled }
            let (samples, sampleRate) = try Self.floatSamples(from: rendered.buffers)
            guard !samples.isEmpty else {
                throw DJVoiceError.generationFailed("The system voice produced no audio.")
            }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("djvoice-apple-\(UUID().uuidString).wav")
            let duration = try DJVoiceWAVWriter.write(samples: samples, sampleRate: sampleRate, to: url)
            // No model version for the system voice; the empty version keeps
            // its cache keys distinct from neural renders.
            return DJVoiceAudio(
                fileURL: url, duration: duration, sampleRate: sampleRate,
                voiceId: voice.identifier, engineKind: .appleSpeech,
                modelVersion: "", cacheKey: request.cacheKey
            )
        } catch {
            clearCurrentRenderer(renderer)
            if isCancelled() || Task.isCancelled { throw DJVoiceError.cancelled }
            throw error
        }
    }

    func cancelAll() {
        setCancelled(true)
        let renderer = currentRenderer()
        if let renderer {
            Task { @MainActor in renderer.cancel() }
        }
    }

    // MARK: - Voice selection

    /// Best system voice for a BCP 47 tag, preferring premium/enhanced
    /// quality. Returns `nil` when no voice covers the language — the
    /// caller reports that honestly instead of speaking the wrong language.
    static func voice(forLanguage language: String) -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices()
        let exact = voices.filter { $0.language == language }
        if !exact.isEmpty { return best(of: exact) }
        let prefix = String(language.prefix(2))
        let matching = voices.filter { $0.language.hasPrefix(prefix) }
        return best(of: matching)
    }

    private static func best(of voices: [AVSpeechSynthesisVoice]) -> AVSpeechSynthesisVoice? {
        voices.max(by: { qualityRank($0.quality) < qualityRank($1.quality) })
    }

    private static func qualityRank(_ quality: AVSpeechSynthesisVoiceQuality) -> Int {
        switch quality {
        case .premium: return 3
        case .enhanced: return 2
        default: return 1
        }
    }

    // MARK: - Buffer conversion

    /// Concatenates rendered buffers into Float32 mono samples at the
    /// voice's natural sample rate. Synthesizer buffers are frequently
    /// Int16, so anything that is not already Float32 mono goes through
    /// `AVAudioConverter`.
    static func floatSamples(from buffers: [AVAudioPCMBuffer]) throws -> ([Float], Double) {
        guard let first = buffers.first else {
            throw DJVoiceError.generationFailed("The system voice produced no audio.")
        }
        let sampleRate = first.format.sampleRate
        guard sampleRate > 0 else {
            throw DJVoiceError.generationFailed("The system voice produced no audio.")
        }
        guard let outFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
            channels: 1, interleaved: false
        ) else {
            throw DJVoiceError.generationFailed("The system voice produced no audio.")
        }
        var samples: [Float] = []
        for buffer in buffers {
            guard buffer.format.sampleRate == sampleRate, buffer.frameLength > 0 else { continue }
            if buffer.format.commonFormat == .pcmFormatFloat32, buffer.format.channelCount == 1,
               let channelData = buffer.floatChannelData {
                samples.append(contentsOf: UnsafeBufferPointer(
                    start: channelData[0], count: Int(buffer.frameLength)))
                continue
            }
            guard let converter = AVAudioConverter(from: buffer.format, to: outFormat),
                  let outBuffer = AVAudioPCMBuffer(
                    pcmFormat: outFormat, frameCapacity: buffer.frameCapacity) else {
                throw DJVoiceError.generationFailed("The system voice produced no audio.")
            }
            var supplied = false
            var convertError: NSError?
            let status = converter.convert(to: outBuffer, error: &convertError) { _, outStatus in
                if supplied {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                supplied = true
                outStatus.pointee = .haveData
                return buffer
            }
            guard status != .error, convertError == nil, outBuffer.frameLength > 0,
                  let channelData = outBuffer.floatChannelData else {
                throw DJVoiceError.generationFailed("The system voice produced no audio.")
            }
            samples.append(contentsOf: UnsafeBufferPointer(
                start: channelData[0], count: Int(outBuffer.frameLength)))
        }
        return (samples, sampleRate)
    }

    // MARK: - Cancellation state

    private func isCancelled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return _cancelled
    }

    private func setCancelled(_ value: Bool) {
        lock.lock()
        defer { lock.unlock() }
        _cancelled = value
    }

    private func currentRenderer() -> AppleSpeechRenderer? {
        lock.lock()
        defer { lock.unlock() }
        return _currentRenderer
    }

    private func setCurrentRenderer(_ renderer: AppleSpeechRenderer?) {
        lock.lock()
        defer { lock.unlock() }
        _currentRenderer = renderer
    }

    private func clearCurrentRenderer(_ renderer: AppleSpeechRenderer) {
        lock.lock()
        defer { lock.unlock() }
        if _currentRenderer === renderer { _currentRenderer = nil }
    }
}

// MARK: - Main-actor render bridge
//
// `AVSpeechSynthesizer` delivers buffers and delegate callbacks on the
// main queue, so the synthesizer and its delegate live on a small
// `@MainActor` helper. The engine itself never runs on the main actor.

private struct UncheckedSendableBuffer: @unchecked Sendable {
    let buffer: AVAudioBuffer
    init(_ buffer: AVAudioBuffer) { self.buffer = buffer }
}

/// `AVAudioPCMBuffer` is thread-safe once rendered, so the rendered
/// buffers can cross from the main-actor render bridge back to the
/// engine's background task.
private struct RenderedSpeechBuffers: @unchecked Sendable {
    let buffers: [AVAudioPCMBuffer]
}

@MainActor
private final class AppleSpeechRenderer: NSObject, @preconcurrency AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var buffers: [AVAudioPCMBuffer] = []
    private var continuation: CheckedContinuation<RenderedSpeechBuffers, Error>?

    func render(utterance: AVSpeechUtterance) async throws -> RenderedSpeechBuffers {
        buffers = []
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            synthesizer.delegate = self
            synthesizer.write(utterance) { [weak self] buffer in
                let box = UncheckedSendableBuffer(buffer)
                Task { @MainActor [weak self] in self?.append(box.buffer) }
            }
        }
    }

    func cancel() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    private func append(_ buffer: AVAudioBuffer) {
        guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else { return }
        buffers.append(pcm)
    }

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
    ) {
        continuation?.resume(returning: RenderedSpeechBuffers(buffers: buffers))
        continuation = nil
    }

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
    ) {
        continuation?.resume(throwing: DJVoiceError.cancelled)
        continuation = nil
    }
}

// MARK: - WAV writer (shared by both engines)

enum DJVoiceWAVWriter {
    /// Writes Float32 mono samples to a `.wav` file. Returns the duration
    /// in seconds. The file is a plain PCM WAV any player in the app can read.
    static func write(samples: [Float], sampleRate: Double, to url: URL) throws -> TimeInterval {
        guard sampleRate > 0, !samples.isEmpty else {
            throw DJVoiceError.generationFailed("No audio to write.")
        }
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
            channels: 1, interleaved: false
        ) else {
            throw DJVoiceError.generationFailed("No audio to write.")
        }
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
            let channelData = buffer.floatChannelData else {
            throw DJVoiceError.generationFailed("No audio to write.")
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress {
                channelData[0].initialize(from: base, count: samples.count)
            }
        }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        } catch {
            throw DJVoiceError.generationFailed("The spoken audio couldn't be saved.")
        }
        return TimeInterval(samples.count) / sampleRate
    }
}
