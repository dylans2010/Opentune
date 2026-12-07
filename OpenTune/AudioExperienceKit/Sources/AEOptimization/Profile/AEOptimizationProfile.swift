import AEFoundation
import AEDSP
import AEFormat
import AEIntelligence
import Foundation

// AEOptimization — deterministic, verifiable per-recording optimization.
//
// The engine never decides that a track is "optimized" on its own. It compiles a plan, measures
// what it can, and hands the result to `VerificationGate`, which only reports `.optimized` when
// every required gate actually ran and passed.

// MARK: - Processing steps

/// One immutable, serialisable step in a resolved processing plan.
///
/// Steps are data, not live graph nodes: the playback host compiles them against the current
/// hardware. A step that the build cannot execute is never emitted.
public struct AEProcessingStep: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable, Hashable, CaseIterable {
        case loudnessGain
        case parametricEQ
        case dynamicEQ
        case compressor
        case limiter
        case spatializer
        case acousticRoom
        case resampler
        case dither
        case stemMixer

        public var displayName: String {
            switch self {
            case .loudnessGain: "Loudness Gain"
            case .parametricEQ: "Parametric EQ"
            case .dynamicEQ: "Dynamic EQ"
            case .compressor: "Dynamics"
            case .limiter: "True-Peak Limiter"
            case .spatializer: "Spatial Rendering"
            case .acousticRoom: "Acoustic Environment"
            case .resampler: "Resampler"
            case .dither: "Dither"
            case .stemMixer: "Stem Mix"
            }
        }
    }

    public var id: UUID
    public var kind: Kind
    public var name: String
    public var gainDB: Double
    public var eqBands: [AEEQBand]
    public var compressor: AECompressorParameters
    public var limiter: AELimiterConfiguration
    public var spatial: AESpatialNodeParameters
    public var roomPreset: AEConfiguration.Acoustics.Preset?
    public var inputSampleRate: Double
    public var outputSampleRate: Double
    public var ditherBits: Int
    public var ditherMode: AEDSPConfiguration.DitherMode
    public var note: String

    public init(
        id: UUID = UUID(),
        kind: Kind,
        name: String? = nil,
        gainDB: Double = 0,
        eqBands: [AEEQBand] = [],
        compressor: AECompressorParameters = AECompressorParameters(),
        limiter: AELimiterConfiguration = AELimiterConfiguration(),
        spatial: AESpatialNodeParameters = AESpatialNodeParameters(),
        roomPreset: AEConfiguration.Acoustics.Preset? = nil,
        inputSampleRate: Double = 0,
        outputSampleRate: Double = 0,
        ditherBits: Int = 24,
        ditherMode: AEDSPConfiguration.DitherMode = .tpdf,
        note: String = ""
    ) {
        self.id = id
        self.kind = kind
        self.name = name ?? kind.displayName
        self.gainDB = gainDB
        self.eqBands = eqBands
        self.compressor = compressor
        self.limiter = limiter
        self.spatial = spatial
        self.roomPreset = roomPreset
        self.inputSampleRate = inputSampleRate
        self.outputSampleRate = outputSampleRate
        self.ditherBits = ditherBits
        self.ditherMode = ditherMode
        self.note = note
    }
}

// MARK: - Loudness record

/// A serialisable snapshot of a loudness decision. Keeping the numbers rather than the planner type
/// makes profiles stable across SDK versions.
public struct AELoudnessRecord: Codable, Sendable, Hashable {
    public var targetLUFS: Double
    public var trackLUFS: Double
    public var truePeakDBTP: Double
    public var appliedGainDB: Double
    public var isPeakLimited: Bool

    public init(targetLUFS: Double, trackLUFS: Double, truePeakDBTP: Double, appliedGainDB: Double, isPeakLimited: Bool) {
        self.targetLUFS = targetLUFS
        self.trackLUFS = trackLUFS
        self.truePeakDBTP = truePeakDBTP
        self.appliedGainDB = appliedGainDB
        self.isPeakLimited = isPeakLimited
    }

    public init(plan: AELoudnessGainPlan) {
        self.init(
            targetLUFS: plan.targetLUFS,
            trackLUFS: plan.trackLUFS,
            truePeakDBTP: plan.truePeakDBTP,
            appliedGainDB: plan.gainDB,
            isPeakLimited: plan.isPeakLimited
        )
    }

    public var summary: String {
        let limited = isPeakLimited ? " (peak-limited)" : ""
        return String(format: "%+.1f dB → %.1f LUFS%@", appliedGainDB, trackLUFS + appliedGainDB, limited)
    }
}

// MARK: - Profile

