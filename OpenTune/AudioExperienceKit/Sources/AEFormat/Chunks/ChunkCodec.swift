import Foundation
import AEFoundation

// MARK: - Chunk payload codecs

/// Binary encoders and decoders for every AEBF v1 payload type.
///
/// All payloads are compact little-endian binary; JSON is never used inside a container. Every
/// count is validated against the remaining payload length before any allocation so a crafted file
/// cannot force a huge allocation.
public enum AEChunkCodec {

    // MARK: Provenance

    public static func encodeProvenance(_ provenance: AESourceProvenance) throws(AEError) -> Data {
        var writer = AEBinaryWriter(capacity: 256)
        try AEChunkIO.string(&writer, provenance.sourceContainer)
        try AEChunkIO.string(&writer, provenance.sourceCodec)
        writer.writeUInt32(provenance.bitrateKbps.map { UInt32(max(0, min($0, Int(UInt32.max) - 1))) } ?? UInt32.max)
        writer.writeFloat64(provenance.sampleRate)
        writer.writeUInt8(UInt8(clamping: provenance.bitDepth))
        writer.writeUInt8(UInt8(clamping: provenance.channelCount))
        var flags: UInt8 = 0
        if provenance.isLossyOrigin { flags |= 1 << 0 }
        if provenance.isNativeContainer { flags |= 1 << 1 }
        if provenance.stemsAreEstimated { flags |= 1 << 2 }
        if provenance.objectsAreEstimated { flags |= 1 << 3 }
        if provenance.reencoded { flags |= 1 << 4 }
        writer.writeUInt8(flags)
        try AEChunkIO.string(&writer, provenance.encodedBy ?? "")
        try AEChunkIO.string(&writer, provenance.channelLayout ?? "")
        let digest = AEHex.decode(provenance.sourceDigest) ?? []
        guard digest.count <= 64 else { throw .limit("Source digest exceeds 64 bytes.") }
        writer.writeUInt8(UInt8(digest.count))
        writer.write(digest)
        guard provenance.notes.count <= 256 else { throw .limit("Too many provenance notes.") }
        writer.writeUInt16(UInt16(provenance.notes.count))
        for note in provenance.notes { try AEChunkIO.string(&writer, note) }
        return writer.data
    }

    public static func decodeProvenance(_ data: Data) throws(AEError) -> AESourceProvenance {
        var reader = try AEBinaryReader(data: data)
        let container = try AEChunkIO.readString(&reader)
        let codec = try AEChunkIO.readString(&reader)
        let rawBitrate = try reader.readUInt32()
        let sampleRate = try reader.readFloat64()
        let bitDepth = Int(try reader.readUInt8())
        let channelCount = Int(try reader.readUInt8())
        let flags = try reader.readUInt8()
        let encodedBy = try AEChunkIO.readString(&reader)
        let layout = try AEChunkIO.readString(&reader)
        let digestLength = Int(try reader.readUInt8())
        guard digestLength <= 64 else { throw .malformed("Digest length \(digestLength) exceeds 64.") }
        let digest = try reader.readBytes(digestLength)
        let noteCount = Int(try reader.readUInt16())
        guard noteCount <= 256 else { throw .limit("Too many provenance notes.") }
        var notes: [String] = []
        notes.reserveCapacity(noteCount)
        for _ in 0..<noteCount { notes.append(try AEChunkIO.readString(&reader)) }
        return AESourceProvenance(
            sourceContainer: container,
            sourceCodec: codec,
            bitrateKbps: rawBitrate == UInt32.max ? nil : Int(rawBitrate),
            sampleRate: sampleRate,
            bitDepth: bitDepth,
            channelCount: channelCount,
            channelLayout: layout.isEmpty ? nil : layout,
            encodedBy: encodedBy.isEmpty ? nil : encodedBy,
            sourceDigest: AEHex.encode(digest),
            isLossyOrigin: flags & (1 << 0) != 0,
            isNativeContainer: flags & (1 << 1) != 0,
            stemsAreEstimated: flags & (1 << 2) != 0,
            objectsAreEstimated: flags & (1 << 3) != 0,
            reencoded: flags & (1 << 4) != 0,
            notes: notes
        )
    }

    // MARK: Streams

    public static func encodeStreams(_ streams: [AEStreamInfo]) throws(AEError) -> Data {
        guard streams.count <= AELimits.maximumStreamCount else {
            throw .limit("Stream count \(streams.count) exceeds \(AELimits.maximumStreamCount).")
        }
        var writer = AEBinaryWriter(capacity: 64 + streams.count * 48)
        writer.writeUInt16(UInt16(streams.count))
        for stream in streams {
            try stream.format.validated()
            writer.writeUInt16(stream.streamID)
            writer.writeUInt8(stream.role.rawValue)
            try AEChunkIO.string(&writer, stream.format.codec)
            writer.writeFloat64(stream.format.sampleRate)
            writer.writeUInt8(UInt8(clamping: stream.format.sampleFormat.bitDepth))
            writer.writeUInt16(stream.format.channelLayout.registryCode)
            writer.writeUInt32(stream.preRollFrames)
            writer.writeUInt64(stream.frameCount)
            try AEChunkIO.string(&writer, stream.name)
        }
        return writer.data
    }

