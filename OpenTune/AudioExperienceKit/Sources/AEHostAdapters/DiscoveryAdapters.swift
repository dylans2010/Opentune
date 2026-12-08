import Foundation
import AEFoundation
import AEIntelligence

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

public protocol AEMusicalFeatureProviding: Sendable {
    func summary(forContentDigest digest: String) async -> AEMusicalFeatureSummary?
}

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

public struct AERecommendationFeatureAdapter: AEMusicalFeatureProviding, Sendable {
    private let index: AEIntelligenceSummaryIndex
    public init(index: AEIntelligenceSummaryIndex) { self.index = index }
    public func summary(forContentDigest digest: String) async -> AEMusicalFeatureSummary? {
        await index.summary(forContentDigest: digest)
    }
}

public struct AEIntelligentShuffleAdapter: AEMusicalFeatureProviding, Sendable {
    private let index: AEIntelligenceSummaryIndex
    public init(index: AEIntelligenceSummaryIndex) { self.index = index }
    public func summary(forContentDigest digest: String) async -> AEMusicalFeatureSummary? {
        await index.summary(forContentDigest: digest)
    }
}

public struct AEMusicMemoryAdapter: AEMusicalFeatureProviding, Sendable {
    private let index: AEIntelligenceSummaryIndex
    public init(index: AEIntelligenceSummaryIndex) { self.index = index }
    public func summary(forContentDigest digest: String) async -> AEMusicalFeatureSummary? {
        await index.summary(forContentDigest: digest)
    }
}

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
