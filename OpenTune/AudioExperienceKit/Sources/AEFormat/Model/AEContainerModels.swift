import Foundation
import AEFoundation

// MARK: - Streams

/// The semantic role of a stream inside the container.
public enum AEStreamRole: UInt8, Codable, Sendable, Hashable, CaseIterable {
    case master = 0
    case bed = 1
    case stem = 2
    case object = 3
    case residual = 4
    case compatibility = 5

    public var displayName: String {
        switch self {
        case .master: "Master"
        case .bed: "Ambisonic Bed"
        case .stem: "Stem"
        case .object: "Object"
        case .residual: "Mastering Residual"
        case .compatibility: "Compatibility Stream"
        }
    }
}

/// One audio stream declaration.
public struct AEStreamInfo: Codable, Sendable, Hashable, Identifiable {
    public var streamID: UInt16
    public var role: AEStreamRole
    public var name: String
    public var format: AEAudioFormat
    public var preRollFrames: UInt32
    public var frameCount: UInt64

    public var id: UInt16 { streamID }

    public init(
        streamID: UInt16,
        role: AEStreamRole,
        name: String,
        format: AEAudioFormat,
        preRollFrames: UInt32 = 0,
        frameCount: UInt64 = 0
    ) {
        self.streamID = streamID
        self.role = role
        self.name = name
        self.format = format
        self.preRollFrames = preRollFrames
        self.frameCount = frameCount
    }

    public var durationTicks: UInt64 {
        UInt64(max(0, AESuperclock.ticks(frames: Int64(clamping: frameCount), sampleRate: format.sampleRate)))
    }
}

// MARK: - Stems

/// A stem declared in the STEM chunk. Native stems are artist-delivered; estimated stems carry the model version.
public struct AEStemDescriptor: Codable, Sendable, Hashable, Identifiable {
    public var id: UInt16
    public var role: String
    public var name: String
    public var streamID: UInt16
    public var defaultGainDB: Float
    public var pan: Float
    public var azimuthDegrees: Float
    public var elevationDegrees: Float
    public var distanceMeters: Float
    public var isNative: Bool
    public var modelVersion: String?

    public init(
        id: UInt16,
        role: String,
        name: String,
        streamID: UInt16,
        defaultGainDB: Float = 0,
        pan: Float = 0,
        azimuthDegrees: Float = 0,
        elevationDegrees: Float = 0,
        distanceMeters: Float = 1,
        isNative: Bool = true,
        modelVersion: String? = nil
    ) {
        self.id = id
        self.role = role
        self.name = name
        self.streamID = streamID
        self.defaultGainDB = defaultGainDB
        self.pan = pan
        self.azimuthDegrees = azimuthDegrees
        self.elevationDegrees = elevationDegrees
        self.distanceMeters = distanceMeters
        self.isNative = isNative
        self.modelVersion = modelVersion
    }

    public var origin: AEStemOrigin { isNative ? .studioNative : .estimated }
}

// MARK: - Spatial objects

public enum AECoordinateMode: UInt8, Codable, Sendable, Hashable, CaseIterable {
    case listener = 0
    case world = 1
    case screen = 2

    public var displayName: String {
        switch self {
        case .listener: "Listener-Relative"
        case .world: "World-Relative"
        case .screen: "Screen-Relative"
        }
    }
}

/// A dynamically positioned object inside the scene. Coordinates are listener-centered:
/// +X right, +Y up, -Z forward; azimuth 0° front, +90° left, elevation +90° overhead.
public struct AESpatialObjectDescriptor: Codable, Sendable, Hashable, Identifiable {
    public var objectID: UInt16
    public var streamID: UInt16
    public var name: String
    public var priority: UInt8
    public var coordinateMode: AECoordinateMode
    public var azimuthDegrees: Float
    public var elevationDegrees: Float
    public var distanceMeters: Float
    public var gainDB: Float
    public var minimumSpreadDegrees: Float
    public var maximumSpreadDegrees: Float
    public var isEstimated: Bool