    public static func decodeStreams(_ data: Data) throws(AEError) -> [AEStreamInfo] {
        var reader = try AEBinaryReader(data: data)
        let count = Int(try reader.readUInt16())
        guard count <= AELimits.maximumStreamCount else { throw .limit("Too many streams: \(count).") }
        var streams: [AEStreamInfo] = []
        streams.reserveCapacity(count)
        for _ in 0..<count {
            let streamID = try reader.readUInt16()
            let rawRole = try reader.readUInt8()
            guard let role = AEStreamRole(rawValue: rawRole) else {
                throw .malformed("Unknown stream role \(rawRole).")
            }
            let codec = try AEChunkIO.readString(&reader)
            let sampleRate = try reader.readFloat64()
            let bitDepth = Int(try reader.readUInt8())
            let layoutCode = try reader.readUInt16()
            let preRoll = try reader.readUInt32()
            let frameCount = try reader.readUInt64()
            let name = try AEChunkIO.readString(&reader)

            let sampleFormat: AESampleFormat = switch bitDepth {
            case 16: .int16
            case 24: .int24
            case 32: .int32
            default: throw .malformed("Unsupported stream bit depth \(bitDepth).")
            }
            let channelCount = AEChannelLayout(registryCode: layoutCode, channelCount: 0)?.channelCount ?? 0
            guard let layout = AEChannelLayout(registryCode: layoutCode, channelCount: max(1, channelCount)) else {
                throw .malformed("Unknown channel layout code \(layoutCode).")
            }
            let format = AEAudioFormat(sampleRate: sampleRate, sampleFormat: sampleFormat, channelLayout: layout, codec: codec)
            guard format.isValid else { throw .malformed("Invalid stream format for stream \(streamID).") }
            streams.append(AEStreamInfo(
                streamID: streamID,
                role: role,
                name: name,
                format: format,
                preRollFrames: preRoll,
                frameCount: frameCount
            ))
        }
        return streams
    }

    // MARK: Stems

    public static func encodeStems(_ stems: [AEStemDescriptor]) throws(AEError) -> Data {
        guard stems.count <= AELimits.maximumStemCount else {
            throw .limit("Stem count \(stems.count) exceeds \(AELimits.maximumStemCount).")
        }
        var writer = AEBinaryWriter(capacity: 32 + stems.count * 64)
        writer.writeUInt16(UInt16(stems.count))
        for stem in stems {
            writer.writeUInt16(stem.id)
            try AEChunkIO.string(&writer, stem.role)
            try AEChunkIO.string(&writer, stem.name)
            writer.writeUInt16(stem.streamID)
            writer.writeFloat32(stem.defaultGainDB)
            writer.writeFloat32(stem.pan)
            writer.writeFloat32(stem.azimuthDegrees)
            writer.writeFloat32(stem.elevationDegrees)
            writer.writeFloat32(stem.distanceMeters)
            writer.writeUInt8(stem.isNative ? 1 : 0)
            try AEChunkIO.string(&writer, stem.modelVersion ?? "")
        }
        return writer.data
    }

    public static func decodeStems(_ data: Data) throws(AEError) -> [AEStemDescriptor] {
        var reader = try AEBinaryReader(data: data)
        let count = Int(try reader.readUInt16())
        guard count <= AELimits.maximumStemCount else { throw .limit("Too many stems: \(count).") }
        var stems: [AEStemDescriptor] = []
        stems.reserveCapacity(count)
        for _ in 0..<count {
            let id = try reader.readUInt16()
            let role = try AEChunkIO.readString(&reader)
            let name = try AEChunkIO.readString(&reader)
            let streamID = try reader.readUInt16()
            let gain = try reader.readFloat32()
            let pan = try reader.readFloat32()
            let azimuth = try reader.readFloat32()
            let elevation = try reader.readFloat32()
            let distance = try reader.readFloat32()
            let native = try reader.readUInt8() == 1
            let model = try AEChunkIO.readString(&reader)
            stems.append(AEStemDescriptor(
                id: id,
                role: role,
                name: name,
                streamID: streamID,
                defaultGainDB: gain,
                pan: pan,
                azimuthDegrees: azimuth,
                elevationDegrees: elevation,
                distanceMeters: distance,
                isNative: native,
                modelVersion: model.isEmpty ? nil : model
            ))
        }
        return stems
    }

    // MARK: Objects

    public static func encodeObjects(_ objects: [AESpatialObjectDescriptor]) throws(AEError) -> Data {
        guard objects.count <= AELimits.maximumObjectCount else {
            throw .limit("Object count \(objects.count) exceeds \(AELimits.maximumObjectCount).")
        }
        var writer = AEBinaryWriter(capacity: 16 + objects.count * 48)
        writer.writeUInt16(UInt16(objects.count))
        for object in objects {
            writer.writeUInt16(object.objectID)
            writer.writeUInt16(object.streamID)
            try AEChunkIO.string(&writer, object.name)
            writer.writeUInt8(object.priority)
            writer.writeUInt8(object.coordinateMode.rawValue)
            writer.writeFloat32(object.azimuthDegrees)
            writer.writeFloat32(object.elevationDegrees)
            writer.writeFloat32(object.distanceMeters)
            writer.writeFloat32(object.gainDB)
            writer.writeFloat32(object.minimumSpreadDegrees)
            writer.writeFloat32(object.maximumSpreadDegrees)
            writer.writeUInt8(object.isEstimated ? 1 : 0)
        }
        return writer.data
    }

