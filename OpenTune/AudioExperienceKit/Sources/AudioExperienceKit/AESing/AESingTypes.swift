import Foundation

public enum AESingBackendKind: String, CaseIterable, Codable, Sendable {
    case listenify
    case legacy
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
        case .modelNotReady: return "No vocal separation model is downloaded yet."
        case .modelNotConfigured(let detail): return "The separation model could not be prepared. \(detail)"
        case .undecodableFile(let detail): return "This audio file could not be decoded. \(detail)"
        case .unexpectedModelOutput(let detail): return "The separation model returned an unexpected result. \(detail)"
        case .staleSession: return "An old separation session was discarded."
        case .cancelled: return "Processing was cancelled."
        case .processingFailed(let detail): return "Real-time separation stopped. \(detail)"
        case .engineUnavailable: return "Listenify Engine is not active."
        }
    }
}

/// Model contract for the UVR MDX-Net Voc FT Core ML package already used by Sing.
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

    public static let uvrMDXVocFT = AESingModelDescriptor(
        modelID: "uvr-mdx-voc-ft",
        sampleRate: 44_100,
        segmentSamples: 262_144,
        fftSize: 6_144,
        hopSize: 1_024,
        frequencyBins: 3_072,
        framesPerSegment: 256,
        inputFeatureName: "input",
        outputFeatureName: "output",
        usesFloat16: true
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
        model: AESingModelDescriptor = .uvrMDXVocFT,
        originalRingCapacityFrames: Int = 458_752,
        processedRingCapacityFrames: Int = 262_144,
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
