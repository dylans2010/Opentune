import Foundation

// MARK: - Real-time telemetry

/// A lock-free snapshot of the render callback's health.
public struct AERealtimeTelemetry: Codable, Sendable, Hashable {
    public var renderTimeMicroseconds: Double
    public var peakRenderTimeMicroseconds: Double
    public var budgetMicroseconds: Double
    public var underrunCount: Int
    public var sampleRate: Double
    public var framesPerQuantum: Int
    public var activeNodeCount: Int
    /// Fraction of the ring buffer currently filled, 0...1.
    public var ringBufferFill: Double
    /// 0 = full quality, 1...4 = progressively shed optional processing.
    public var qualityShedLevel: Int

    public init(
        renderTimeMicroseconds: Double = 0,
        peakRenderTimeMicroseconds: Double = 0,
        budgetMicroseconds: Double = 0,
        underrunCount: Int = 0,
        sampleRate: Double = 48_000,
        framesPerQuantum: Int = 256,
        activeNodeCount: Int = 0,
        ringBufferFill: Double = 0,
        qualityShedLevel: Int = 0
    ) {
        self.renderTimeMicroseconds = renderTimeMicroseconds
        self.peakRenderTimeMicroseconds = peakRenderTimeMicroseconds
        self.budgetMicroseconds = budgetMicroseconds
        self.underrunCount = underrunCount
        self.sampleRate = sampleRate
        self.framesPerQuantum = framesPerQuantum
        self.activeNodeCount = activeNodeCount
        self.ringBufferFill = ringBufferFill
        self.qualityShedLevel = qualityShedLevel
    }

    public var cpuFraction: Double {
        budgetMicroseconds > 0 ? renderTimeMicroseconds / budgetMicroseconds : 0
    }

    public var peakFraction: Double {
        budgetMicroseconds > 0 ? peakRenderTimeMicroseconds / budgetMicroseconds : 0
    }

    public var isWithinBudget: Bool { cpuFraction < 0.7 }
}

// MARK: - Progress

/// Structured progress for long-running SDK work.
public struct AEProgressUpdate: Codable, Sendable, Hashable, Identifiable {
    public enum Phase: String, Codable, Sendable, Hashable {
        case reading
        case validating
        case decoding
        case encoding
        case analyzing
        case optimizing
        case separating
        case rendering
        case writing
        case verifying
        case finished
    }

    public var id: UUID
    public var phase: Phase
    public var completedUnits: Double
    public var totalUnits: Double
    public var message: String

    public init(
        id: UUID = UUID(),
        phase: Phase,
        completedUnits: Double,
        totalUnits: Double,
        message: String = ""
    ) {
        self.id = id
        self.phase = phase
        self.completedUnits = completedUnits
        self.totalUnits = totalUnits
        self.message = message
    }

    public var fraction: Double {
        guard totalUnits > 0 else { return 0 }
        return min(max(completedUnits / totalUnits, 0), 1)
    }
}

// MARK: - Diagnostics

/// One privacy-safe structured log record.
public struct AEDiagnosticEvent: Codable, Sendable, Hashable, Identifiable {
    public enum Level: String, Codable, Sendable, Hashable, CaseIterable {
        case debug
        case info
        case warning
        case error
    }

    public var id: UUID
    public var timestamp: Date
    public var level: Level
    public var subsystem: String
    public var message: String
    /// File names and absolute paths must already be redacted by the caller.
    public var fields: [String: String]

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: Level,
        subsystem: String,
        message: String,
        fields: [String: String] = [:]
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.subsystem = subsystem
        self.message = message
        self.fields = fields
    }
}

// MARK: - Analysis summary

/// Numeric analysis results shared with optimization, transitions and the UI.
///
/// Every field is measured; nothing is estimated when the measurement could not run.
public struct AEAnalysisMetrics: Codable, Sendable, Hashable {
    public var integratedLUFS: Double?
    public var loudnessRangeLU: Double?
    public var truePeakDBTP: Double?
    public var samplePeakDBFS: Double?
    public var crestFactorDB: Double?
    public var bpm: Double?
    public var beatConfidence: Double?
    public var musicalKey: String?
    public var camelotCode: String?
    public var tuningCents: Double?
    public var stereoCorrelation: Double?
    public var dynamicRangeDB: Double?
    public var analyzedAt: Date?
    public var analysisVersion: String

    public init(
        integratedLUFS: Double? = nil,
        loudnessRangeLU: Double? = nil,
        truePeakDBTP: Double? = nil,
        samplePeakDBFS: Double? = nil,
        crestFactorDB: Double? = nil,
        bpm: Double? = nil,
        beatConfidence: Double? = nil,
        musicalKey: String? = nil,
        camelotCode: String? = nil,
        tuningCents: Double? = nil,
        stereoCorrelation: Double? = nil,
        dynamicRangeDB: Double? = nil,
        analyzedAt: Date? = nil,
        analysisVersion: String = AEVersionInfo.analysisVersion
    ) {
        self.integratedLUFS = integratedLUFS
        self.loudnessRangeLU = loudnessRangeLU
        self.truePeakDBTP = truePeakDBTP
        self.samplePeakDBFS = samplePeakDBFS
        self.crestFactorDB = crestFactorDB
        self.bpm = bpm
        self.beatConfidence = beatConfidence
        self.musicalKey = musicalKey
        self.camelotCode = camelotCode
        self.tuningCents = tuningCents
        self.stereoCorrelation = stereoCorrelation
        self.dynamicRangeDB = dynamicRangeDB
        self.analyzedAt = analyzedAt
        self.analysisVersion = analysisVersion
    }

    public var summary: String {
        var parts: [String] = []
        if let integratedLUFS { parts.append(String(format: "%.1f LUFS", integratedLUFS)) }
        if let truePeakDBTP { parts.append(String(format: "%.1f dBTP", truePeakDBTP)) }
        if let bpm { parts.append(String(format: "%.1f BPM", bpm)) }
        if let camelotCode { parts.append(camelotCode) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Storage report

/// Byte counts per storage class, always separated into protected and evictable.
public struct AEStorageReport: Codable, Sendable, Hashable {
    public var analysisBytes: Int64
    public var profileBytes: Int64
    public var waveformBytes: Int64
    public var stemBytes: Int64
    public var containerBytes: Int64
    public var modelBytes: Int64
    public var rangeCacheBytes: Int64

    public init(
        analysisBytes: Int64 = 0,
        profileBytes: Int64 = 0,
        waveformBytes: Int64 = 0,
        stemBytes: Int64 = 0,
        containerBytes: Int64 = 0,
        modelBytes: Int64 = 0,
        rangeCacheBytes: Int64 = 0
    ) {
        self.analysisBytes = analysisBytes
        self.profileBytes = profileBytes
        self.waveformBytes = waveformBytes
        self.stemBytes = stemBytes
        self.containerBytes = containerBytes
        self.modelBytes = modelBytes
        self.rangeCacheBytes = rangeCacheBytes
    }

    public var protectedBytes: Int64 { containerBytes }
    public var evictableBytes: Int64 {
        analysisBytes + profileBytes + waveformBytes + stemBytes + modelBytes + rangeCacheBytes
    }
    public var totalBytes: Int64 { protectedBytes + evictableBytes }
}