    public static func decodeObjects(_ data: Data) throws(AEError) -> [AESpatialObjectDescriptor] {
        var reader = try AEBinaryReader(data: data)
        let count = Int(try reader.readUInt16())
        guard count <= AELimits.maximumObjectCount else { throw .limit("Too many objects: \(count).") }
        var objects: [AESpatialObjectDescriptor] = []
        objects.reserveCapacity(count)
        for _ in 0..<count {
            let objectID = try reader.readUInt16()
            let streamID = try reader.readUInt16()
            let name = try AEChunkIO.readString(&reader)
            let priority = try reader.readUInt8()
            let rawMode = try reader.readUInt8()
            guard let mode = AECoordinateMode(rawValue: rawMode) else {
                throw .malformed("Unknown coordinate mode \(rawMode).")
            }
            let azimuth = try reader.readFloat32()
            let elevation = try reader.readFloat32()
            let distance = try reader.readFloat32()
            let gain = try reader.readFloat32()
            let minSpread = try reader.readFloat32()
            let maxSpread = try reader.readFloat32()
            let estimated = try reader.readUInt8() == 1
            objects.append(AESpatialObjectDescriptor(
                objectID: objectID,
                streamID: streamID,
                name: name,
                priority: priority,
                coordinateMode: mode,
                azimuthDegrees: azimuth,
                elevationDegrees: elevation,
                distanceMeters: distance,
                gainDB: gain,
                minimumSpreadDegrees: minSpread,
                maximumSpreadDegrees: maxSpread,
                isEstimated: estimated
            ))
        }
        return objects
    }

    // MARK: Automation

    public static func encodeAutomation(_ tracks: [AEObjectAutomation]) throws(AEError) -> Data {
        guard tracks.count <= AELimits.maximumObjectCount else { throw .limit("Too many automation tracks.") }
        var writer = AEBinaryWriter(capacity: 32 + tracks.count * 64)
        writer.writeUInt16(UInt16(tracks.count))
        for track in tracks {
            guard track.keyframes.count <= 1_000_000 else { throw .limit("Too many keyframes.") }
            writer.writeUInt16(track.objectID)
            writer.writeUInt32(UInt32(track.keyframes.count))
            var previousTick: Int64 = 0
            for keyframe in track.keyframes {
                writer.writeSignedVarint(keyframe.tick - previousTick)
                previousTick = keyframe.tick
                writer.writeFloat32(keyframe.azimuthDegrees)
                writer.writeFloat32(keyframe.elevationDegrees)
                writer.writeFloat32(keyframe.distanceMeters)
                writer.writeFloat32(keyframe.spreadDegrees)
                writer.writeFloat32(keyframe.gainDB)
                writer.writeUInt8(keyframe.curve.rawValue)
            }
        }
        return writer.data
    }

    public static func decodeAutomation(_ data: Data) throws(AEError) -> [AEObjectAutomation] {
        var reader = try AEBinaryReader(data: data)
        let count = Int(try reader.readUInt16())
        guard count <= AELimits.maximumObjectCount else { throw .limit("Too many automation tracks: \(count).") }
        var tracks: [AEObjectAutomation] = []
        tracks.reserveCapacity(count)
        for _ in 0..<count {
            let objectID = try reader.readUInt16()
            let keyframeCount = Int(try reader.readUInt32())
            guard keyframeCount <= reader.remaining / 22 else {
                throw .malformed("Keyframe count \(keyframeCount) exceeds payload.")
            }
            var keyframes: [AEObjectKeyframe] = []
            keyframes.reserveCapacity(keyframeCount)
            var tick: Int64 = 0
            for _ in 0..<keyframeCount {
                tick += try reader.readSignedVarint()
                let azimuth = try reader.readFloat32()
                let elevation = try reader.readFloat32()
                let distance = try reader.readFloat32()
                let spread = try reader.readFloat32()
                let gain = try reader.readFloat32()
                let rawCurve = try reader.readUInt8()
                guard let curve = AEInterpolationCurve(rawValue: rawCurve) else {
                    throw .malformed("Unknown interpolation curve \(rawCurve).")
                }
                keyframes.append(AEObjectKeyframe(
                    tick: tick,
                    azimuthDegrees: azimuth,
                    elevationDegrees: elevation,
                    distanceMeters: distance,
                    spreadDegrees: spread,
                    gainDB: gain,
                    curve: curve
                ))
            }
            tracks.append(AEObjectAutomation(objectID: objectID, keyframes: keyframes))
        }
        return tracks
    }

    // MARK: Acoustics

    public static func encodeAcoustic(_ acoustic: AEAcousticEnvironment) throws(AEError) -> Data {
        var writer = AEBinaryWriter(capacity: 128)
        try AEChunkIO.string(&writer, acoustic.preset)
        writer.writeFloat64(acoustic.widthMeters)
        writer.writeFloat64(acoustic.depthMeters)
        writer.writeFloat64(acoustic.heightMeters)
        let rt60 = acoustic.rt60OctaveBands.count == 8 ? acoustic.rt60OctaveBands : Array(repeating: Float(0), count: 8)
        for value in rt60 { writer.writeFloat32(value) }
        let absorption = acoustic.absorptionOctaveBands.count == 8 ? acoustic.absorptionOctaveBands : Array(repeating: Float(0), count: 8)
        for value in absorption { writer.writeFloat32(value) }
        writer.writeFloat32(acoustic.preDelayMilliseconds)
        try AEChunkIO.string(&writer, acoustic.brirReference ?? "")
        return writer.data
    }

