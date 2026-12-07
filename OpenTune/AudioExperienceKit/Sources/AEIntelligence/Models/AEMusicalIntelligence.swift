import Foundation
import AEFoundation

// MARK: - Top-level record

/// The complete, versioned musical-intelligence record for one recording.
///
/// Every optional field stays `nil` when the corresponding measurement could not run or did not
/// reach its confidence threshold. No field is ever filled with a guessed constant.
public struct AEMusicalIntelligence: Codable, Sendable, Hashable {
    public var analysisVersion: String
    public var contentDigest: String
    public var durationSeconds: Double
    public var tempo: AETempoEstimate?
    public var beats: [Double]
    public var downbeats: [Double]
    public var timeSignature: AETimeSignature?
    public var key: AEKeyEstimate?
    public var tuningCents: Double?
    public var chords: [AEChordEstimate]
    public var loudness: AELoudnessMetrics?
    public var spectral: AESpectralSummary?
    public var forensics: AEForensics?
    public var sections: [AESection]
    public var cuePoints: [AEDJCuePoint]
    public var vocalActivity: AEVocalActivityMap?
    public var waveform: AEWaveformPyramid?
    public var fingerprint: AEFingerprint?
    public var analyzedAt: Date
    public var analysisDurationSeconds: Double

    public init(
        analysisVersion: String = AEVersionInfo.analysisVersion,
        contentDigest: String,
        durationSeconds: Double,
        tempo: AETempoEstimate? = nil,
        beats: [Double] = [],
        downbeats: [Double] = [],
        timeSignature: AETimeSignature? = nil,
        key: AEKeyEstimate? = nil,
        tuningCents: Double? = nil,
        chords: [AEChordEstimate] = [],
        loudness: AELoudnessMetrics? = nil,
        spectral: AESpectralSummary? = nil,
        forensics: AEForensics? = nil,
        sections: [AESection] = [],
        cuePoints: [AEDJCuePoint] = [],
        vocalActivity: AEVocalActivityMap? = nil,
        waveform: AEWaveformPyramid? = nil,
        fingerprint: AEFingerprint? = nil,
        analyzedAt: Date = Date(),
        analysisDurationSeconds: Double = 0
    ) {
        self.analysisVersion = analysisVersion
        self.contentDigest = contentDigest
        self.durationSeconds = durationSeconds
        self.tempo = tempo
        self.beats = beats
        self.downbeats = downbeats
        self.timeSignature = timeSignature
        self.key = key
        self.tuningCents = tuningCents
        self.chords = chords
        self.loudness = loudness
        self.spectral = spectral
        self.forensics = forensics
        self.sections = sections
        self.cuePoints = cuePoints
        self.vocalActivity = vocalActivity
        self.waveform = waveform
        self.fingerprint = fingerprint
        self.analyzedAt = analyzedAt
        self.analysisDurationSeconds = analysisDurationSeconds
    }

    /// Compact summary used by the host UI and optimization engine.
    public var metrics: AEAnalysisMetrics {
        AEAnalysisMetrics(
            integratedLUFS: loudness?.integratedLUFS,
            loudnessRangeLU: loudness?.loudnessRangeLU,
            truePeakDBTP: loudness?.truePeakDBTP,
            samplePeakDBFS: loudness?.samplePeakDBFS,
            crestFactorDB: loudness?.crestFactorDB,
            bpm: tempo?.bpm,
            beatConfidence: tempo?.confidence,
            musicalKey: key.map { "\($0.tonic) \($0.mode.displayName)" },
            camelotCode: key?.camelot,
            tuningCents: tuningCents,
            stereoCorrelation: forensics?.stereoCorrelationMean,
            dynamicRangeDB: loudness?.loudnessRangeLU,
            analyzedAt: analyzedAt,
            analysisVersion: analysisVersion
        )
    }
}

// MARK: - Tempo

