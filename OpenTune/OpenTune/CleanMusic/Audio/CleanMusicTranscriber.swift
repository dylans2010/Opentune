import AVFoundation
import Foundation
import OpenTuneCore
import Speech

struct CleanMusicTranscriptionResult: Sendable {
    var text: String
    var words: [LyricWord]
    var languageCode: String?
}

enum CleanMusicTranscriptionError: Error, LocalizedError {
    case unavailable
    case notAuthorized
    case noSpeechRecognized
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable: return String(localized: "On-device speech transcription is not available for this audio or language.")
        case .notAuthorized: return String(localized: "Speech recognition permission is required for on-device fallback transcription.")
        case .noSpeechRecognized: return String(localized: "No intelligible vocals were recognized.")
        case let .failed(message): return message
        }
    }
}

struct CleanMusicTranscriber: Sendable {
    static let transcriptionVersion = 3

    func transcribe(sourceURL: URL, languageHint: String?) async throws -> CleanMusicTranscriptionResult {
        let status = await Self.authorizationStatus()
        guard status == .authorized else { throw CleanMusicTranscriptionError.notAuthorized }
        let locale = locale(for: languageHint)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            throw CleanMusicTranscriptionError.unavailable
        }
        let chunks = try makeChunks(sourceURL: sourceURL)
        defer {
            for chunk in chunks.map(\.url) { try? FileManager.default.removeItem(at: chunk) }
        }
        var allWords: [LyricWord] = []
        for chunk in chunks {
            try Task.checkCancellation()
            let result = try await recognize(sourceURL: chunk.url, recognizer: recognizer)
            for word in result.words {
                let adjusted = LyricWord(
                    startMs: word.startMs + Int64((chunk.offset * 1000).rounded()),
                    endMs: word.endMs + Int64((chunk.offset * 1000).rounded()),
                    text: word.text
                )
                // Chunks overlap by one second so speech at boundaries is not clipped. Drop the repeated
                // half of that overlap instead of classifying and aligning the same sung word twice.
                let duplicate = allWords.suffix(24).contains {
                    $0.text.caseInsensitiveCompare(adjusted.text) == .orderedSame
                        && abs($0.startMs - adjusted.startMs) <= 900
                }
                if !duplicate { allWords.append(adjusted) }
            }
        }
        allWords.sort { $0.startMs < $1.startMs }
        guard !allWords.isEmpty else {
            throw CleanMusicTranscriptionError.noSpeechRecognized
        }
        return CleanMusicTranscriptionResult(
            text: allWords.map(\.text).joined(separator: " "),
            words: allWords,
            languageCode: recognizer.locale.language.languageCode?.identifier
        )
    }

    private func makeChunks(sourceURL: URL) throws -> [(url: URL, offset: Double)] {
        let source = try AVAudioFile(forReading: sourceURL)
        guard source.length > 0 else { throw CleanMusicTranscriptionError.unavailable }
        let format = source.processingFormat
        let chunkFrames = AVAudioFramePosition(format.sampleRate * 50)
        let capacity: AVAudioFrameCount = 65_536
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            throw CleanMusicTranscriptionError.unavailable
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: Int(format.channelCount),
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: !format.isInterleaved,
            AVLinearPCMIsBigEndianKey: false,
        ]
        var chunks: [(url: URL, offset: Double)] = []
        var createdURLs: [URL] = []
        var completed = false
        defer {
            if !completed {
                for url in createdURLs { try? FileManager.default.removeItem(at: url) }
            }
        }
        var position: AVAudioFramePosition = 0
        var index = 0
        while position < source.length {
            try Task.checkCancellation()
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("cleanmusic-transcription-\(UUID().uuidString)-\(index).caf")
            createdURLs.append(url)
            let output = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: format.isInterleaved)
            let end = min(source.length, position + chunkFrames)
            var written: AVAudioFramePosition = 0
            while position < end {
                let count = AVAudioFrameCount(min(AVAudioFramePosition(capacity), end - position))
                source.framePosition = position
                try source.read(into: buffer, frameCount: count)
                guard buffer.frameLength > 0 else { break }
                output.framePosition = written
                try output.write(from: buffer)
                written += AVAudioFramePosition(buffer.frameLength)
                position += AVAudioFramePosition(buffer.frameLength)
            }
            if written > 0 {
                chunks.append((url: url, offset: Double(position - written) / format.sampleRate))
                if position < source.length {
                    position = max(position - AVAudioFramePosition(format.sampleRate), 0)
                }
            } else {
                try? FileManager.default.removeItem(at: url)
                break
            }
            index += 1
        }
        guard !chunks.isEmpty else { throw CleanMusicTranscriptionError.unavailable }
        completed = true
        return chunks
    }

    private func recognize(sourceURL: URL, recognizer: SFSpeechRecognizer) async throws -> CleanMusicTranscriptionResult {
        final class TaskBox: @unchecked Sendable {
            private let lock = NSLock()
            private var task: SFSpeechRecognitionTask?
            private var resumed = false

            func store(_ task: SFSpeechRecognitionTask) {
                lock.lock()
                self.task = task
                lock.unlock()
            }

            func cancel() {
                lock.lock()
                let task = self.task
                lock.unlock()
                task?.cancel()
            }

            func claim() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                guard !resumed else { return false }
                resumed = true
                return true
            }
        }

        let box = TaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let request = SFSpeechURLRecognitionRequest(url: sourceURL)
                request.requiresOnDeviceRecognition = true
                request.shouldReportPartialResults = false
                request.addsPunctuation = true
                let task = recognizer.recognitionTask(with: request) { result, error in
                    if let result, result.isFinal {
                        guard box.claim() else { return }
                        let transcription = result.bestTranscription
                        let segments = transcription.segments
                        let words = segments.compactMap { segment -> LyricWord? in
                            guard segment.duration > 0 else { return nil }
                            let text = segment.substring.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !text.isEmpty else { return nil }
                            return LyricWord(
                                startMs: max(0, Int64((segment.timestamp * 1000).rounded())),
                                endMs: max(1, Int64(((segment.timestamp + segment.duration) * 1000).rounded())),
                                text: text
                            )
                        }
                        let text = transcription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !words.isEmpty, !text.isEmpty else {
                            continuation.resume(returning: CleanMusicTranscriptionResult(text: "", words: [], languageCode: recognizer.locale.language.languageCode?.identifier))
                            return
                        }
                        continuation.resume(returning: CleanMusicTranscriptionResult(
                            text: text,
                            words: words,
                            languageCode: recognizer.locale.language.languageCode?.identifier
                        ))
                        return
                    }
                    if let error {
                        guard box.claim() else { return }
                        if (error as NSError).code == 206 || (error as NSError).localizedDescription.localizedCaseInsensitiveContains("cancel") {
                            continuation.resume(throwing: CancellationError())
                        } else {
                            continuation.resume(throwing: CleanMusicTranscriptionError.failed(error.localizedDescription))
                        }
                    }
                }
                box.store(task)
            }
        } onCancel: {
            box.cancel()
        }
    }

    private func locale(for languageHint: String?) -> Locale {
        let supported = Array(SFSpeechRecognizer.supportedLocales())
        if let languageHint, !languageHint.isEmpty {
            let normalized = languageHint.replacingOccurrences(of: "_", with: "-")
            if let exact = supported.first(where: {
                $0.identifier.replacingOccurrences(of: "_", with: "-").caseInsensitiveCompare(normalized) == .orderedSame
            }) {
                return exact
            }
            let language = normalized.split(separator: "-").first.map(String.init) ?? normalized
            if let regional = supported.first(where: { locale in
                locale.identifier.replacingOccurrences(of: "_", with: "-").split(separator: "-").first.map(String.init)?.caseInsensitiveCompare(language) == .orderedSame
            }) {
                return regional
            }
        }
        return supported.first(where: { $0.identifier == "en-US" })
            ?? supported.first(where: { $0.identifier == "en_US" })
            ?? Locale(identifier: "en_US")
    }

    static func requestAuthorizationIfNeeded() async -> Bool {
        await authorizationStatus() == .authorized
    }

    private static func authorizationStatus() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        guard current == .notDetermined else { return current }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }
}