    public static func decodeAcoustic(_ data: Data) throws(AEError) -> AEAcousticEnvironment {
        var reader = try AEBinaryReader(data: data)
        let preset = try AEChunkIO.readString(&reader)
        let width = try reader.readFloat64()
        let depth = try reader.readFloat64()
        let height = try reader.readFloat64()
        var rt60: [Float] = []
        for _ in 0..<8 { rt60.append(try reader.readFloat32()) }
        var absorption: [Float] = []
        for _ in 0..<8 { absorption.append(try reader.readFloat32()) }
        let preDelay = try reader.readFloat32()
        let brir = try AEChunkIO.readString(&reader)
        return AEAcousticEnvironment(
            preset: preset,
            widthMeters: width,
            depthMeters: depth,
            heightMeters: height,
            rt60OctaveBands: rt60,
            absorptionOctaveBands: absorption,
            preDelayMilliseconds: preDelay,
            brirReference: brir.isEmpty ? nil : brir
        )
    }

    // MARK: Loudness

    public static func encodeLoudness(_ loudness: AELoudnessDescriptor) throws(AEError) -> Data {
        var writer = AEBinaryWriter(capacity: 64 + loudness.shortTermEnvelope.count * 4)
        var presence: UInt8 = 0
        if loudness.integratedLUFS != nil { presence |= 1 << 0 }
        if loudness.loudnessRangeLU != nil { presence |= 1 << 1 }
        if loudness.truePeakDBTP != nil { presence |= 1 << 2 }
        if loudness.samplePeakDBFS != nil { presence |= 1 << 3 }
        writer.writeUInt8(presence)
        if let value = loudness.integratedLUFS { writer.writeFloat32(value) }
        if let value = loudness.loudnessRangeLU { writer.writeFloat32(value) }
        if let value = loudness.truePeakDBTP { writer.writeFloat32(value) }
        if let value = loudness.samplePeakDBFS { writer.writeFloat32(value) }
        guard loudness.channelTruePeaksDBTP.count <= AELimits.maximumChannels else {
            throw .limit("Too many channel true-peak values.")
        }
        writer.writeUInt16(UInt16(loudness.channelTruePeaksDBTP.count))
        for value in loudness.channelTruePeaksDBTP { writer.writeFloat32(value) }
        guard loudness.shortTermEnvelope.count <= 1_000_000 else { throw .limit("Short-term envelope too long.") }
        writer.writeUInt32(UInt32(loudness.shortTermEnvelope.count))
        for value in loudness.shortTermEnvelope { writer.writeFloat32(value) }
        return writer.data
    }

    public static func decodeLoudness(_ data: Data) throws(AEError) -> AELoudnessDescriptor {
        var reader = try AEBinaryReader(data: data)
        let presence = try reader.readUInt8()
        let integrated = presence & (1 << 0) != 0 ? try reader.readFloat32() : nil
        let range = presence & (1 << 1) != 0 ? try reader.readFloat32() : nil
        let truePeak = presence & (1 << 2) != 0 ? try reader.readFloat32() : nil
        let samplePeak = presence & (1 << 3) != 0 ? try reader.readFloat32() : nil
        let channelCount = Int(try reader.readUInt16())
        guard channelCount <= AELimits.maximumChannels else { throw .limit("Too many channel peaks.") }
        var channelPeaks: [Float] = []
        channelPeaks.reserveCapacity(channelCount)
        for _ in 0..<channelCount { channelPeaks.append(try reader.readFloat32()) }
        let envelopeCount = Int(try reader.readUInt32())
        guard envelopeCount <= reader.remaining / 4 else { throw .malformed("Envelope count exceeds payload.") }
        var envelope: [Float] = []
        envelope.reserveCapacity(envelopeCount)
        for _ in 0..<envelopeCount { envelope.append(try reader.readFloat32()) }
        return AELoudnessDescriptor(
            integratedLUFS: integrated,
            loudnessRangeLU: range,
            truePeakDBTP: truePeak,
            samplePeakDBFS: samplePeak,
            channelTruePeaksDBTP: channelPeaks,
            shortTermEnvelope: envelope
        )
    }

    // MARK: Analysis

