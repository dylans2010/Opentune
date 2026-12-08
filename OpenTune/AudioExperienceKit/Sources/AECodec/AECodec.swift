import Foundation
import AEFoundation
import AEFormat

public enum AEAudioFileKind: String, Codable, Sendable, Hashable, CaseIterable {
    case audioExperience
    case wave
    case aiff
    case caf
    case flac
    case mpeg4Audio
    case mpegAudio
    case ogg
    case unknown

    public var displayName: String {
        switch self {
        case .audioExperience: "Audio Experience Container"
        case .wave: "WAV (LPCM)"
        case .aiff: "AIFF (LPCM)"
        case .caf: "CAF (LPCM)"
        case .flac: "FLAC (lossless)"
        case .mpeg4Audio: "MPEG-4 / AAC (not decoded)"
        case .mpegAudio: "MPEG Audio (not decoded)"
        case .ogg: "Ogg / Vorbis / Opus (not decoded)"
        case .unknown: "Unknown"
        }
    }

    public var hasNativeDecoder: Bool {
        switch self {
        case .audioExperience, .wave, .aiff, .caf, .flac: true
        default: false
        }
    }

    public var fileExtension: String {
        switch self {
        case .audioExperience: "ae"
        case .wave: "wav"
        case .aiff: "aiff"
        case .caf: "caf"
        case .flac: "flac"
        case .mpeg4Audio: "m4a"
        case .mpegAudio: "mp3"
        case .ogg: "ogg"
        case .unknown: "bin"
        }
    }
}

public struct AEDecodedAudio: Sendable {
    public var pcm: AEIntegerPCM
    public var provenance: AESourceProvenance
    public var kind: AEAudioFileKind
    public var metadata: [String: String]
    public var artwork: AEArtworkDescriptor?

    public init(
        pcm: AEIntegerPCM,
        provenance: AESourceProvenance,
        kind: AEAudioFileKind,
        metadata: [String: String] = [:],
        artwork: AEArtworkDescriptor? = nil
    ) {
        self.pcm = pcm
        self.provenance = provenance
        self.kind = kind
        self.metadata = metadata
        self.artwork = artwork
    }

    public var frameCount: Int { pcm.frameCount }
    public var format: AEAudioFormat { pcm.format }
}

public struct AESourceInspectionReport: Codable, Sendable, Hashable {
    public var name: String
    public var kind: AEAudioFileKind
    public var fileBytes: Int64
    public var format: AEAudioFormat?
    public var provenance: AESourceProvenance?
    public var frameCount: Int64
    public var durationSeconds: Double
    public var isNativeContainer: Bool
    public var streamCount: Int
    public var stemCount: Int
    public var objectCount: Int
    public var hasStems: Bool
    public var hasSpatialObjects: Bool
    public var hasAnalysis: Bool
    public var analysisMetrics: AEAnalysisMetrics?
    public var capabilities: AECapabilityMatrix
    public var warnings: [String]

    public init(
        name: String,
        kind: AEAudioFileKind,
        fileBytes: Int64,
        format: AEAudioFormat?,
        provenance: AESourceProvenance?,
        frameCount: Int64,
        durationSeconds: Double,
        isNativeContainer: Bool,
        streamCount: Int = 0,
        stemCount: Int = 0,
        objectCount: Int = 0,
        hasStems: Bool = false,
        hasSpatialObjects: Bool = false,
        hasAnalysis: Bool = false,
        analysisMetrics: AEAnalysisMetrics? = nil,
        capabilities: AECapabilityMatrix,
        warnings: [String] = []
    ) {
        self.name = name
        self.kind = kind
        self.fileBytes = fileBytes
        self.format = format
        self.provenance = provenance
        self.frameCount = frameCount
        self.durationSeconds = durationSeconds
        self.isNativeContainer = isNativeContainer
        self.streamCount = streamCount
        self.stemCount = stemCount
        self.objectCount = objectCount
        self.hasStems = hasStems
        self.hasSpatialObjects = hasSpatialObjects
        self.hasAnalysis = hasAnalysis
        self.analysisMetrics = analysisMetrics
        self.capabilities = capabilities
        self.warnings = warnings
    }

    public var summary: String {
        var parts: [String] = [kind.displayName]
        if let format {
            parts.append("\(Int(format.sampleRate)) Hz")
            parts.append(format.sampleFormat.displayName)
            parts.append("\(format.channelCount) ch")
        }
        parts.append(String(format: "%.2f s", durationSeconds))
        return parts.joined(separator: " · ")
    }
}

public enum AECodecCapabilities {
    public static var current: AECapabilityMatrix {
        var matrix = AECapabilityMatrix()
        matrix.decodeAELC = true
        matrix.encodeAELC = true
        matrix.decodePCM = true
        matrix.containerRead = true
        matrix.containerWrite = true
        matrix.fecRecovery = true
        #if canImport(AudioToolbox)
        matrix.decodeALAC = true
        matrix.decodeFLAC = true
        #else
        matrix.decodeALAC = false
        matrix.decodeFLAC = false
        #endif
        matrix.decodeLossy = false
        matrix.limitations = [
            "ALAC and FLAC use the platform ExtAudioFile converter; Ogg FLAC and lossy MPEG-4 are not decoded.",
            "Lossy sources (AAC, MP3, Opus, Vorbis) are detected but need a host decoder.",
        ]
        return matrix
    }
}
