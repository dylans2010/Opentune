import AVFoundation
import Foundation
import OpenTuneCore

final class ListenifyVoiceEngine: DJVoiceEngine, @unchecked Sendable {
    var kind: DJVoiceEngineKind { .listenify }

    var isAvailable: Bool { true }

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        return URLSession(configuration: configuration)
    }()

    private let lock = NSLock()
    private var _cancelled = false
    private var _inFlight: [UUID: URLSessionDataTask] = [:]

    func synthesize(_ request: DJVoiceRequest) async throws -> DJVoiceAudio {
        setCancelled(false)
        if isCancelled() || Task.isCancelled { throw DJVoiceError.cancelled }
        let trimmed = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DJVoiceError.generationFailed("The DJ line is empty.") }
        guard let endpoint = ListenifyVoiceCredentials.endpoint else {
            throw DJVoiceError.engineUnavailable
        }

        var urlRequest = URLRequest(url: endpoint)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("Bearer \(ListenifyVoiceCredentials.apiKey)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue(ListenifyVoiceCredentials.modelName, forHTTPHeaderField: "model")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var body: [String: Any] = [
            "text": trimmed,
            "format": "mp3",
            "mp3_bitrate": 128,
            "temperature": 0.7,
            "top_p": 0.7,
            "chunk_length": 200,
            "prosody": ["speed": min(2.0, max(0.5, request.speechRate))],
        ]
        if let referenceId = ListenifyVoiceCatalog.referenceId(forVoiceId: request.voiceId) {
            body["reference_id"] = referenceId
        }
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: body)

        let taskId = UUID()
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let task = self.session.dataTask(with: urlRequest) { data, response, error in
                        self.clearTask(taskId)
                        if let error {
                            continuation.resume(throwing: error)
                        } else if let data, let response {
                            continuation.resume(returning: (data, response))
                        } else {
                            continuation.resume(throwing: URLError(.unknown))
                        }
                    }
                    self.registerTask(task, id: taskId)
                    task.resume()
                }
            } onCancel: {
                self.cancelTask(taskId)
            }
        } catch {
            if isCancelled() || Task.isCancelled { throw DJVoiceError.cancelled }
            throw DJVoiceError.generationFailed("The Listenify voice could not be reached.")
        }
        guard let http = response as? HTTPURLResponse else {
            throw DJVoiceError.generationFailed("The Listenify voice did not respond.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw DJVoiceError.generationFailed("The Listenify voice request failed (\(http.statusCode)).")
        }
        guard !data.isEmpty else {
            throw DJVoiceError.generationFailed("The Listenify voice produced no audio.")
        }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("djvoice-listenify-\(UUID().uuidString).mp3")
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw DJVoiceError.generationFailed("The spoken audio couldn't be saved.")
        }
        let (duration, sampleRate) = Self.audioInfo(for: url)
        return DJVoiceAudio(
            fileURL: url, duration: duration, sampleRate: sampleRate,
            voiceId: request.voiceId, engineKind: .listenify,
            modelVersion: "", cacheKey: request.cacheKey
        )
    }

    func cancelAll() {
        setCancelled(true)
        lock.lock()
        let tasks = Array(_inFlight.values)
        _inFlight.removeAll()
        lock.unlock()
        for task in tasks { task.cancel() }
    }

    private static func audioInfo(for url: URL) -> (TimeInterval, Double) {
        guard let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate > 0 else {
            return (0, 44_100)
        }
        return (Double(file.length) / file.processingFormat.sampleRate, file.processingFormat.sampleRate)
    }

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

    private func registerTask(_ task: URLSessionDataTask, id: UUID) {
        lock.lock()
        _inFlight[id] = task
        lock.unlock()
    }

    private func clearTask(_ id: UUID) {
        lock.lock()
        _inFlight[id] = nil
        lock.unlock()
    }

    private func cancelTask(_ id: UUID) {
        lock.lock()
        let task = _inFlight.removeValue(forKey: id)
        lock.unlock()
        task?.cancel()
    }
}