    public static func encodeAnalysis(_ analysis: AEAnalysisPayload) throws(AEError) -> Data {
        var writer = AEBinaryWriter(capacity: 512 + analysis.beats.count * 8 + analysis.sections.count * 48)
        try AEChunkIO.string(&writer, analysis.analysisVersion)
        var presence: UInt16 = 0
        if analysis.integratedLUFS != nil { presence |= 1 << 0 }
        if analysis.loudnessRangeLU != nil { presence |= 1 << 1 }
        if analysis.truePeakDBTP != nil { presence |= 1 << 2 }
        if analysis.crestFactorDB != nil { presence |= 1 << 3 }
        if analysis.bpm != nil { presence |= 1 << 4 }
        if analysis.beatConfidence != nil { presence |= 1 << 5 }
        if analysis.tuningCents != nil { presence |= 1 << 6 }
        if analysis.stereoCorrelation != nil { presence |= 1 << 7 }
        writer.writeUInt16(presence)
        if let value = analysis.integratedLUFS { writer.writeFloat64(value) }
        if let value = analysis.loudnessRangeLU { writer.writeFloat64(value) }
        if let value = analysis.truePeakDBTP { writer.writeFloat64(value) }
        if let value = analysis.crestFactorDB { writer.writeFloat64(value) }
        if let value = analysis.bpm { writer.writeFloat64(value) }
        if let value = analysis.beatConfidence { writer.writeFloat64(value) }
        if let value = analysis.tuningCents { writer.writeFloat64(value) }
        if let value = analysis.stereoCorrelation { writer.writeFloat64(value) }
        try AEChunkIO.string(&writer, analysis.musicalKey ?? "")
        try AEChunkIO.string(&writer, analysis.camelotCode ?? "")

        guard analysis.beats.count <= 1_000_000, analysis.downbeats.count <= 1_000_000 else {
            throw .limit("Too many beat markers.")
        }
        writer.writeUInt32(UInt32(analysis.beats.count))
        for tick in analysis.beats { writer.writeInt64(tick) }
        writer.writeUInt32(UInt32(analysis.downbeats.count))
        for tick in analysis.downbeats { writer.writeInt64(tick) }

        guard analysis.sections.count <= 4_096 else { throw .limit("Too many sections.") }
        writer.writeUInt16(UInt16(analysis.sections.count))
        for section in analysis.sections {
            try AEChunkIO.string(&writer, section.label)
            writer.writeInt64(section.startTicks)
            writer.writeInt64(section.endTicks)
            writer.writeFloat64(section.confidence)
        }

        let cues = analysis.cuePoints
        var cueMask: UInt8 = 0
        let cueValues: [Int64?] = [
            cues.mixInTick, cues.mixOutTick, cues.vocalEnterTick,
            cues.vocalExitTick, cues.dropTick, cues.loopStartTick, cues.loopEndTick,
        ]
        for (index, value) in cueValues.enumerated() where value != nil { cueMask |= 1 << UInt8(index) }
        writer.writeUInt8(cueMask)
        for value in cueValues where value != nil { writer.writeInt64(value!) }

        guard analysis.chromaMean.count <= 1_024, analysis.mfccMean.count <= 1_024 else {
            throw .limit("Spectral summary too long.")
        }
        writer.writeUInt16(UInt16(analysis.chromaMean.count))
        for value in analysis.chromaMean { writer.writeFloat32(value) }
        writer.writeUInt16(UInt16(analysis.mfccMean.count))
        for value in analysis.mfccMean { writer.writeFloat32(value) }
        guard analysis.fingerprint.count <= 8 * 1024 * 1024 else { throw .limit("Fingerprint too large.") }
        writer.writeUInt32(UInt32(analysis.fingerprint.count))
        writer.write(analysis.fingerprint)
        return writer.data
    }

    public static func decodeAnalysis(_ data: Data) throws(AEError) -> AEAnalysisPayload {
        var reader = try AEBinaryReader(data: data)
        let version = try AEChunkIO.readString(&reader)
        let presence = try reader.readUInt16()
        let integrated = presence & (1 << 0) != 0 ? try reader.readFloat64() : nil
        let range = presence & (1 << 1) != 0 ? try reader.readFloat64() : nil
        let truePeak = presence & (1 << 2) != 0 ? try reader.readFloat64() : nil
        let crest = presence & (1 << 3) != 0 ? try reader.readFloat64() : nil
        let bpm = presence & (1 << 4) != 0 ? try reader.readFloat64() : nil
        let confidence = presence & (1 << 5) != 0 ? try reader.readFloat64() : nil
        let tuning = presence & (1 << 6) != 0 ? try reader.readFloat64() : nil
        let correlation = presence & (1 << 7) != 0 ? try reader.readFloat64() : nil
        let key = try AEChunkIO.readString(&reader)
        let camelot = try AEChunkIO.readString(&reader)

        let beatCount = Int(try reader.readUInt32())
        guard beatCount <= reader.remaining / 8 else { throw .malformed("Beat count exceeds payload.") }
        var beats: [Int64] = []
        beats.reserveCapacity(beatCount)
        for _ in 0..<beatCount { beats.append(try reader.readInt64()) }

        let downbeatCount = Int(try reader.readUInt32())
        guard downbeatCount <= reader.remaining / 8 else { throw .malformed("Downbeat count exceeds payload.") }
        var downbeats: [Int64] = []
        downbeats.reserveCapacity(downbeatCount)
        for _ in 0..<downbeatCount { downbeats.append(try reader.readInt64()) }

        let sectionCount = Int(try reader.readUInt16())
        guard sectionCount <= reader.remaining / 20 else { throw .malformed("Section count exceeds payload.") }
        var sections: [AEAnalysisSection] = []
        sections.reserveCapacity(sectionCount)
        for _ in 0..<sectionCount {
            let label = try AEChunkIO.readString(&reader)
            let start = try reader.readInt64()
            let end = try reader.readInt64()
            let confidenceValue = try reader.readFloat64()
            sections.append(AEAnalysisSection(
                id: "section-\(start)",
                label: label,
                startTicks: start,
                endTicks: end,
                confidence: confidenceValue
            ))
        }

        let cueMask = try reader.readUInt8()
        func cue(_ index: UInt8) throws(AEError) -> Int64? {
            cueMask & (1 << index) != 0 ? try reader.readInt64() : nil
        }
        let cues = AEDJCuePoints(
            mixInTick: try cue(0),
            mixOutTick: try cue(1),
            vocalEnterTick: try cue(2),
            vocalExitTick: try cue(3),
            dropTick: try cue(4),
            loopStartTick: try cue(5),
            loopEndTick: try cue(6)
        )

        let chromaCount = Int(try reader.readUInt16())
        guard chromaCount <= 1_024, chromaCount <= reader.remaining / 4 else {
            throw .malformed("Chroma count exceeds payload.")
        }
        var chroma: [Float] = []
        chroma.reserveCapacity(chromaCount)
        for _ in 0..<chromaCount { chroma.append(try reader.readFloat32()) }

        let mfccCount = Int(try reader.readUInt16())
        guard mfccCount <= 1_024, mfccCount <= reader.remaining / 4 else {
            throw .malformed("MFCC count exceeds payload.")
        }
        var mfcc: [Float] = []
        mfcc.reserveCapacity(mfccCount)
        for _ in 0..<mfccCount { mfcc.append(try reader.readFloat32()) }

        let fingerprintLength = Int(try reader.readUInt32())
        guard fingerprintLength <= 8 * 1024 * 1024, fingerprintLength <= reader.remaining else {
            throw .malformed("Fingerprint length exceeds payload.")
        }
        let fingerprint = try reader.readBytes(fingerprintLength)

        return AEAnalysisPayload(
            analysisVersion: version,
            integratedLUFS: integrated,
            loudnessRangeLU: range,
            truePeakDBTP: truePeak,
            crestFactorDB: crest,
            bpm: bpm,
            beatConfidence: confidence,
            musicalKey: key.isEmpty ? nil : key,
            camelotCode: camelot.isEmpty ? nil : camelot,
            tuningCents: tuning,
            stereoCorrelation: correlation,
            beats: beats,
            downbeats: downbeats,
            sections: sections,
            cuePoints: cues,
            chromaMean: chroma,
            mfccMean: mfcc,
            fingerprint: fingerprint
        )
    }

