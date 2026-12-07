import Foundation
import AEFoundation
import AEIntelligence

// MARK: - Feature summary

/// A compact, measurable feature vector shared with the host's discovery systems.
///
/// Fields that were not measured stay `nil`; a missing measurement never becomes a zero.
public struct AEMusicalFeatureSummary: Codable, Sendable, Hashable {
    public var contentDigest: String
    public var bpm: Double?
    public var camelotCode: String?
    public var musicalKey: String?
    public var integratedLUFS: Double?
    public var truePeakDBTP: Double?
    public var crestFactorDB: Double?
    public var spectralCentroidHz: Double?
    public var spectralFlatness: Double?
    public var harmonicPercussiveRatio: Double?
    public var stereoCorrelation: Double?
    public var tuningCents: Double?
    public var rhythmicDensity: Double?
    public var vocalCoverage: Double?
    public var sectionCount: Int
    public var beatCount: Int
    public var analysisVersion: String

    public init(
        contentDigest: String,
        bpm: Double? = nil,
        camelotCode: String? = nil,
        musicalKey: String? = nil,
        integratedLUFS: Double? = nil,
        truePeakDBTP: Double? = nil,
        crestFactorDB: Double? = nil,
        spectralCentroidHz: Double? = nil,
        spectralFlatness: Double? = nil,
        harmonicPercussiveRatio: Double? = nil,
        stereoCorrelation: Double? = nil,
        tuningCents: Double? = nil,
        rhythmicDensity: Double? = nil,
        vocalCoverage: Double? = nil,
        sectionCount: Int = 0,
        beatCount: Int = 0,
        analysisVersion: String = AEVersionInfo.analysisVersion
    ) {
        self.contentDigest = contentDigest
        self.bpm = bpm
        self.camelotCode = camelotCode
        self.musicalKey = musicalKey
        self.integratedLUFS = integratedLUFS
        self.truePeakDBTP = truePeakDBTP
        self.crestFactorDB = crestFactorDB
        self.spectralCentroidHz = spectralCentroidHz
        self.spectralFlatness = spectralFlatness
        self.harmonicPercussiveRatio = harmonicPercussiveRatio
        self.stereoCorrelation = stereoCorrelation
        self.tuningCents = tuningCents
        self.rhythmicDensity = rhythmicDensity
        self.vocalCoverage = vocalCoverage
        self.sectionCount = sectionCount
        self.beatCount = beatCount
        self.analysisVersion = analysisVersion
    }
}

// MARK: - Read-only provider

/// The only thing discovery systems may do with musical intelligence: read a summary by content.
public protocol AEMusicalFeatureProviding: Sendable {
    func summary(forContentDigest digest: String) async -> AEMusicalFeatureSummary?
}

/// An in-memory index keyed by content digest. The host owns the durable cache.
public actor AEIntelligenceSummaryIndex {
    private var summaries: [String: AEMusicalFeatureSummary] = [:]

    public init() {}

    public func register(_ intelligence: AEMusicalIntelligence) {
        guard !intelligence.contentDigest.isEmpty else { return }
        summaries[intelligence.contentDigest] = Self.summary(from: intelligence)
    }

    public func summary(forContentDigest digest: String) -> AEMusicalFeatureSummary? {
        summaries[digest]
    }

    public func removeAll() {
        summaries.removeAll()
    }

    public var count: Int { summaries.count }

    public static func summary(from intelligence: AEMusicalIntelligence) -> AEMusicalFeatureSummary {
        let vocalCoverage: Double?
        if let activity = intelligence.vocalActivity, !activity.mask.isEmpty {
            vocalCoverage = activity.mask.filter { $0 }.count == 0
                ? 0
                : Double(activity.mask.filter { $0 }.count) / Double(activity.mask.count)
        } else {
            vocalCoverage = nil
        }
        return AEMusicalFeatureSummary(
            contentDigest: intelligence.contentDigest,
            bpm: intelligence.tempo?.bpm,
            camelotCode: intelligence.key?.camelot,
            musicalKey: intelligence.key?.displayName,
            integratedLUFS: intelligence.loudness?.integratedLUFS,
            truePeakDBTP: intelligence.loudness?.truePeakDBTP,
            crestFactorDB: intelligence.loudness?.crestFactorDB,
            spectralCentroidHz: intelligence.spectral?.centroidHz,
            spectralFlatness: intelligence.spectral?.flatnessMean,
            harmonicPercussiveRatio: intelligence.spectral?.harmonicPercussiveRatio,
            stereoCorrelation: intelligence.forensics?.stereoCorrelationMean,
            tuningCents: intelligence.tuningCents,
            rhythmicDensity: intelligence.tempo?.rhythmicDensity,
            vocalCoverage: vocalCoverage,
            sectionCount: intelligence.sections.count,
            beatCount: intelligence.beats.count,
            analysisVersion: intelligence.analysisVersion
        )
    }
}

// MARK: - Host-facing adapters

/// RecommendationKit reads a read-only summary; unknown content yields `nil`.
public struct AERecommendationFeatureAdapter: AEMusicalFeatureProviding, Sendable {
    private let index: AEIntelligenceSummaryIndex
    public init(index: AEIntelligenceSummaryIndex) { self.index = index }
    public func summary(forContentDigest digest: String) async -> AEMusicalFeatureSummary? {
        await index.summary(forContentDigest: digest)
    }
}

/// Intelligent Shuffle reads the same summaries; it never triggers analysis from a row body.
public struct AEIntelligentShuffleAdapter: AEMusicalFeatureProviding, Sendable {
    private let index: AEIntelligenceSummaryIndex
    public init(index: AEIntelligenceSummaryIndex) { self.index = index }
    public func summary(forContentDigest digest: String) async -> AEMusicalFeatureSummary? {
        await index.summary(forContentDigest: digest)
    }
}

/// Music Memory reads summaries for listening context, without writing to host stores.
public struct AEMusicMemoryAdapter: AEMusicalFeatureProviding, Sendable {
    private let index: AEIntelligenceSummaryIndex
    public init(index: AEIntelligenceSummaryIndex) { self.index = index }
    public func summary(forContentDigest digest: String) async -> AEMusicalFeatureSummary? {
        await index.summary(forContentDigest: digest)
    }
}

/// A batch read used by queue-building code so each track's digest is looked up once.
public extension AEMusicalFeatureProviding {
    func summaries(forContentDigests digests: [String]) async -> [String: AEMusicalFeatureSummary] {
        var result: [String: AEMusicalFeatureSummary] = [:]
        for digest in Set(digests) {
            if let summary = await summary(forContentDigest: digest) {
                result[digest] = summary
            }
        }
        return result
    }
}