    public var id: UInt16 { objectID }

    public init(
        objectID: UInt16,
        streamID: UInt16,
        name: String,
        priority: UInt8 = 128,
        coordinateMode: AECoordinateMode = .listener,
        azimuthDegrees: Float = 0,
        elevationDegrees: Float = 0,
        distanceMeters: Float = 1,
        gainDB: Float = 0,
        minimumSpreadDegrees: Float = 0,
        maximumSpreadDegrees: Float = 30,
        isEstimated: Bool = false
    ) {
        self.objectID = objectID
        self.streamID = streamID
        self.name = name
        self.priority = priority
        self.coordinateMode = coordinateMode
        self.azimuthDegrees = azimuthDegrees
        self.elevationDegrees = elevationDegrees
        self.distanceMeters = distanceMeters
        self.gainDB = gainDB
        self.minimumSpreadDegrees = minimumSpreadDegrees
        self.maximumSpreadDegrees = maximumSpreadDegrees
        self.isEstimated = isEstimated
    }
}

// MARK: - Automation

public enum AEInterpolationCurve: UInt8, Codable, Sendable, Hashable, CaseIterable {
    case step = 0
    case linear = 1
    case cubicHermite = 2
    case slerp = 3
}

/// One automation keyframe. Ticks are absolute superclock ticks.
public struct AEObjectKeyframe: Codable, Sendable, Hashable {
    public var tick: Int64
    public var azimuthDegrees: Float
    public var elevationDegrees: Float
    public var distanceMeters: Float
    public var spreadDegrees: Float
    public var gainDB: Float
    public var curve: AEInterpolationCurve

    public init(
        tick: Int64,
        azimuthDegrees: Float,
        elevationDegrees: Float,
        distanceMeters: Float = 1,
        spreadDegrees: Float = 0,
        gainDB: Float = 0,
        curve: AEInterpolationCurve = .cubicHermite
    ) {
        self.tick = tick
        self.azimuthDegrees = azimuthDegrees
        self.elevationDegrees = elevationDegrees
        self.distanceMeters = distanceMeters
        self.spreadDegrees = spreadDegrees
        self.gainDB = gainDB
        self.curve = curve
    }
}

public struct AEObjectAutomation: Codable, Sendable, Hashable, Identifiable {
    public var objectID: UInt16
    public var keyframes: [AEObjectKeyframe]

    public var id: UInt16 { objectID }

    public init(objectID: UInt16, keyframes: [AEObjectKeyframe]) {
        self.objectID = objectID
        self.keyframes = keyframes
    }
}

// MARK: - Acoustics

/// Room metadata used by the acoustic renderer and for honest provenance of a BRIR.
public struct AEAcousticEnvironment: Codable, Sendable, Hashable {
    public var preset: String
    public var widthMeters: Double
    public var depthMeters: Double
    public var heightMeters: Double
    /// RT60 per octave band, 125 Hz ... 16 kHz (8 values).
    public var rt60OctaveBands: [Float]
    /// Absorption coefficient per octave band, 0...1 (8 values).
    public var absorptionOctaveBands: [Float]
    public var preDelayMilliseconds: Float
    public var brirReference: String?

    public init(
        preset: String,
        widthMeters: Double = 14,
        depthMeters: Double = 20,
        heightMeters: Double = 6,
        rt60OctaveBands: [Float] = Array(repeating: 1.2, count: 8),
        absorptionOctaveBands: [Float] = Array(repeating: 0.25, count: 8),
        preDelayMilliseconds: Float = 20,
        brirReference: String? = nil
    ) {
        self.preset = preset
        self.widthMeters = widthMeters
        self.depthMeters = depthMeters
        self.heightMeters = heightMeters
        self.rt60OctaveBands = rt60OctaveBands
        self.absorptionOctaveBands = absorptionOctaveBands
        self.preDelayMilliseconds = preDelayMilliseconds
        self.brirReference = brirReference
    }
}