    // MARK: Transition cues

    public static func encodeTransition(_ transition: AETransitionCueDescriptor) throws(AEError) -> Data {
        var writer = AEBinaryWriter(capacity: 64 + transition.vocalMaskIntervals.count * 8)
        var flags: UInt8 = 0
        if transition.mixInTick != nil { flags |= 1 << 0 }
        if transition.mixOutTick != nil { flags |= 1 << 1 }
        if transition.isGaplessBoundary { flags |= 1 << 2 }
        writer.writeUInt8(flags)
        if let tick = transition.mixInTick { writer.writeInt64(tick) }
        if let tick = transition.mixOutTick { writer.writeInt64(tick) }
        guard transition.vocalMaskIntervals.count <= 100_000 else { throw .limit("Too many vocal mask intervals.") }
        writer.writeUInt32(UInt32(transition.vocalMaskIntervals.count))
        for tick in transition.vocalMaskIntervals { writer.writeInt64(tick) }
        guard transition.loopableBars >= 0, transition.loopableBars <= 255 else {
            throw .invalid("Loopable bar count out of range.")
        }
        writer.writeUInt8(UInt8(transition.loopableBars))
        guard transition.energyCurve.count <= 1_000_000 else { throw .limit("Energy curve too long.") }
        writer.writeUInt32(UInt32(transition.energyCurve.count))
        for value in transition.energyCurve { writer.writeFloat32(value) }
        return writer.data
    }

    public static func decodeTransition(_ data: Data) throws(AEError) -> AETransitionCueDescriptor {
        var reader = try AEBinaryReader(data: data)
        let flags = try reader.readUInt8()
        let mixIn = flags & (1 << 0) != 0 ? try reader.readInt64() : nil
        let mixOut = flags & (1 << 1) != 0 ? try reader.readInt64() : nil
        let gapless = flags & (1 << 2) != 0
        let intervalCount = Int(try reader.readUInt32())
        guard intervalCount <= reader.remaining / 8 else { throw .malformed("Vocal mask exceeds payload.") }
        var intervals: [Int64] = []
        intervals.reserveCapacity(intervalCount)
        for _ in 0..<intervalCount { intervals.append(try reader.readInt64()) }
        let bars = Int(try reader.readUInt8())
        let energyCount = Int(try reader.readUInt32())
        guard energyCount <= reader.remaining / 4 else { throw .malformed("Energy curve exceeds payload.") }
        var energy: [Float] = []
        energy.reserveCapacity(energyCount)
        for _ in 0..<energyCount { energy.append(try reader.readFloat32()) }
        return AETransitionCueDescriptor(
            mixInTick: mixIn,
            mixOutTick: mixOut,
            vocalMaskIntervals: intervals,
            loopableBars: bars,
            isGaplessBoundary: gapless,
            energyCurve: energy
        )
    }

    // MARK: Lyrics

    public static func encodeLyrics(_ lines: [AETimedLyricLine]) throws(AEError) -> Data {
        guard lines.count <= 200_000 else { throw .limit("Too many lyric lines.") }
        var writer = AEBinaryWriter(capacity: 16 + lines.count * 32)
        writer.writeUInt32(UInt32(lines.count))
        for line in lines {
            try AEChunkIO.string(&writer, line.text)
            writer.writeInt64(line.startTicks)
            writer.writeInt64(AEChunkIO.optionalInt64(line.endTicks))
            try AEChunkIO.string(&writer, line.locale ?? "")
        }
        return writer.data
    }

