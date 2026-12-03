import Foundation

// MARK: - Shared DJ voice contract (slice A)
//
// These types are the shared contract every DJ voice slice codes against.
// Names and cases are fixed by the launch brief; do not rename them.
// The neural engine is the CoreML route (see KOKORO-RESEARCH.md): the
// `kokoroMLX` case is retained for the profile default and for a future
// MLX engine, but v1 synthesis uses `kokoroCoreML`.

// MARK: - Engine kinds

public enum DJVoiceEngineKind: String, Codable, CaseIterable, Sendable {
    case kokoroMLX
    case kokoroCoreML
    case appleSpeech
}

// MARK: - Voice state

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

// MARK: - Model status

public enum DJVoiceModelStatus: Sendable, Equatable {
    case unknown
    case notInstalled
    case downloading(progress: Double)
    case installed(version: String)
    case failed(String)
    case unavailable
}

// MARK: - Synthesis request

public struct DJVoiceRequest: Sendable, Hashable {
    public var text: String
    public var voiceId: String
    public var language: String
    public var speechRate: Double
    public var processingFingerprint: String
    /// Model version the audio was rendered with. Empty when the caller
    /// does not pin a version; `DJVoiceManager` always fills in the
    /// version of the model that actually rendered the audio.
    public var modelVersion: String
    /// Engine the request is routed to. `DJVoiceManager` normalizes this
    /// to the engine that actually renders (e.g. a `.kokoroMLX` request
    /// renders on the CoreML engine in v1) before cache lookup.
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

    /// Construction from the cache-key test shape (slice E): no explicit
    /// language, so it is derived from the voice id's language prefix.
    public init(
        text: String,
        voiceId: String,
        speechRate: Double,
        modelVersion: String,
        processingFingerprint: String
    ) {
        self.text = text
        self.voiceId = voiceId
        self.language = DJVoiceCatalog.language(forVoiceId: voiceId) ?? "en-US"
        self.speechRate = speechRate
        self.processingFingerprint = processingFingerprint
        self.modelVersion = modelVersion
        self.engineKind = .kokoroCoreML
    }

    /// Stable, filesystem-safe cache key for this request: 64 lowercase hex
    /// characters (SHA-256), so it never leaks the spoken text into a
    /// filename and never exceeds filesystem limits. Any change to the
    /// text, voice, language, rate, processing fingerprint, model version
    /// or engine produces a different key.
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

    /// Canonical key builder shared by `cacheKey` and by
    /// `DJVoiceManager.cacheKey(for:modelVersion:)` so both always agree.
    public static func cacheKey(
        text: String,
        voiceId: String,
        language: String,
        speechRate: Double,
        processingFingerprint: String,
        modelVersion: String,
        engineKind: DJVoiceEngineKind
    ) -> String {
        // Length-prefix the text so no separator collision can alias two
        // different requests to the same key. The rate uses its bit
        // pattern so equal Doubles always key equal.
        var canonical = "djvoice-v1\n"
        canonical += "\(text.utf8.count)\n"
        canonical += text
        canonical += "\n\(voiceId)\n\(language)\n\(speechRate.bitPattern)\n\(processingFingerprint)\n\(modelVersion)\n\(engineKind.rawValue)"
        return SingSHA256.hash(Data(canonical.utf8))
    }
}

// MARK: - Synthesized audio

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

// MARK: - Errors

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
    // Generic copy only: no model name ever appears in a user-facing
    // string. Internal detail stays in logs, never in these strings.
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

// MARK: - Engine protocol

public protocol DJVoiceEngine: Sendable {
    var kind: DJVoiceEngineKind { get }
    var isAvailable: Bool { get }
    func synthesize(_ request: DJVoiceRequest) async throws -> DJVoiceAudio
    func cancelAll()
}

// MARK: - User-facing engine names

public extension DJVoiceEngineKind {
    /// User-facing engine names. The neural engine is described generically;
    /// no model name ever appears in the UI. Defined in Core so both the
    /// iOS and macOS targets can use it (the macOS target compiles only
    /// `macOS/` sources and cannot see view-local extensions).
    var displayName: String {
        switch self {
        case .kokoroMLX: return "Neural Voice"
        case .kokoroCoreML: return "Neural Voice (Core ML)"
        case .appleSpeech: return "Apple Speech"
        }
    }
}