/// The persisted optimization profile for one recording.
public struct AEOptimizationProfile: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: String { trackID }

    public var schemaVersion: Int
    public var trackID: String
    public var contentDigest: String
    public var provenance: AESourceProvenance
    public var metrics: AEAnalysisMetrics
    public var processingMode: AEProcessingMode
    public var steps: [AEProcessingStep]
    public var loudness: AELoudnessRecord?
    public var transitionReady: Bool
    public var capabilities: AECapabilityMatrix
    public var verification: AEVerificationResult
    public var invalidationKey: String
    public var profileDigest: String
    public var createdAt: Date

    public init(
        schemaVersion: Int = AEOptimizationProfile.currentSchemaVersion,
        trackID: String,
        contentDigest: String,
        provenance: AESourceProvenance,
        metrics: AEAnalysisMetrics,
        processingMode: AEProcessingMode,
        steps: [AEProcessingStep],
        loudness: AELoudnessRecord? = nil,
        transitionReady: Bool = false,
        capabilities: AECapabilityMatrix = AECapabilityMatrix(),
        verification: AEVerificationResult = .pending,
        invalidationKey: String = "",
        profileDigest: String = "",
        createdAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.trackID = trackID
        self.contentDigest = contentDigest
        self.provenance = provenance
        self.metrics = metrics
        self.processingMode = processingMode
        self.steps = steps
        self.loudness = loudness
        self.transitionReady = transitionReady
        self.capabilities = capabilities
        self.verification = verification
        self.invalidationKey = invalidationKey
        self.profileDigest = profileDigest
        self.createdAt = createdAt
    }

    /// Canonical bytes that the digest covers. Deliberately excludes `profileDigest` and
    /// `createdAt` so re-running the same plan on the same inputs is deterministic.
    fileprivate func digestInput() -> AEOptimizationProfileDigestInput {
        AEOptimizationProfileDigestInput(
            schemaVersion: schemaVersion,
            trackID: trackID,
            contentDigest: contentDigest,
            provenance: provenance,
            metrics: metrics,
            processingMode: processingMode,
            steps: steps.map(AEOptimizationProfileDigestStep.init),
            loudness: loudness,
            transitionReady: transitionReady,
            capabilities: capabilities,
            invalidationKey: invalidationKey
        )
    }

    public mutating func seal() {
        profileDigest = Self.computeDigest(self)
    }

    public static func computeDigest(_ profile: AEOptimizationProfile) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(profile.digestInput()) else { return "" }
        return AESHA256.hexDigest(data)
    }

    public func isDigestValid() -> Bool {
        !profileDigest.isEmpty && profileDigest == Self.computeDigest(self)
    }

    public var isVerified: Bool {
        verification.passedRequired && verification.state == .optimized && isDigestValid()
    }

    public var state: AEOptimizationState { verification.state }

    public var summary: String {
        "\(steps.count) steps · \(metrics.summary) · \(state.displayName)"
    }
}

/// The exact bytes covered by `profileDigest`.
private struct AEOptimizationProfileDigestInput: Codable {
    var schemaVersion: Int
    var trackID: String
    var contentDigest: String
    var provenance: AESourceProvenance
    var metrics: AEAnalysisMetrics
    var processingMode: AEProcessingMode
    var steps: [AEOptimizationProfileDigestStep]
    var loudness: AELoudnessRecord?
    var transitionReady: Bool
    var capabilities: AECapabilityMatrix
    var invalidationKey: String
}

/// A processing step as it participates in the profile digest.
///
/// The step's `id` is a local identity for UI and host editing, not a property of the sound. Two
/// profiles built from identical evidence must seal to the same digest, so the UUID is excluded.
private struct AEOptimizationProfileDigestStep: Codable {
    var kind: AEProcessingStep.Kind
    var name: String
    var gainDB: Double
    var eqBands: [AEEQBand]
    var compressor: AECompressorParameters
    var limiter: AELimiterConfiguration
    var spatial: AESpatialNodeParameters
    var roomPreset: AEConfiguration.Acoustics.Preset?
    var inputSampleRate: Double
    var outputSampleRate: Double
    var ditherBits: Int
    var ditherMode: AEDSPConfiguration.DitherMode
    var note: String

    init(_ step: AEProcessingStep) {
        kind = step.kind
        name = step.name
        gainDB = step.gainDB
        eqBands = step.eqBands
        compressor = step.compressor
        limiter = step.limiter
        spatial = step.spatial
        roomPreset = step.roomPreset
        inputSampleRate = step.inputSampleRate
        outputSampleRate = step.outputSampleRate
        ditherBits = step.ditherBits
        ditherMode = step.ditherMode
        note = step.note
    }
}

// MARK: - Sidecar link

/// The lightweight non-destructive artifact written next to a source file.
public struct AEOptimizationSidecar: Codable, Sendable, Hashable {
    public var schemaVersion: Int
    public var contentDigest: String
    public var trackID: String
    public var state: AEOptimizationState
    public var metrics: AEAnalysisMetrics
    public var invalidationKey: String
    public var profileDigest: String
    public var updatedAt: Date

    public init(
        schemaVersion: Int = AEOptimizationProfile.currentSchemaVersion,
        contentDigest: String,
        trackID: String,
        state: AEOptimizationState,
        metrics: AEAnalysisMetrics,
        invalidationKey: String,
        profileDigest: String,
        updatedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.contentDigest = contentDigest
        self.trackID = trackID
        self.state = state
        self.metrics = metrics
        self.invalidationKey = invalidationKey
        self.profileDigest = profileDigest
        self.updatedAt = updatedAt
    }

    public init(profile: AEOptimizationProfile) {
        self.init(
            contentDigest: profile.contentDigest,
            trackID: profile.trackID,
            state: profile.verification.state,
            metrics: profile.metrics,
            invalidationKey: profile.invalidationKey,
            profileDigest: profile.profileDigest
        )
    }
}
