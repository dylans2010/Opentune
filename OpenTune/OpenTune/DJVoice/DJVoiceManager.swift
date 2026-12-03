import Combine
import Foundation
import OpenTuneCore

// MARK: - DJ voice settings backing
//
// Persisted backing for the DJ voice settings UI (slice C builds the UI).
// The "Use Voice Model for DJ" toggle binds the `djvoice.useVoiceModel`
// key directly; the model is OFF by default and nothing downloads until
// the user turns it on. `djvoice.enabled` is the master DJ-voice switch
// (default on); `djvoice.automaticFallback` (default on) lets synthesis
// fall back to the system voice whenever the voice model is unavailable.

public enum DJVoiceSettings {
    public static let useVoiceModelKey = "djvoice.useVoiceModel"
    public static let voiceEnabledKey = "djvoice.enabled"
    public static let automaticFallbackKey = "djvoice.automaticFallback"

    public static var useVoiceModel: Bool {
        get { UserDefaults.standard.bool(forKey: useVoiceModelKey) }
        set { UserDefaults.standard.set(newValue, forKey: useVoiceModelKey) }
    }

    public static var voiceEnabled: Bool {
        get { UserDefaults.standard.object(forKey: voiceEnabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: voiceEnabledKey) }
    }

    public static var automaticFallback: Bool {
        get { UserDefaults.standard.object(forKey: automaticFallbackKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: automaticFallbackKey) }
    }
}

// MARK: - DJ voice manager

/// Owns engine selection, the voice-model lifecycle and synthesis with
/// caching and in-flight deduplication. Works fully with the model
/// absent: the DJ speaks with the system voice and nothing about the
/// model is required.
///
/// - `ensureModelInstalled()` and `removeModel()` are intentionally
///   synchronous fire-and-forget: the settings UI calls them from plain
///   button/`onChange` closures, so they launch their work in a Task and
///   surface progress and failures through published `modelStatus`.
///   (The launch brief listed them `async`; the shipped UI call sites
///   are sync, so the manager matches the UI rather than the brief here.)

@MainActor
public final class DJVoiceManager: ObservableObject {
    public static let shared = DJVoiceManager()

    @Published public private(set) var modelStatus: DJVoiceModelStatus = .unknown
    @Published public private(set) var availableEngines: [DJVoiceEngineKind] = []

    /// Engine that will render the next request: the neural engine only
    /// when the user opted into the voice model and it is installed,
    /// otherwise the system voice.
    public var activeEngineKind: DJVoiceEngineKind {
        if DJVoiceSettings.useVoiceModel, isModelInstalled { return .kokoroCoreML }
        return .appleSpeech
    }

    public var isModelInstalled: Bool {
        if case .installed = modelStatus { return true }
        return false
    }

    private let modelManager = DJVoiceModelManager()
    private let cacheManager = DJVoiceCacheManager()
    private let kokoroEngine = KokoroVoiceEngine()
    private let appleEngine = AppleSpeechVoiceEngine()
    private var inFlight: [String: Task<DJVoiceAudio, Error>] = [:]
    private var observers: [NSObjectProtocol] = []

