import Combine
import Foundation
import OpenTuneCore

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

    public static let narrationCaptionsKey = "djvoice.narrationCaptions"
    public static let voiceVisualizationKey = "djvoice.voiceVisualization"
    public static let cellularPreparationKey = "djvoice.cellularPreparation"

    public static var narrationCaptions: Bool {
        get { UserDefaults.standard.object(forKey: narrationCaptionsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: narrationCaptionsKey) }
    }

    public static var voiceVisualization: Bool {
        get { UserDefaults.standard.object(forKey: voiceVisualizationKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: voiceVisualizationKey) }
    }

    public static var cellularPreparation: Bool {
        get { UserDefaults.standard.object(forKey: cellularPreparationKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: cellularPreparationKey) }
    }
}

@MainActor
public final class DJVoiceManager: ObservableObject {
    public static let shared = DJVoiceManager()

    @Published public private(set) var modelStatus: DJVoiceModelStatus = .unknown
    @Published public private(set) var availableEngines: [DJVoiceEngineKind] = []

    public var activeEngineKind: DJVoiceEngineKind {
        if DJVoiceSettings.useVoiceModel, isModelInstalled { return .kokoroCoreML }
        return .listenify
    }

    public var isModelInstalled: Bool {
        if case .installed = modelStatus { return true }
        return false
    }

    private let modelManager = DJVoiceModelManager()
    private let cacheManager = DJVoiceCacheManager()
    private let kokoroEngine = KokoroVoiceEngine()
    private let listenifyEngine = ListenifyVoiceEngine()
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
            modelStatus = .failed("The voice model download failed.")
            refreshAvailableEngines()
        }
    }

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
        var engines: [DJVoiceEngineKind] = [.listenify]
        if DJVoiceSettings.useVoiceModel, isModelInstalled, kokoroEngine.isAvailable {
            engines.append(.kokoroCoreML)
        }
        availableEngines = engines
    }

    public func cacheKey(for request: DJVoiceRequest, modelVersion: String) -> String {
        DJVoiceRequest.cacheKey(
            text: request.text, voiceId: request.voiceId, language: request.language,
            speechRate: request.speechRate,
            processingFingerprint: request.processingFingerprint,
            modelVersion: modelVersion, engineKind: request.engineKind)
    }

    public func synthesize(_ request: DJVoiceRequest) async throws -> DJVoiceAudio {
        if Task.isCancelled { throw DJVoiceError.cancelled }
        let trimmed = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DJVoiceError.generationFailed("The DJ line is empty.")
        }
        let neuralReady = DJVoiceSettings.useVoiceModel && isModelInstalled
            && kokoroEngine.isAvailable
        let effectiveKind: DJVoiceEngineKind
        let engine: any DJVoiceEngine
        switch request.engineKind {
        case .listenify:
            effectiveKind = .listenify
            engine = listenifyEngine
        case .kokoroCoreML, .kokoroMLX:
            if neuralReady {
                effectiveKind = .kokoroCoreML
                engine = kokoroEngine
            } else {
                guard DJVoiceSettings.automaticFallback else {
                    throw DJVoiceError.modelUnavailable
                }
                effectiveKind = .listenify
                engine = listenifyEngine
            }
        case .appleSpeech:
            guard appleEngine.isAvailable else { throw DJVoiceError.engineUnavailable }
            effectiveKind = .appleSpeech
            engine = appleEngine
        }
        let effectiveVersion = effectiveKind == .kokoroCoreML
            ? DJVoiceModelManager.modelVersion : ""
        var effectiveRequest = request
        effectiveRequest.text = effectiveKind == .listenify ? trimmed : DJSegmentPlanner.plain(trimmed)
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
            guard DJVoiceSettings.automaticFallback, appleEngine.isAvailable, !Task.isCancelled,
                  effectiveKind != .appleSpeech else {
                throw error
            }
            var fallbackRequest = request
            fallbackRequest.text = trimmed
            fallbackRequest.engineKind = .appleSpeech
            fallbackRequest.modelVersion = ""
            return try await synthesize(fallbackRequest)
        }
    }
}