    public static func decodeLyrics(_ data: Data) throws(AEError) -> [AETimedLyricLine] {
        var reader = try AEBinaryReader(data: data)
        let count = Int(try reader.readUInt32())
        guard count <= reader.remaining / 12 else { throw .malformed("Lyric count exceeds payload.") }
        var lines: [AETimedLyricLine] = []
        lines.reserveCapacity(count)
        for index in 0..<count {
            let text = try AEChunkIO.readString(&reader)
            let start = try reader.readInt64()
            let end = AEChunkIO.readOptionalInt64(try reader.readInt64())
            let locale = try AEChunkIO.readString(&reader)
            lines.append(AETimedLyricLine(
                id: "lyric-\(index)-\(start)",
                text: text,
                startTicks: start,
                endTicks: end,
                locale: locale.isEmpty ? nil : locale
            ))
        }
        return lines
    }

    // MARK: Artwork

    public static func encodeArtwork(_ artwork: AEArtworkDescriptor) throws(AEError) -> Data {
        guard artwork.data.count <= AELimits.maximumArtworkBytes else {
            throw .limit("Artwork exceeds \(AELimits.maximumArtworkBytes) bytes.")
        }
        var writer = AEBinaryWriter(capacity: 32 + artwork.data.count)
        try AEChunkIO.string(&writer, artwork.mimeType)
        writer.writeUInt32(artwork.pixelWidth)
        writer.writeUInt32(artwork.pixelHeight)
        writer.writeUInt32(UInt32(artwork.data.count))
        writer.write(artwork.data)
        return writer.data
    }

    public static func decodeArtwork(_ data: Data) throws(AEError) -> AEArtworkDescriptor {
        var reader = try AEBinaryReader(data: data)
        let mime = try AEChunkIO.readString(&reader)
        let width = try reader.readUInt32()
        let height = try reader.readUInt32()
        let length = Int(try reader.readUInt32())
        guard length <= AELimits.maximumArtworkBytes else {
            throw .limit("Artwork of \(length) bytes exceeds the cap.")
        }
        let bytes = try reader.readData(length)
        return AEArtworkDescriptor(mimeType: mime, pixelWidth: width, pixelHeight: height, data: bytes)
    }

    // MARK: Extensible metadata

    public static func encodeMetadata(_ metadata: [String: AEMetadataValue]) throws(AEError) -> Data {
        guard metadata.count <= 4_096 else { throw .limit("Too many metadata entries.") }
        var writer = AEBinaryWriter(capacity: 64 + metadata.count * 32)
        writer.writeUInt32(UInt32(metadata.count))
        for key in metadata.keys.sorted() {
            guard let value = metadata[key] else { continue }
            try AEChunkIO.string(&writer, key)
            switch value {
            case .string(let string):
                writer.writeUInt8(0)
                try AEChunkIO.string(&writer, string)
            case .integer(let integer):
                writer.writeUInt8(1)
                writer.writeInt64(integer)
            case .number(let number):
                writer.writeUInt8(2)
                writer.writeFloat64(number)
            case .data(let data):
                writer.writeUInt8(3)
                guard data.count <= AELimits.maximumMetadataBytes else { throw .limit("Metadata data value too large.") }
                writer.writeUInt32(UInt32(data.count))
                writer.write(data)
            }
        }
        let data = writer.data
        guard data.count <= AELimits.maximumMetadataBytes else { throw .limit("Metadata chunk too large.") }
        return data
    }

    public static func decodeMetadata(_ data: Data) throws(AEError) -> [String: AEMetadataValue] {
        guard data.count <= AELimits.maximumMetadataBytes else { throw .limit("Metadata chunk too large.") }
        var reader = try AEBinaryReader(data: data)
        let count = Int(try reader.readUInt32())
        guard count <= 4_096, count <= reader.remaining / 4 else { throw .malformed("Metadata count exceeds payload.") }
        var metadata: [String: AEMetadataValue] = [:]
        for _ in 0..<count {
            let key = try AEChunkIO.readString(&reader)
            let type = try reader.readUInt8()
            switch type {
            case 0:
                metadata[key] = .string(try AEChunkIO.readString(&reader))
            case 1:
                metadata[key] = .integer(try reader.readInt64())
            case 2:
                metadata[key] = .number(try reader.readFloat64())
            case 3:
                let length = Int(try reader.readUInt32())
                guard length <= reader.remaining, length <= AELimits.maximumMetadataBytes else {
                    throw .malformed("Metadata value exceeds payload.")
                }
                metadata[key] = .data(try reader.readData(length))
            default:
                throw .malformed("Unknown metadata value type \(type).")
            }
        }
        return metadata
    }

    // MARK: Packets