// MARK: - Loudness

/// Measured BS.1770-5 / EBU R128 values. Absent fields mean "not measured", never zero-as-unknown.
public struct AELoudnessDescriptor: Codable, Sendable, Hashable {
    public var integratedLUFS: Float?
    public var loudnessRangeLU: Float?
    public var truePeakDBTP: Float?
    public var samplePeakDBFS: Float?
    public var channelTruePeaksDBTP: [Float]
    public var shortTermEnvelope: [Float]

    public init(
        integratedLUFS: Float? = nil,
        loudnessRangeLU: Float? = nil,
        truePeakDBTP: Float? = nil,
        samplePeakDBFS: Float? = nil,
        channelTruePeaksDBTP: [Float] = [],
        shortTermEnvelope: [Float] = []
    ) {
        self.integratedLUFS = integratedLUFS
        self.loudnessRangeLU = loudnessRangeLU
        self.truePeakDBTP = truePeakDBTP
        self.samplePeakDBFS = samplePeakDBFS
        self.channelTruePeaksDBTP = channelTruePeaksDBTP
        self.shortTermEnvelope = shortTermEnvelope
    }
}

// MARK: - Analysis

/// A structural section. Labels are only written when the confidence gate was passed.
public struct AEAnalysisSection: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var label: String
    public var startTicks: Int64
    public var endTicks: Int64
    public var confidence: Double

    public init(id: String = UUID().uuidString, label: String, startTicks: Int64, endTicks: Int64, confidence: Double) {
        self.id = id
        self.label = label
        self.startTicks = startTicks
        self.endTicks = endTicks
        self.confidence = confidence
    }
}

/// Automatically generated DJ cue points in superclock ticks.
public struct AEDJCuePoints: Codable, Sendable, Hashable {
    public var mixInTick: Int64?
    public var mixOutTick: Int64?
    public var vocalEnterTick: Int64?
    public var vocalExitTick: Int64?
    public var dropTick: Int64?
    public var loopStartTick: Int64?
    public var loopEndTick: Int64?

    public init(
        mixInTick: Int64? = nil,
        mixOutTick: Int64? = nil,
        vocalEnterTick: Int64? = nil,
        vocalExitTick: Int64? = nil,
        dropTick: Int64? = nil,
        loopStartTick: Int64? = nil,
        loopEndTick: Int64? = nil
    ) {
        self.mixInTick = mixInTick
        self.mixOutTick = mixOutTick
        self.vocalEnterTick = vocalEnterTick
        self.vocalExitTick = vocalExitTick
        self.dropTick = dropTick
        self.loopStartTick = loopStartTick
        self.loopEndTick = loopEndTick
    }
}

/// The cached MIR payload stored in the ANLY chunk.
public struct AEAnalysisPayload: Codable, Sendable, Hashable {
    public var analysisVersion: String
    public var integratedLUFS: Double?
    public var loudnessRangeLU: Double?
    public var truePeakDBTP: Double?
    public var crestFactorDB: Double?
    public var bpm: Double?
    public var beatConfidence: Double?
    public var musicalKey: String?
    public var camelotCode: String?
    public var tuningCents: Double?
    public var stereoCorrelation: Double?
    public var beats: [Int64]
    public var downbeats: [Int64]
    public var sections: [AEAnalysisSection]
    public var cuePoints: AEDJCuePoints
    public var chromaMean: [Float]
    public var mfccMean: [Float]
    public var fingerprint: [UInt8]

