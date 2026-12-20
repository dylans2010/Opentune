import Foundation

public enum AESingBackendKind: String, CaseIterable, Codable, Sendable {
    case listenify
    case legacy
}

/// Explicit lifecycle states for the Listenify Engine. Only one owner
/// (AESingEngine / AudioEnginePlayer on the main actor) changes them.
public enum AESingEngineState: String, CaseIterable, Codable, Sendable {
    case inactive
    case initializing
    case ready
    case processing
    case seeking
    case paused
    case recovering
    case stopping
    case failed
}

public enum AESingQualityProfile: String, CaseIterable, Codable, Sendable {
    case automatic
    case highQuality
    case balanced
    case efficient

    public var displayName: String {
        switch self {
        case .automatic: return "Automatic"
        case .highQuality: return "High Quality"
        case .balanced: return "Balanced"
        case .efficient: return "Efficient"
        }
    }
}

public enum AESingEngineError: Error, Equatable, Sendable {
    case unsupportedPlatform
    case modelNotReady
    case modelNotConfigured(String)
    case undecodableFile(String)
    case unexpectedModelOutput(String)
    case staleSession
    case cancelled
    case processingFailed(String)
    case engineUnavailable
}

extension AESingEngineError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unsupportedPlatform: return "Listenify Engine is not available on this platform."
        case .modelNotReady: return "Listenify Engine is not ready."
        case .modelNotConfigured(let detail): return "Listenify Engine could not be prepared. \(detail)"
        case .undecodableFile(let detail): return "This audio file could not be decoded. \(detail)"
        case .unexpectedModelOutput(let detail): return "Listenify Engine returned an unexpected result. \(detail)"
        case .staleSession: return "An old separation session was discarded."
        case .cancelled: return "Processing was cancelled."
        case .processingFailed(let detail): return "Real-time vocal processing stopped. \(detail)"
        case .engineUnavailable: return "Listenify Engine is not active."
        }
    }
}

/// DSP window contract for the native Listenify Engine. No machine-learning
/// model is referenced, loaded or downloaded by this descriptor.
public struct AESingModelDescriptor: Sendable, Equatable {
    public var modelID: String
    public var sampleRate: Double
    public var segmentSamples: Int
    public var fftSize: Int
    public var hopSize: Int
    public var frequencyBins: Int
    public var framesPerSegment: Int
    public var inputFeatureName: String
    public var outputFeatureName: String
    public var usesFloat16: Bool

    public static let listenifyNative = AESingModelDescriptor(
        modelID: "listenify-native-dsp",
        sampleRate: 44_100,
        segmentSamples: 16_384,
        fftSize: 1_024,
        hopSize: 256,
        frequencyBins: 513,
        framesPerSegment: 65,
        inputFeatureName: "",
        outputFeatureName: "",
        usesFloat16: false
    )

    public var hopSamples: Int { max(1, segmentSamples / 2) }
}

public struct AESingEngineConfiguration: Sendable {
    /// Directory that contains the existing Sing model folders. Set by the host app.
    public var modelsDirectory: URL?
    public var model: AESingModelDescriptor
    public var originalRingCapacityFrames: Int
    public var processedRingCapacityFrames: Int
    public var crossfadeMilliseconds: Float
    public var defaultQuality: AESingQualityProfile
    public var defaultBackend: AESingBackendKind

    public init(
        modelsDirectory: URL? = nil,
        model: AESingModelDescriptor = .listenifyNative,
        originalRingCapacityFrames: Int = 262_144,
        processedRingCapacityFrames: Int = 196_608,
        crossfadeMilliseconds: Float = 120,
        defaultQuality: AESingQualityProfile = .automatic,
        defaultBackend: AESingBackendKind = .listenify
    ) {
        self.modelsDirectory = modelsDirectory
        self.model = model
        self.originalRingCapacityFrames = max(model.segmentSamples + model.hopSamples, originalRingCapacityFrames)
        self.processedRingCapacityFrames = max(model.segmentSamples + model.hopSamples, processedRingCapacityFrames)
        self.crossfadeMilliseconds = crossfadeMilliseconds
        self.defaultQuality = defaultQuality
        self.defaultBackend = defaultBackend
    }
}