public struct AETempoEstimate: Codable, Sendable, Hashable {
    public var bpm: Double
    public var confidence: Double
    public var beatConfidence: Double
    public var swingRatio: Double
    public var rhythmicDensity: Double
    public var tempoMap: [AETempoSample]

    public init(
        bpm: Double,
        confidence: Double,
        beatConfidence: Double,
        swingRatio: Double,
        rhythmicDensity: Double,
        tempoMap: [AETempoSample] = []
    ) {
        self.bpm = bpm
        self.confidence = confidence
        self.beatConfidence = beatConfidence
        self.swingRatio = swingRatio
        self.rhythmicDensity = rhythmicDensity
        self.tempoMap = tempoMap
    }
}

public struct AETempoSample: Codable, Sendable, Hashable {
    public var timeSeconds: Double
    public var bpm: Double
    public var confidence: Double

    public init(timeSeconds: Double, bpm: Double, confidence: Double) {
        self.timeSeconds = timeSeconds
        self.bpm = bpm
        self.confidence = confidence
    }
}

// MARK: - Key and chords

public struct AEKeyEstimate: Codable, Sendable, Hashable {
    public enum Mode: String, Codable, Sendable, Hashable {
        case major
        case minor

        public var displayName: String { rawValue.capitalized }
    }

    public var tonic: String
    public var pitchClass: Int
    public var mode: Mode
    public var confidence: Double
    public var camelot: String
    public var openKey: String

    public init(tonic: String, pitchClass: Int, mode: Mode, confidence: Double, camelot: String, openKey: String) {
        self.tonic = tonic
        self.pitchClass = pitchClass
        self.mode = mode
        self.confidence = confidence
        self.camelot = camelot
        self.openKey = openKey
    }

    public var displayName: String { "\(tonic) \(mode.displayName)" }
}

public struct AEChordEstimate: Codable, Sendable, Hashable {
    public enum Quality: String, Codable, Sendable, Hashable, CaseIterable {
        case major
        case minor
        case dominant7
        case minor7
        case major7
        case diminished
        case suspended2
        case suspended4

        public var displayName: String {
            switch self {
            case .major: ""
            case .minor: "m"
            case .dominant7: "7"
            case .minor7: "m7"
            case .major7: "maj7"
            case .diminished: "dim"
            case .suspended2: "sus2"
            case .suspended4: "sus4"
            }
        }
    }

    public var startSeconds: Double
    public var durationSeconds: Double
    public var rootPitchClass: Int
    public var rootName: String
    public var quality: Quality
    public var confidence: Double

    public init(
        startSeconds: Double,
        durationSeconds: Double,
        rootPitchClass: Int,
        rootName: String,
        quality: Quality,
        confidence: Double
    ) {
        self.startSeconds = startSeconds
        self.durationSeconds = durationSeconds
        self.rootPitchClass = rootPitchClass
        self.rootName = rootName
        self.quality = quality
        self.confidence = confidence
    }

    public var symbol: String { "\(rootName)\(quality.displayName)" }
}

// MARK: - Loudness

public struct AELoudnessMetrics: Codable, Sendable, Hashable {
    public var integratedLUFS: Double
    public var loudnessRangeLU: Double
    public var shortTermMaxLUFS: Double
    public var momentaryMaxLUFS: Double
    public var samplePeakDBFS: Double
    public var truePeakDBTP: Double
    public var crestFactorDB: Double
    public var peakToLoudnessRatioDB: Double
    public var rmsDBFS: Double
    public var shortTermEnvelope: [Double]

    public init(
        integratedLUFS: Double,
        loudnessRangeLU: Double,
        shortTermMaxLUFS: Double,
        momentaryMaxLUFS: Double,
        samplePeakDBFS: Double,
        truePeakDBTP: Double,
        crestFactorDB: Double,
        peakToLoudnessRatioDB: Double,
        rmsDBFS: Double,
        shortTermEnvelope: [Double] = []
    ) {
        self.integratedLUFS = integratedLUFS
        self.loudnessRangeLU = loudnessRangeLU
        self.shortTermMaxLUFS = shortTermMaxLUFS
        self.momentaryMaxLUFS = momentaryMaxLUFS
        self.samplePeakDBFS = samplePeakDBFS
        self.truePeakDBTP = truePeakDBTP
        self.crestFactorDB = crestFactorDB
        self.peakToLoudnessRatioDB = peakToLoudnessRatioDB
        self.rmsDBFS = rmsDBFS
        self.shortTermEnvelope = shortTermEnvelope
    }
}