    public init(
        analysisVersion: String = AEVersionInfo.analysisVersion,
        integratedLUFS: Double? = nil,
        loudnessRangeLU: Double? = nil,
        truePeakDBTP: Double? = nil,
        crestFactorDB: Double? = nil,
        bpm: Double? = nil,
        beatConfidence: Double? = nil,
        musicalKey: String? = nil,
        camelotCode: String? = nil,
        tuningCents: Double? = nil,
        stereoCorrelation: Double? = nil,
        beats: [Int64] = [],
        downbeats: [Int64] = [],
        sections: [AEAnalysisSection] = [],
        cuePoints: AEDJCuePoints = AEDJCuePoints(),
        chromaMean: [Float] = [],
        mfccMean: [Float] = [],
        fingerprint: [UInt8] = []
    ) {
        self.analysisVersion = analysisVersion
        self.integratedLUFS = integratedLUFS
        self.loudnessRangeLU = loudnessRangeLU
        self.truePeakDBTP = truePeakDBTP
        self.crestFactorDB = crestFactorDB
        self.bpm = bpm
        self.beatConfidence = beatConfidence
        self.musicalKey = musicalKey
        self.camelotCode = camelotCode
        self.tuningCents = tuningCents
        self.stereoCorrelation = stereoCorrelation
        self.beats = beats
        self.downbeats = downbeats
        self.sections = sections
        self.cuePoints = cuePoints
        self.chromaMean = chromaMean
        self.mfccMean = mfccMean
        self.fingerprint = fingerprint
    }

    /// Converts to the shared metrics type. Only measured values survive.
    public var metrics: AEAnalysisMetrics {
        AEAnalysisMetrics(
            integratedLUFS: integratedLUFS,
            loudnessRangeLU: loudnessRangeLU,
            truePeakDBTP: truePeakDBTP,
            crestFactorDB: crestFactorDB,
            bpm: bpm,
            beatConfidence: beatConfidence,
            musicalKey: musicalKey,
            camelotCode: camelotCode,
            tuningCents: tuningCents,
            stereoCorrelation: stereoCorrelation,
            analysisVersion: analysisVersion
        )
    }
}

// MARK: - Transition cues

/// Transition Studio metadata embedded with the recording.
public struct AETransitionCueDescriptor: Codable, Sendable, Hashable {
    public var mixInTick: Int64?
    public var mixOutTick: Int64?
    public var vocalMaskIntervals: [Int64]
    public var loopableBars: Int
    public var isGaplessBoundary: Bool
    public var energyCurve: [Float]

    public init(
        mixInTick: Int64? = nil,
        mixOutTick: Int64? = nil,
        vocalMaskIntervals: [Int64] = [],
        loopableBars: Int = 0,
        isGaplessBoundary: Bool = false,
        energyCurve: [Float] = []
    ) {
        self.mixInTick = mixInTick
        self.mixOutTick = mixOutTick
        self.vocalMaskIntervals = vocalMaskIntervals
        self.loopableBars = loopableBars
        self.isGaplessBoundary = isGaplessBoundary
        self.energyCurve = energyCurve
    }
}

// MARK: - Artwork and metadata

public struct AEArtworkDescriptor: Codable, Sendable, Hashable {
    public var mimeType: String
    public var pixelWidth: UInt32
    public var pixelHeight: UInt32
    public var data: Data

    public init(mimeType: String, pixelWidth: UInt32, pixelHeight: UInt32, data: Data) {
        self.mimeType = mimeType
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.data = data
    }
}

/// A typed extensible metadata value.
public enum AEMetadataValue: Codable, Sendable, Hashable {
    case string(String)
    case integer(Int64)
    case number(Double)
    case data(Data)
}

// MARK: - Audio packets

/// One encoded packet belonging to a stream.
public struct AEAudioPacket: Codable, Sendable, Hashable {
    public var streamID: UInt16
    public var sampleStart: UInt64
    public var frameCount: UInt32
    public var data: Data

    public init(streamID: UInt16, sampleStart: UInt64, frameCount: UInt32, data: Data) {
        self.streamID = streamID
        self.sampleStart = sampleStart
        self.frameCount = frameCount
        self.data = data
    }
}

