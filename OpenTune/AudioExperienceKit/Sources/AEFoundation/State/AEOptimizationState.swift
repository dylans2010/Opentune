import Foundation

// MARK: - Optimization lifecycle

/// The persisted lifecycle of one recording's optimization profile.
///
/// The verified badge is only ever shown for `.optimized`.
public enum AEOptimizationState: Codable, Sendable, Hashable {
    case notAnalyzed
    case queued
    case analyzing
    case optimizing
    case optimized
    /// A verified subset of the capabilities passed and the policy allows disclosure.
    case partiallySupported(reason: String)
    case outdated
    case unsupported(reason: String)
    case failed(reason: String)

    public var displayName: String {
        switch self {
        case .notAnalyzed: "Not Analyzed"
        case .queued: "Queued"
        case .analyzing: "Analyzing"
        case .optimizing: "Optimizing"
        case .optimized: "Optimized"
        case .partiallySupported: "Partially Supported"
        case .outdated: "Outdated"
        case .unsupported: "Unsupported"
        case .failed: "Failed"
        }
    }

    public var isVerified: Bool {
        if case .optimized = self { return true }
        if case .partiallySupported = self { return true }
        return false
    }

    public var isTerminalFailure: Bool {
        switch self {
        case .unsupported, .failed: true
        default: false
        }
    }

    public var isInFlight: Bool {
        switch self {
        case .queued, .analyzing, .optimizing: true
        default: false
        }
    }
}

// MARK: - Processing mode

/// The user-visible processing intent for playback.
public enum AEProcessingMode: String, Codable, Sendable, CaseIterable, Hashable {
    /// All optional processing bypassed; verified null path.
    case originalAudio
    /// Loudness matching, adaptive EQ and dynamics only as configured.
    case adaptive
    /// Adaptive processing plus spatial rendering.
    case immersive
    /// Multi-stem workstation playback.
    case studio

    public var displayName: String {
        switch self {
        case .originalAudio: "Original Audio"
        case .adaptive: "Adaptive"
        case .immersive: "Immersive"
        case .studio: "Studio"
        }
    }
}

/// The user-selectable processing profile.
public enum AEProcessingProfile: String, Codable, Sendable, CaseIterable, Hashable {
    case reference
    case balanced
    case immersive
    case powerSaver
    case custom

    public var displayName: String {
        switch self {
        case .reference: "Reference"
        case .balanced: "Balanced"
        case .immersive: "Immersive"
        case .powerSaver: "Power Saver"
        case .custom: "Custom"
        }
    }
}

// MARK: - Signal path

/// One truthful stage in the active playback chain.
public struct AESignalPathNode: Codable, Sendable, Hashable, Identifiable {
    public enum Role: String, Codable, Sendable, Hashable {
        case source
        case integrity
        case decoder
        case analysis
        case processing
        case spatial
        case resampling
        case dithering
        case volume
        case transport
        case hardware
    }

    public var id: String
    public var title: String
    public var detail: String
    public var role: Role
    /// Latency this stage adds, in frames at the session sample rate.
    public var latencyFrames: Int
    /// Measured or configured gain delta in dB; zero when the stage is linear at unity.
    public var gainDB: Double
    public var isBypassed: Bool

    public init(
        id: String,
        title: String,
        detail: String,
        role: Role,
        latencyFrames: Int = 0,
        gainDB: Double = 0,
        isBypassed: Bool = false
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.role = role
        self.latencyFrames = latencyFrames
        self.gainDB = gainDB
        self.isBypassed = isBypassed
    }
}

/// A complete, inspectable account of one playback session.
public struct AESignalPathReport: Codable, Sendable, Hashable {
    public var nodes: [AESignalPathNode]
    public var fidelity: AEFidelityClass
    public var source: AESourceProvenance?
    public var decoderName: String
    public var outputSampleRate: Double
    public var hardwareRoute: String?
    public var limitations: [String]
    public var capturedAt: Date

    public init(
        nodes: [AESignalPathNode],
        fidelity: AEFidelityClass,
        source: AESourceProvenance?,
        decoderName: String,
        outputSampleRate: Double,
        hardwareRoute: String? = nil,
        limitations: [String] = [],
        capturedAt: Date = Date()
    ) {
        self.nodes = nodes
        self.fidelity = fidelity
        self.source = source
        self.decoderName = decoderName
        self.outputSampleRate = outputSampleRate
        self.hardwareRoute = hardwareRoute
        self.limitations = limitations
        self.capturedAt = capturedAt
    }

    public var totalLatencyFrames: Int {
        nodes.reduce(0) { $0 + ($1.isBypassed ? 0 : $1.latencyFrames) }
    }

    public var activeNodes: [AESignalPathNode] { nodes.filter { !$0.isBypassed } }

    /// Concise one-line chain used by diagnostics and the CLI.
    public var chainDescription: String {
        nodes.map { $0.isBypassed ? "\($0.title) (bypassed)" : $0.title }.joined(separator: " → ")
    }
}

// MARK: - Stem and object truth

/// How a stem set came to exist.
public enum AEStemOrigin: String, Codable, Sendable, Hashable {
    case studioNative
    case estimated
    case unavailable

    public var displayName: String {
        switch self {
        case .studioNative: "Native Studio Stems"
        case .estimated: "Estimated Stems"
        case .unavailable: "Unavailable"
        }
    }
}

/// How an immersive presentation was produced.
public enum AEImmersiveProvenance: String, Codable, Sendable, Hashable {
    case originalStereo
    case immersiveStereo
    case estimatedObjects
    case nativeStudioObjects

    public var displayName: String {
        switch self {
        case .originalStereo: "Original Stereo"
        case .immersiveStereo: "Immersive Rendering of Stereo"
        case .estimatedObjects: "Estimated Object-Based Rendering"
        case .nativeStudioObjects: "Native Artist-Authored Immersive"
        }
    }
}