// MARK: - Spectral summary

public struct AESpectralSummary: Codable, Sendable, Hashable {
    public var centroidHz: Double
    public var bandwidthHz: Double
    public var rolloff85Hz: Double
    public var rolloff95Hz: Double
    public var fluxMean: Double
    public var flatnessMean: Double
    public var contrast7: [Double]
    public var harmonicPercussiveRatio: Double
    public var mfccMean: [Double]

    public init(
        centroidHz: Double,
        bandwidthHz: Double,
        rolloff85Hz: Double,
        rolloff95Hz: Double,
        fluxMean: Double,
        flatnessMean: Double,
        contrast7: [Double],
        harmonicPercussiveRatio: Double,
        mfccMean: [Double]
    ) {
        self.centroidHz = centroidHz
        self.bandwidthHz = bandwidthHz
        self.rolloff85Hz = rolloff85Hz
        self.rolloff95Hz = rolloff95Hz
        self.fluxMean = fluxMean
        self.flatnessMean = flatnessMean
        self.contrast7 = contrast7
        self.harmonicPercussiveRatio = harmonicPercussiveRatio
        self.mfccMean = mfccMean
    }
}

// MARK: - Forensics

public struct AEForensics: Codable, Sendable, Hashable {
    public var clippingRunCount: Int
    public var clippingSampleCount: Int
    public var interSamplePeakDensity: Double
    public var dcOffset: Double
    public var stereoCorrelationMean: Double?
    public var correlationHistogram: [Int]
    /// A spectral *heuristic* only. It never accuses a file of being lossy.
    public var lossyShelfHeuristic: AELossyShelfHeuristic?

    public init(
        clippingRunCount: Int,
        clippingSampleCount: Int,
        interSamplePeakDensity: Double,
        dcOffset: Double,
        stereoCorrelationMean: Double? = nil,
        correlationHistogram: [Int] = [],
        lossyShelfHeuristic: AELossyShelfHeuristic? = nil
    ) {
        self.clippingRunCount = clippingRunCount
        self.clippingSampleCount = clippingSampleCount
        self.interSamplePeakDensity = interSamplePeakDensity
        self.dcOffset = dcOffset
        self.stereoCorrelationMean = stereoCorrelationMean
        self.correlationHistogram = correlationHistogram
        self.lossyShelfHeuristic = lossyShelfHeuristic
    }
}

public struct AELossyShelfHeuristic: Codable, Sendable, Hashable {
    public var cutoffHz: Double
    public var confidence: Double
    public var note: String

    public init(cutoffHz: Double, confidence: Double, note: String) {
        self.cutoffHz = cutoffHz
        self.confidence = confidence
        self.note = note
    }
}

// MARK: - Structure

public struct AESection: Codable, Sendable, Hashable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var startSeconds: Double
    public var endSeconds: Double
    public var label: String
    public var confidence: Double
    public var energy: Double

    public init(index: Int, startSeconds: Double, endSeconds: Double, label: String, confidence: Double, energy: Double) {
        self.index = index
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
        self.label = label
        self.confidence = confidence
        self.energy = energy
    }

    public var durationSeconds: Double { max(0, endSeconds - startSeconds) }
}

public struct AEDJCuePoint: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable, Hashable {
        case mixIn
        case mixOut
        case vocalEnter
        case vocalExit
        case peakDrop
        case loopPhrase
    }

    public var id: String { "\(kind.rawValue)-\(timeSeconds)" }
    public var kind: Kind
    public var timeSeconds: Double
    public var bar: Int?
    public var loopBars: Int?
    public var confidence: Double

    public init(kind: Kind, timeSeconds: Double, bar: Int? = nil, loopBars: Int? = nil, confidence: Double) {
        self.kind = kind
        self.timeSeconds = timeSeconds
        self.bar = bar
        self.loopBars = loopBars
        self.confidence = confidence
    }
}

