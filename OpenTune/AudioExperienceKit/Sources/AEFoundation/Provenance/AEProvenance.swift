import Foundation

public struct AESourceProvenance: Codable, Sendable, Hashable {
    public var sourceContainer: String
    public var sourceCodec: String
    public var bitrateKbps: Int?
    public var sampleRate: Double
    public var bitDepth: Int
    public var channelCount: Int
    public var channelLayout: String?
    public var encodedBy: String?
    public var sourceDigest: String
    public var isLossyOrigin: Bool
    public var isNativeContainer: Bool
    public var stemsAreEstimated: Bool
    public var objectsAreEstimated: Bool
    public var reencoded: Bool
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

public enum AEFidelityClass: String, Codable, Sendable, CaseIterable, Hashable {
    case bitPerfectDecoding
    case unprocessedApplicationOutput
    case enhancedAudioExperience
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
