import Foundation

// MARK: - Provenance

/// The truthful origin of a recording. Nothing in the SDK may upgrade these values by inference.
public struct AESourceProvenance: Codable, Sendable, Hashable {
    /// Original container identifier (`wav`, `aiff`, `flac`, `m4a`, `mp3`, `ae`, `hls`, `http`).
    public var sourceContainer: String
    /// Original codec identifier (`LPCM`, `ALAC`, `FLAC`, `AAC`, `MP3`, `Opus`, `AELC`).
    public var sourceCodec: String
    public var bitrateKbps: Int?
    public var sampleRate: Double
    public var bitDepth: Int
    public var channelCount: Int
    public var channelLayout: String?
    /// Encoder/tool that produced the source when known.
    public var encodedBy: String?
    /// SHA-256 of the source payload, lowercase hex. Empty when never computed.
    public var sourceDigest: String
    /// True for any source that passed through a lossy encoder at any point.
    public var isLossyOrigin: Bool
    /// True when the source is a native Audio Experience container.
    public var isNativeContainer: Bool
    /// True when stems were produced by a separation model rather than delivered by the artist.
    public var stemsAreEstimated: Bool
    /// True when objects were derived from a stereo/estimated analysis rather than authored.
    public var objectsAreEstimated: Bool
    /// True when the file was re-wrapped or transcoded by OpenTune.
    public var reencoded: Bool
    /// Human-readable note about known limitations of the source.
    public var notes: [String]

    public init(
        sourceContainer: String,
        sourceCodec: String,
        bitrateKbps: Int? = nil,
        sampleRate: Double,
        bitDepth: Int,
        channelCount: Int,
        channelLayout: String? = nil,
        encodedBy: String? = nil,
        sourceDigest: String = "",
        isLossyOrigin: Bool = false,
        isNativeContainer: Bool = false,
        stemsAreEstimated: Bool = false,
        objectsAreEstimated: Bool = false,
        reencoded: Bool = false,
        notes: [String] = []
    ) {
        self.sourceContainer = sourceContainer
        self.sourceCodec = sourceCodec
        self.bitrateKbps = bitrateKbps
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
        self.channelCount = channelCount
        self.channelLayout = channelLayout
        self.encodedBy = encodedBy
        self.sourceDigest = sourceDigest
        self.isLossyOrigin = isLossyOrigin
        self.isNativeContainer = isNativeContainer
        self.stemsAreEstimated = stemsAreEstimated
        self.objectsAreEstimated = objectsAreEstimated
        self.reencoded = reencoded
        self.notes = notes
    }

    public var qualityTier: AEQualityTier {
        if isLossyOrigin { return bitrateKbps ?? 0 >= 256 ? .lossyHigh : .lossyStandard }
        if bitDepth >= 24 && sampleRate >= 88_200 { return .highResolutionLossless }
        if bitDepth >= 16 { return .lossless }
        return .unknown
    }

    public var summary: String {
        var parts = ["\(sourceCodec)", "\(Int(sampleRate)) Hz", "\(bitDepth)-bit", "\(channelCount) ch"]
        if let bitrateKbps { parts.append("\(bitrateKbps) kbps") }
        return parts.joined(separator: " · ")
    }

    /// A lossy source can never become lossless; this mirrors that rule in code.
    public func reprovenancedAsNativeContainer(digest: String) -> AESourceProvenance {
        var copy = self
        copy.isNativeContainer = true
        copy.reencoded = true
        copy.sourceDigest = digest
        if isLossyOrigin {
            copy.notes.append("Transcoded from a lossy source. No audio was restored by the conversion.")
        }
        return copy
    }
}

// MARK: - Quality tiers

/// Coarse quality classification. Purely descriptive of the source, never of processing.
public enum AEQualityTier: String, Codable, Sendable, CaseIterable, Hashable {
    case losslessMaster
    case highResolutionLossless
    case lossless
    case lossyHigh
    case lossyStandard
    case unknown

    public var displayName: String {
        switch self {
        case .losslessMaster: "Lossless Master"
        case .highResolutionLossless: "High-Resolution Lossless"
        case .lossless: "Lossless"
        case .lossyHigh: "High-Quality Lossy"
        case .lossyStandard: "Lossy"
        case .unknown: "Unknown"
        }
    }

    public var isLossless: Bool {
        switch self {
        case .losslessMaster, .highResolutionLossless, .lossless: true
        default: false
        }
    }
}

// MARK: - Fidelity classes

/// The three-tier (plus exclusive hardware) truth matrix for an active signal path.
public enum AEFidelityClass: String, Codable, Sendable, CaseIterable, Hashable {
    /// Decoder output equals the stored PCM bit for bit.
    case bitPerfectDecoding
    /// App output equals decoder output; the OS or transport may still alter it downstream.
    case unprocessedApplicationOutput
    /// Audio Experience processing is active.
    case enhancedAudioExperience
    /// Verified end-to-end exclusive path on a rate-matched, hogged macOS DAC.
    case bitPerfectHardwarePath

    public var displayName: String {
        switch self {
        case .bitPerfectDecoding: "Bit-Perfect Decoding"
        case .unprocessedApplicationOutput: "Unprocessed Application Output"
        case .enhancedAudioExperience: "Enhanced Audio Experience Path"
        case .bitPerfectHardwarePath: "Bit-Perfect Hardware Path"
        }
    }

    public var isBitPerfectClaim: Bool {
        self == .bitPerfectDecoding || self == .bitPerfectHardwarePath
    }
}

// MARK: - Capability matrix

/// What the current build, source and hardware can actually do.
public struct AECapabilityMatrix: Codable, Sendable, Hashable {
    public var decodeAELC = true
    public var encodeAELC = true
    public var decodeALAC = false
    public var decodeFLAC = false
    public var decodePCM = false
    public var decodeLossy = false
    public var containerRead = true
    public var containerWrite = true
    public var fecRecovery = true
    public var nativeStems = false
    public var nativeSpatialObjects = false
    public var hoaRendering = true
    public var binauralRendering = true
    public var headTracking = false
    public var hardwareRateMatch = false
    public var exclusiveHogMode = false
    public var mirAnalysis = true
    public var stemSeparation = false
    public var optimizationScheduling = true
    public var offlineRendering = true
    public var hardwareRouteKnown = false
    /// Honest description of anything this environment cannot do.
    public var limitations: [String] = []

    public init() {}

    public var supportedCount: Int {
        [
            decodeAELC, encodeAELC, decodeALAC, decodeFLAC, decodePCM, decodeLossy,
            containerRead, containerWrite, fecRecovery, nativeStems, nativeSpatialObjects,
            hoaRendering, binauralRendering, headTracking, hardwareRateMatch, exclusiveHogMode,
            mirAnalysis, stemSeparation, optimizationScheduling, offlineRendering, hardwareRouteKnown,
        ].filter { $0 }.count
    }
}

// MARK: - Track descriptor

/// A host-supplied description of a playable item. The SDK never mutates the host's model.
public struct AETrackDescriptor: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var artist: String
    public var album: String
    public var durationSeconds: Double
    public var sourceURL: URL?
    public var provenance: AESourceProvenance?
    public var isStream: Bool

    public init(
        id: String,
        title: String,
        artist: String = "",
        album: String = "",
        durationSeconds: Double = 0,
        sourceURL: URL? = nil,
        provenance: AESourceProvenance? = nil,
        isStream: Bool = false
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.durationSeconds = durationSeconds
        self.sourceURL = sourceURL
        self.provenance = provenance
        self.isStream = isStream
    }
}