/// A seek entry: a superclock time, its sample position and the byte offset of the nearest packet.
public struct AESeekEntry: Codable, Sendable, Hashable {
    public var tick: Int64
    public var sampleFrame: UInt64
    public var byteOffset: UInt64
    public var streamID: UInt16

    public init(tick: Int64, sampleFrame: UInt64, byteOffset: UInt64, streamID: UInt16) {
        self.tick = tick
        self.sampleFrame = sampleFrame
        self.byteOffset = byteOffset
        self.streamID = streamID
    }
}

// MARK: - Decoded contents

/// Everything a reader extracted from one container.
public struct AEContainerContents: Sendable, Hashable {
    public var header: AESuperblockHeader
    public var provenance: AESourceProvenance?
    public var streams: [AEStreamInfo]
    public var stems: [AEStemDescriptor]
    public var objects: [AESpatialObjectDescriptor]
    public var automation: [AEObjectAutomation]
    public var acoustic: AEAcousticEnvironment?
    public var loudness: AELoudnessDescriptor?
    public var analysis: AEAnalysisPayload?
    public var transition: AETransitionCueDescriptor?
    public var lyrics: [AETimedLyricLine]
    public var translations: [String: [AETimedLyricLine]]
    public var artwork: AEArtworkDescriptor?
    public var metadata: [String: AEMetadataValue]
    public var packets: [AEAudioPacket]
    public var chunkIndex: [AEChunkIndexEntry]
    public var seekTable: [AESeekEntry]
    public var hasFooter: Bool
    public var merkleRoot: [UInt8]?
    public var merkleVerified: Bool
    public var unknownChunks: [String]

    public init(
        header: AESuperblockHeader,
        provenance: AESourceProvenance? = nil,
        streams: [AEStreamInfo] = [],
        stems: [AEStemDescriptor] = [],
        objects: [AESpatialObjectDescriptor] = [],
        automation: [AEObjectAutomation] = [],
        acoustic: AEAcousticEnvironment? = nil,
        loudness: AELoudnessDescriptor? = nil,
        analysis: AEAnalysisPayload? = nil,
        transition: AETransitionCueDescriptor? = nil,
        lyrics: [AETimedLyricLine] = [],
        translations: [String: [AETimedLyricLine]] = [:],
        artwork: AEArtworkDescriptor? = nil,
        metadata: [String: AEMetadataValue] = [:],
        packets: [AEAudioPacket] = [],
        chunkIndex: [AEChunkIndexEntry] = [],
        seekTable: [AESeekEntry] = [],
        hasFooter: Bool = false,
        merkleRoot: [UInt8]? = nil,
        merkleVerified: Bool = false,
        unknownChunks: [String] = []
    ) {
        self.header = header
        self.provenance = provenance
        self.streams = streams
        self.stems = stems
        self.objects = objects
        self.automation = automation
        self.acoustic = acoustic
        self.loudness = loudness
        self.analysis = analysis
        self.transition = transition
        self.lyrics = lyrics
        self.translations = translations
        self.artwork = artwork
        self.metadata = metadata
        self.packets = packets
        self.chunkIndex = chunkIndex
        self.seekTable = seekTable
        self.hasFooter = hasFooter
        self.merkleRoot = merkleRoot
        self.merkleVerified = merkleVerified
        self.unknownChunks = unknownChunks
    }

    public func packets(forStream streamID: UInt16) -> [AEAudioPacket] {
        packets.filter { $0.streamID == streamID }
    }

    public func stream(withID streamID: UInt16) -> AEStreamInfo? {
        streams.first { $0.streamID == streamID }
    }

    public var totalDurationTicks: UInt64 { header.totalDurationTicks }

    /// Frame count of the stream with the most samples.
    public var maximumFrameCount: UInt64 {
        streams.map(\.frameCount).max() ?? 0
    }

    public var isEverLossy: Bool { provenance?.isLossyOrigin ?? header.provenanceSummary.contains(.lossyOrigin) }
}
