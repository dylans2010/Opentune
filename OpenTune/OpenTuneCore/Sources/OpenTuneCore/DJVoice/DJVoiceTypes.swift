import Foundation

public enum DJVoiceEngineKind: String, Codable, CaseIterable, Sendable {
    case kokoroMLX
    case kokoroCoreML
    case listenify
    case appleSpeech
}

public enum DJVoiceState: String, Sendable {
    case idle
    case preparing
    case generating
    case ready
    case speaking
    case paused
    case cancelled
    case failed
}

public enum DJVoiceModelStatus: Sendable, Equatable {
    case unknown
    case notInstalled
    case downloading(progress: Double)
    case installed(version: String)
    case failed(String)
    case unavailable
}

public struct DJVoiceRequest: Sendable, Hashable {
    public var text: String
    public var voiceId: String
    public var language: String
    public var speechRate: Double
    public var processingFingerprint: String
    public var modelVersion: String
    public var engineKind: DJVoiceEngineKind

    public init(
        text: String,
        voiceId: String,
        language: String = "en-US",
        speechRate: Double = 1.0,
        processingFingerprint: String = "",
        modelVersion: String = "",
        engineKind: DJVoiceEngineKind = .kokoroCoreML
    ) {
        self.text = text
        self.voiceId = voiceId
        self.language = language
        self.speechRate = speechRate
        self.processingFingerprint = processingFingerprint
        self.modelVersion = modelVersion
        self.engineKind = engineKind
    }

    public init(
        text: String,
        voiceId: String,
        speechRate: Double,
        modelVersion: String,
        processingFingerprint: String
    ) {
        self.text = text
        self.voiceId = voiceId
        self.language = DJVoiceCatalog.language(forVoiceId: voiceId)
            ?? ListenifyVoiceCatalog.language(forVoiceId: voiceId)
            ?? "en-US"
        self.speechRate = speechRate
        self.processingFingerprint = processingFingerprint
        self.modelVersion = modelVersion
        self.engineKind = .kokoroCoreML
    }

    public var cacheKey: String {
        Self.cacheKey(
            text: text,
            voiceId: voiceId,
            language: language,
            speechRate: speechRate,
            processingFingerprint: processingFingerprint,
            modelVersion: modelVersion,
            engineKind: engineKind
        )
    }

    public static func cacheKey(
        text: String,
        voiceId: String,
        language: String,
        speechRate: Double,
        processingFingerprint: String,
        modelVersion: String,
        engineKind: DJVoiceEngineKind
    ) -> String {
        var canonical = "djvoice-v1\n"
        canonical += "\(text.utf8.count)\n"
        canonical += text
        canonical += "\n\(voiceId)\n\(language)\n\(speechRate.bitPattern)\n\(processingFingerprint)\n\(modelVersion)\n\(engineKind.rawValue)"
        return SingSHA256.hash(Data(canonical.utf8))
    }
}

public struct DJVoiceAudio: Sendable {
    public var fileURL: URL
    public var duration: TimeInterval
    public var sampleRate: Double
    public var voiceId: String
    public var engineKind: DJVoiceEngineKind
    public var modelVersion: String
    public var cacheKey: String

    public init(
        fileURL: URL,
        duration: TimeInterval,
        sampleRate: Double,
        voiceId: String,
        engineKind: DJVoiceEngineKind,
        modelVersion: String,
        cacheKey: String
    ) {
        self.fileURL = fileURL
        self.duration = duration
        self.sampleRate = sampleRate
        self.voiceId = voiceId
        self.engineKind = engineKind
        self.modelVersion = modelVersion
        self.cacheKey = cacheKey
    }
}

public enum DJVoiceError: Error, Sendable {
    case modelUnavailable
    case downloadRequired
    case voiceUnavailable(String)
    case generationFailed(String)
    case cancelled
    case unsupportedLanguage(String)
    case storageFull
    case engineUnavailable
}

extension DJVoiceError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .modelUnavailable:
            return "The voice model isn't available on this device."
        case .downloadRequired:
            return "The voice model needs to be downloaded first."
        case .voiceUnavailable:
            return "That voice isn't available."
        case .generationFailed:
            return "The DJ line couldn't be spoken."
        case .cancelled:
            return "Speech generation was cancelled."
        case .unsupportedLanguage:
            return "That language isn't supported for DJ voice."
        case .storageFull:
            return "There's not enough storage for the voice model."
        case .engineUnavailable:
            return "No voice engine is available."
        }
    }
}

public protocol DJVoiceEngine: Sendable {
    var kind: DJVoiceEngineKind { get }
    var isAvailable: Bool { get }
    func synthesize(_ request: DJVoiceRequest) async throws -> DJVoiceAudio
    func cancelAll()
}

public extension DJVoiceEngineKind {
    var displayName: String {
        switch self {
        case .kokoroMLX: return "Neural Voice"
        case .kokoroCoreML: return "Neural Voice (Core ML)"
        case .listenify: return "Listenify"
        case .appleSpeech: return "System Voice"
        }
    }

    var usesNeuralModel: Bool {
        self == .kokoroMLX || self == .kokoroCoreML
    }
}