    public static func encodePackets(_ packets: [AEAudioPacket]) throws(AEError) -> Data {
        guard packets.count <= 10_000_000 else { throw .limit("Too many packets.") }
        var total = 4
        for packet in packets {
            guard packet.data.count <= AELimits.maximumChunkPayloadBytes else {
                throw .limit("Packet exceeds the payload cap.")
            }
            total += 18 + packet.data.count
        }
        guard total <= AELimits.maximumChunkPayloadBytes else {
            throw .limit("MDAT exceeds \(AELimits.maximumChunkPayloadBytes) bytes.")
        }
        var writer = AEBinaryWriter(capacity: total)
        writer.writeUInt32(UInt32(packets.count))
        for packet in packets {
            writer.writeUInt16(packet.streamID)
            writer.writeUInt64(packet.sampleStart)
            writer.writeUInt32(packet.frameCount)
            writer.writeUInt32(UInt32(packet.data.count))
            writer.write(packet.data)
        }
        return writer.data
    }

    public static func decodePackets(_ data: Data) throws(AEError) -> [AEAudioPacket] {
        var reader = try AEBinaryReader(data: data)
        let count = Int(try reader.readUInt32())
        guard count <= 10_000_000, count <= reader.remaining / 18 else {
            throw .malformed("Packet count \(count) exceeds payload.")
        }
        var packets: [AEAudioPacket] = []
        packets.reserveCapacity(min(count, 65_536))
        for _ in 0..<count {
            let streamID = try reader.readUInt16()
            let sampleStart = try reader.readUInt64()
            let frameCount = try reader.readUInt32()
            let length = Int(try reader.readUInt32())
            guard length <= reader.remaining else { throw .malformed("Packet data exceeds payload.") }
            let bytes = try reader.readData(length)
            packets.append(AEAudioPacket(
                streamID: streamID,
                sampleStart: sampleStart,
                frameCount: frameCount,
                data: bytes
            ))
        }
        return packets
    }

    // MARK: Seek/TOC

    public static func encodeSeekTable(
        chunkIndex: [AEChunkIndexEntry],
        seekEntries: [AESeekEntry]
    ) throws(AEError) -> Data {
        guard chunkIndex.count <= AELimits.maximumChunkCount else { throw .limit("Chunk index too long.") }
        guard seekEntries.count <= AELimits.maximumSeekEntries else { throw .limit("Seek table too long.") }
        var writer = AEBinaryWriter(capacity: 8 + chunkIndex.count * 24 + seekEntries.count * 28)
        writer.writeUInt32(UInt32(chunkIndex.count))
        for entry in chunkIndex {
            writer.writeFourCC(entry.fourCC)
            writer.writeUInt64(entry.byteOffset)
            writer.writeUInt64(entry.totalLength)
            writer.writeUInt32(entry.sequenceID)
        }
        writer.writeUInt32(UInt32(seekEntries.count))
        for entry in seekEntries {
            writer.writeInt64(entry.tick)
            writer.writeUInt64(entry.sampleFrame)
            writer.writeUInt64(entry.byteOffset)
            writer.writeUInt16(entry.streamID)
            writer.writeUInt16(0)
        }
        return writer.data
    }

    public static func decodeSeekTable(_ data: Data) throws(AEError) -> (chunks: [AEChunkIndexEntry], seeks: [AESeekEntry]) {
        var reader = try AEBinaryReader(data: data)
        let chunkCount = Int(try reader.readUInt32())
        guard chunkCount <= AELimits.maximumChunkCount, chunkCount <= reader.remaining / 24 else {
            throw .malformed("Chunk index count \(chunkCount) exceeds payload.")
        }
        var chunks: [AEChunkIndexEntry] = []
        chunks.reserveCapacity(chunkCount)
        for _ in 0..<chunkCount {
            let fourCC = try reader.readFourCC()
            let offset = try reader.readUInt64()
            let length = try reader.readUInt64()
            let sequence = try reader.readUInt32()
            chunks.append(AEChunkIndexEntry(fourCC: fourCC, byteOffset: offset, totalLength: length, sequenceID: sequence))
        }
        let seekCount = Int(try reader.readUInt32())
        guard seekCount <= AELimits.maximumSeekEntries, seekCount <= reader.remaining / 28 else {
            throw .malformed("Seek count \(seekCount) exceeds payload.")
        }
        var seeks: [AESeekEntry] = []
        seeks.reserveCapacity(seekCount)
        for _ in 0..<seekCount {
            let tick = try reader.readInt64()
            let sample = try reader.readUInt64()
            let offset = try reader.readUInt64()
            let streamID = try reader.readUInt16()
            _ = try reader.readUInt16()
            seeks.append(AESeekEntry(tick: tick, sampleFrame: sample, byteOffset: offset, streamID: streamID))
        }
        return (chunks, seeks)
    }

    // MARK: Footer

    struct Footer: Sendable {
        var totalFileSize: UInt64
        var tocOffset: UInt64
        var digest: [UInt8]
    }

    static func encodeFooter(_ footer: Footer) -> Data {
        var writer = AEBinaryWriter(capacity: 48)
        writer.writeUInt64(footer.totalFileSize)
        writer.writeUInt64(footer.tocOffset)
        var digest = footer.digest
        if digest.count < 32 { digest.append(contentsOf: repeatElement(0, count: 32 - digest.count)) }
        writer.write(Array(digest.prefix(32)))
        return writer.data
    }

    static func decodeFooter(_ data: Data) throws(AEError) -> Footer {
        guard data.count >= 48 else { throw .malformed("Footer truncated.") }
        var reader = try AEBinaryReader(data: data)
        let size = try reader.readUInt64()
        let toc = try reader.readUInt64()
        let digest = try reader.readBytes(32)
        return Footer(totalFileSize: size, tocOffset: toc, digest: digest)
    }
}