public struct AEVocalActivityMap: Codable, Sendable, Hashable {
    /// Frames per second of the mask grid.
    public var frameRate: Double
    /// `true` means estimated vocal presence in that frame.
    public var mask: [Bool]
    /// Average energy in the vocal band across the track, in dBFS.
    public var vocalBandEnergyDB: Double
    public var confidence: Double
    public var note: String

    public init(frameRate: Double, mask: [Bool], vocalBandEnergyDB: Double, confidence: Double, note: String) {
        self.frameRate = frameRate
        self.mask = mask
        self.vocalBandEnergyDB = vocalBandEnergyDB
        self.confidence = confidence
        self.note = note
    }

    public func isVocal(atSeconds seconds: Double) -> Bool {
        guard frameRate > 0, !mask.isEmpty else { return false }
        let index = Int(seconds * frameRate)
        return mask.indices.contains(index) ? mask[index] : false
    }
}

// MARK: - Waveform

public struct AEWaveformBand: Codable, Sendable, Hashable {
    public var minimum: Float
    public var maximum: Float
    public var lowEnergy: Float
    public var midEnergy: Float
    public var highEnergy: Float

    public init(minimum: Float, maximum: Float, lowEnergy: Float, midEnergy: Float, highEnergy: Float) {
        self.minimum = minimum
        self.maximum = maximum
        self.lowEnergy = lowEnergy
        self.midEnergy = midEnergy
        self.highEnergy = highEnergy
    }
}

public struct AEWaveformLevel: Codable, Sendable, Hashable {
    public var samplesPerBin: Int
    public var bins: [AEWaveformBand]

    public init(samplesPerBin: Int, bins: [AEWaveformBand]) {
        self.samplesPerBin = samplesPerBin
        self.bins = bins
    }
}

public struct AEWaveformPyramid: Codable, Sendable, Hashable {
    public var levels: [AEWaveformLevel]
    public var sampleRate: Double
    public var frameCount: Int

    public init(levels: [AEWaveformLevel], sampleRate: Double, frameCount: Int) {
        self.levels = levels
        self.sampleRate = sampleRate
        self.frameCount = frameCount
    }

    public func level(samplesPerBin: Int) -> AEWaveformLevel? {
        levels.first { $0.samplesPerBin == samplesPerBin } ?? levels.min { abs($0.samplesPerBin - samplesPerBin) < abs($1.samplesPerBin - samplesPerBin) }
    }
}

// MARK: - Fingerprint

/// A local-only spectral fingerprint. It identifies content; it is not a cryptographic signature.
public struct AEFingerprint: Codable, Sendable, Hashable {
    public var hashes: [UInt64]
    public var digest: String
    public var peakCount: Int
    public var algorithm: String

    public init(hashes: [UInt64], digest: String, peakCount: Int, algorithm: String = "ae-constellation-1") {
        self.hashes = hashes
        self.digest = digest
        self.peakCount = peakCount
        self.algorithm = algorithm
    }

    public var isEmpty: Bool { hashes.isEmpty }

    /// Jaccard similarity of the quantized hash sets, 0...1.
    public func similarity(to other: AEFingerprint) -> Double {
        guard !hashes.isEmpty || !other.hashes.isEmpty else { return 1 }
        let a = Set(hashes)
        let b = Set(other.hashes)
        let union = a.union(b).count
        guard union > 0 else { return 1 }
        return Double(a.intersection(b).count) / Double(union)
    }

    /// Conservative identity check that tolerates small gain/resample changes.
    public func isLikelySameContent(as other: AEFingerprint, threshold: Double = 0.6) -> Bool {
        similarity(to: other) >= threshold
    }
}
