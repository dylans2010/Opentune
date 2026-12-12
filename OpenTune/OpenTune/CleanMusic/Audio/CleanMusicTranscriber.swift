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
    case recognizerUnavailable
    case emptyAudio
    case noDecodableAudio
    case notAuthorized
    case noSpeechRecognized
    case timedOut
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable, .recognizerUnavailable, .emptyAudio, .noDecodableAudio, .timedOut:
            return String(localized: "On-device speech transcription is not available for this audio or language.")
        case .notAuthorized: return String(localized: "Speech recognition permission is required for on-device fallback transcription.")
        case .noSpeechRecognized: return String(localized: "No intelligible vocals were recognized.")
        case let .failed(message): return message
        }
    }
}

struct CleanMusicTranscriber: Sendable {
    static let transcriptionVersion = 3

    func transcribe(sourceURL: URL, languageHint: String?, requestAuthorization: Bool = true) async throws -> CleanMusicTranscriptionResult {
        let status = requestAuthorization ? await Self.authorizationStatus() : SFSpeechRecognizer.authorizationStatus()
        guard status == .authorized else { throw CleanMusicTranscriptionError.notAuthorized }
        let locale = locale(for: languageHint)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            throw CleanMusicTranscriptionError.recognizerUnavailable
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
        guard source.length > 0 else { throw CleanMusicTranscriptionError.emptyAudio }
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
        guard !chunks.isEmpty else { throw CleanMusicTranscriptionError.noDecodableAudio }
        completed = true
        return chunks
    }

    private func recognize(sourceURL: URL, recognizer: SFSpeechRecognizer) async throws -> CleanMusicTranscriptionResult {
        // Recognition normally completes well inside the length of a chunk,
        // but the speech service can also leave a request outstanding forever
        // on a device whose model or asset installation is broken. Bound that
        // failure so automatic preparation can mark the recording unsupported
        // and continue preparing the rest of the library.
        let duration = (try? AVAudioFile(forReading: sourceURL)).map {
            $0.processingFormat.sampleRate > 0 ? Double($0.length) / $0.processingFormat.sampleRate : 50
        } ?? 50
        let timeout = min(90, max(20, duration * 1.5 + 10))
        let localeIdentifier = recognizer.locale.identifier
        return try await withThrowingTaskGroup(of: CleanMusicTranscriptionResult.self) { group in
            group.addTask {
                guard let taskRecognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier)) else {
                    throw CleanMusicTranscriptionError.recognizerUnavailable
                }
                return try await self.recognizeOnce(sourceURL: sourceURL, recognizer: taskRecognizer)
            }
            group.addTask {
                try await Task.sleep(for: .seconds(timeout))
                throw CleanMusicTranscriptionError.timedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else {
                throw CleanMusicTranscriptionError.unavailable
            }
            return first
        }
    }

    private func recognizeOnce(sourceURL: URL, recognizer: SFSpeechRecognizer) async throws -> CleanMusicTranscriptionResult {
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
        // `supportedLocales` is not ordered by fitness and contains regional
        // variants whose on-device models are unavailable. Choose only locales
        // that can actually perform the required on-device recognition; merely
        // taking the first base-language match can otherwise select an
        // unsupported variant (for example en-ID instead of en-US).
        let available = supported.filter { locale in
            guard let recognizer = SFSpeechRecognizer(locale: locale) else { return false }
            return recognizer.isAvailable && recognizer.supportsOnDeviceRecognition
        }
        guard !available.isEmpty else { return Locale(identifier: "en_US") }

        func normalized(_ identifier: String) -> String {
            identifier.replacingOccurrences(of: "_", with: "-").lowercased()
        }
        if let languageHint, !languageHint.isEmpty {
            let wanted = normalized(languageHint)
            if let exact = available.first(where: { normalized($0.identifier) == wanted }) {
                return exact
            }
            let language = wanted.split(separator: "-").first.map(String.init) ?? wanted
            let regionalMatches = available.filter { locale in
                normalized(locale.identifier).split(separator: "-").first.map(String.init) == language
            }
            if !regionalMatches.isEmpty {
                let currentRegion = Locale.current.region?.identifier.lowercased()
                if let currentRegion,
                   let deviceRegional = regionalMatches.first(where: {
                       normalized($0.identifier).split(separator: "-").last.map(String.init) == currentRegion
                   }) {
                    return deviceRegional
                }
                if language == "en",
                   let englishUS = regionalMatches.first(where: { normalized($0.identifier) == "en-us" }) {
                    return englishUS
                }
                return regionalMatches[0]
            }
        }
        return available.first(where: { normalized($0.identifier) == "en-us" })
            ?? available[0]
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