    public init() {
        refreshAvailableEngines()
        #if os(iOS)
        cacheManager.registerWithGlobalCache()
        observers.append(NotificationCenter.default.addObserver(
            forName: .openTuneMemoryPressure, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.kokoroEngine.unload() }
        })
        #endif
        observers.append(NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAvailableEngines() }
        })
        Task { await self.refreshStatus() }
    }

    // MARK: - Model lifecycle

    /// Starts the on-demand download, but only when the user opted into
    /// the voice model. No-op when the model is already installed or a
    /// download is in flight.
    public func ensureModelInstalled() {
        guard DJVoiceSettings.useVoiceModel else { return }
        guard !isModelInstalled else { return }
        if case .downloading = modelStatus { return }
        Task { await self.startDownload() }
    }

    public func cancelDownload() {
        Task {
            await self.modelManager.cancelDownload()
            await self.refreshStatus()
        }
    }

    public func removeModel() {
        kokoroEngine.cancelAll()
        Task {
            await self.modelManager.removeModel()
            await self.refreshStatus()
        }
    }

    private func startDownload() async {
        do {
            try await modelManager.download(progress: DJVoiceManager.reportDownloadProgress)
            await refreshStatus()
        } catch is CancellationError {
            await refreshStatus()
        } catch {
            // Generic copy only — no model name in user-facing strings.
            modelStatus = .failed("The voice model download failed.")
            refreshAvailableEngines()
        }
    }

    /// Progress sink for the model download. Nonisolated so it can be
    /// handed to the model manager as a plain closure; it hops back to
    /// the main actor to publish.
    nonisolated private static func reportDownloadProgress(_ progress: Double) {
        Task { @MainActor in
            let manager = DJVoiceManager.shared
            if case .installed = manager.modelStatus { return }
            manager.modelStatus = .downloading(progress: progress)
        }
    }

    private func refreshStatus() async {
        modelStatus = await modelManager.status()
        refreshAvailableEngines()
    }

    private func refreshAvailableEngines() {
        var engines: [DJVoiceEngineKind] = []
        if DJVoiceSettings.useVoiceModel, isModelInstalled, kokoroEngine.isAvailable {
            engines.append(.kokoroCoreML)
        }
        if DJVoiceSettings.voiceEnabled, appleEngine.isAvailable {
            engines.append(.appleSpeech)
        }
        availableEngines = engines
    }

    // MARK: - Synthesis

    /// Stable cache key for a request at a given model version.
    public func cacheKey(for request: DJVoiceRequest, modelVersion: String) -> String {
        DJVoiceRequest.cacheKey(
            text: request.text, voiceId: request.voiceId, language: request.language,
            speechRate: request.speechRate,
            processingFingerprint: request.processingFingerprint,
            modelVersion: modelVersion, engineKind: request.engineKind)
    }

    /// Renders a DJ line to a cached WAV file. The neural engine renders
    /// only when the user opted in and the model is installed; otherwise
    /// the request falls back to the system voice when automatic fallback
    /// is on, or throws `.modelUnavailable`. Identical in-flight requests
    /// share one render task. Synthesis itself runs off the main actor.
    public func synthesize(_ request: DJVoiceRequest) async throws -> DJVoiceAudio {
        if Task.isCancelled { throw DJVoiceError.cancelled }
        let trimmed = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DJVoiceError.generationFailed("The DJ line is empty.")
        }
        let neuralReady = DJVoiceSettings.useVoiceModel && isModelInstalled
            && kokoroEngine.isAvailable
        let requestedNeural = request.engineKind == .kokoroCoreML
            || request.engineKind == .kokoroMLX
        let effectiveKind: DJVoiceEngineKind
        let engine: any DJVoiceEngine
        if requestedNeural, neuralReady {
            effectiveKind = .kokoroCoreML
            engine = kokoroEngine
        } else if requestedNeural {
            guard DJVoiceSettings.automaticFallback, appleEngine.isAvailable else {
                throw DJVoiceError.modelUnavailable
            }
            effectiveKind = .appleSpeech
            engine = appleEngine
        } else {
            guard appleEngine.isAvailable else { throw DJVoiceError.engineUnavailable }
            effectiveKind = .appleSpeech
            engine = appleEngine
        }
        // A `.kokoroMLX` request renders on the CoreML engine in v1; the
        // audio always reports the engine that actually rendered it.
        let effectiveVersion = effectiveKind == .kokoroCoreML
            ? DJVoiceModelManager.modelVersion : ""
        var effectiveRequest = request
        effectiveRequest.text = trimmed
        effectiveRequest.engineKind = effectiveKind
        effectiveRequest.modelVersion = effectiveVersion
        let key = cacheKey(for: effectiveRequest, modelVersion: effectiveVersion)
        if let cached = cacheManager.audio(forKey: key) { return cached }
        if let inFlightTask = inFlight[key] {
            do {
                return try await inFlightTask.value
            } catch is CancellationError {
                throw DJVoiceError.cancelled
            }
        }
        let cache = cacheManager
        let task = Task.detached(priority: .utility) {
            let audio = try await engine.synthesize(effectiveRequest)
            let storedURL = try cache.storeAudio(audio.fileURL, audio: audio, forKey: key)
            try? FileManager.default.removeItem(at: audio.fileURL)
            return DJVoiceAudio(
                fileURL: storedURL, duration: audio.duration, sampleRate: audio.sampleRate,
                voiceId: audio.voiceId, engineKind: audio.engineKind,
                modelVersion: audio.modelVersion, cacheKey: key)
        }
        inFlight[key] = task
        do {
            let result = try await task.value
            inFlight[key] = nil
            return result
        } catch is CancellationError {
            inFlight[key] = nil
            throw DJVoiceError.cancelled
        } catch {
            inFlight[key] = nil
            // A neural render that fails mid-request falls back to the
            // system voice for this request instead of going silent, when
            // automatic fallback is on. The fallback render goes through
            // `synthesize` again with a system-voice request, so it gets
            // its own cache key — a later neural-ready request is never
            // served system-voice audio from the neural key.
            if effectiveKind == .kokoroCoreML,
               DJVoiceSettings.automaticFallback,
               appleEngine.isAvailable,
               !Task.isCancelled {
                var fallbackRequest = request
                fallbackRequest.text = trimmed
                fallbackRequest.engineKind = .appleSpeech
                fallbackRequest.modelVersion = ""
                return try await synthesize(fallbackRequest)
            }
            throw error
        }
    }
}
