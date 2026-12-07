import Foundation
import AEFoundation
import AEFormat

/// Options for one conversion. Nothing here silently upgrades provenance.
public struct AEConversionOptions: Sendable, Hashable {
    public enum Target: Sendable, Hashable {
        case audioExperience(profile: AELCProfile)
        case wave(bitDepth: Int)
        case aiff(bitDepth: Int)
        case caf(bitDepth: Int)

        public var kind: AEAudioFileKind {
            switch self {
            case .audioExperience: .audioExperience
            case .wave: .wave
            case .aiff: .aiff
            case .caf: .caf
            }
        }

        public var fileExtension: String { kind.fileExtension }
    }

    public var target: Target
    public var overwrite: Bool
    /// Reciprocal bit-depth change applied before writing. `nil` keeps the source depth.
    public var bitDepth: Int?
    /// Host-supplied provenance (for example a streaming source known to be lossy).
    public var provenanceOverride: AESourceProvenance?
    public var metadata: [String: String]
    public var artwork: AEArtworkDescriptor?
    public var layoutProfile: AELayoutProfile
    public var includesMerkleIntegrity: Bool
    public var fecParityShardCount: Int
    public var verifyOutput: Bool
    public var loudness: AELoudnessDescriptor?

    public init(
        target: Target = .audioExperience(profile: .balanced),
        overwrite: Bool = false,
        bitDepth: Int? = nil,
        provenanceOverride: AESourceProvenance? = nil,
        metadata: [String: String] = [:],
        artwork: AEArtworkDescriptor? = nil,
        layoutProfile: AELayoutProfile = .streamable,
        includesMerkleIntegrity: Bool = true,
        fecParityShardCount: Int = 0,
        verifyOutput: Bool = true,
        loudness: AELoudnessDescriptor? = nil
    ) {
        self.target = target
        self.overwrite = overwrite
        self.bitDepth = bitDepth
        self.provenanceOverride = provenanceOverride
        self.metadata = metadata
        self.artwork = artwork
        self.layoutProfile = layoutProfile
        self.includesMerkleIntegrity = includesMerkleIntegrity
        self.fecParityShardCount = fecParityShardCount
        self.verifyOutput = verifyOutput
        self.loudness = loudness
    }
}

/// What a conversion actually produced, including the verification evidence.
public struct AEConversionResult: Sendable, Hashable {
    public var destination: URL
    public var kind: AEAudioFileKind
    public var byteCount: Int
    public var sourceFrames: Int
    public var outputFrames: Int
    public var frameCountMatches: Bool
    public var isBitExact: Bool
    public var diff: AEPCMDiff
    public var sourceProvenance: AESourceProvenance
    public var outputProvenance: AESourceProvenance?

    public init(
        destination: URL,
        kind: AEAudioFileKind,
        byteCount: Int,
        sourceFrames: Int,
        outputFrames: Int,
        frameCountMatches: Bool,
        isBitExact: Bool,
        diff: AEPCMDiff,
        sourceProvenance: AESourceProvenance,
        outputProvenance: AESourceProvenance?
    ) {
        self.destination = destination
        self.kind = kind
        self.byteCount = byteCount
        self.sourceFrames = sourceFrames
        self.outputFrames = outputFrames
        self.frameCountMatches = frameCountMatches
        self.isBitExact = isBitExact
        self.diff = diff
        self.sourceProvenance = sourceProvenance
        self.outputProvenance = outputProvenance
    }

    public var summary: String {
        "\(kind.displayName) · \(byteCount) bytes · \(outputFrames) frames · \(diff.isBitIdentical ? "bit-exact" : diff.summary)"
    }
}

/// The atomic decode → (optional bit-depth change) → encode → verify pipeline.
public actor AEConversionEngine {

    public init() {}

    // MARK: Inspect

    public func inspect(_ url: URL) throws(AEError) -> AESourceInspectionReport {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw .io("Unable to read the source file.", url: url)
        }
        let kind = CompatibilityCodecRegistry.detect(data: data, url: url)
        let fileBytes = Int64(data.count)

        switch kind {
        case .audioExperience:
            return try inspectContainer(data: data, url: url, fileBytes: fileBytes)
        case .flac, .mpeg4Audio where AppleLosslessDecoder.isAvailable:
            do {
                let lossless = try AppleLosslessDecoder.inspect(url)
                var matrix = AECodecCapabilities.current
                matrix.decodeFLAC = lossless.codec == "FLAC"
                matrix.decodeALAC = lossless.codec == "ALAC"
                let provenance = AEFormatInspection.provenance(
                    container: url.pathExtension.lowercased(),
                    codec: lossless.codec,
                    format: lossless.format,
                    data: data
                )
                return AESourceInspectionReport(
                    name: url.lastPathComponent,
                    kind: kind,
                    fileBytes: fileBytes,
                    format: lossless.format,
                    provenance: provenance,
                    frameCount: Int64(lossless.frameCount),
                    durationSeconds: lossless.format.sampleRate > 0
                        ? Double(lossless.frameCount) / lossless.format.sampleRate : 0,
                    isNativeContainer: false,
                    streamCount: 1,
                    capabilities: matrix
                )
            } catch let error as AEError {
                var matrix = AECodecCapabilities.current
                matrix.limitations.append(error.message)
                return AESourceInspectionReport(
                    name: url.lastPathComponent,
                    kind: kind,
                    fileBytes: fileBytes,
                    format: nil,
                    provenance: nil,
                    frameCount: 0,
                    durationSeconds: 0,
                    isNativeContainer: false,
                    capabilities: matrix,
                    warnings: [error.message]
                )
            }
        case .wave, .aiff, .caf, .flac:
            do {
                let decoded = try decodeData(data, kind: kind, url: url)
                let format = decoded.format
                var matrix = AECodecCapabilities.current
                matrix.decodePCM = true
                return AESourceInspectionReport(
                    name: url.lastPathComponent,
                    kind: kind,
                    fileBytes: fileBytes,
                    format: format,
                    provenance: decoded.provenance,
                    frameCount: Int64(decoded.frameCount),
                    durationSeconds: format.sampleRate > 0 ? Double(decoded.frameCount) / format.sampleRate : 0,
                    isNativeContainer: false,
                    streamCount: 1,
                    capabilities: matrix
                )
            } catch let error as AEError {
                var matrix = AECodecCapabilities.current
                matrix.decodePCM = false
                matrix.limitations.append(error.message)
                return AESourceInspectionReport(
                    name: url.lastPathComponent,
                    kind: kind,
                    fileBytes: fileBytes,
                    format: nil,
                    provenance: nil,
                    frameCount: 0,
                    durationSeconds: 0,
                    isNativeContainer: false,
                    capabilities: matrix,
                    warnings: [error.message]
                )
            }
        default:
            var matrix = AECodecCapabilities.current
            matrix.decodePCM = false
            let limitation = CompatibilityCodecRegistry.limitation(for: kind) ?? "Unsupported file."
            matrix.limitations.append(limitation)
            return AESourceInspectionReport(
                name: url.lastPathComponent,
                kind: kind,
                fileBytes: fileBytes,
                format: nil,
                provenance: nil,
                frameCount: 0,
                durationSeconds: 0,
                isNativeContainer: false,
                capabilities: matrix,
                warnings: [limitation]
            )
        }
    }

    private func inspectContainer(data: Data, url: URL, fileBytes: Int64) throws(AEError) -> AESourceInspectionReport {
        let reader = try AEContainerReader(data: data)
        let stream = reader.streams.first(where: { $0.role == .master }) ?? reader.streams.first
        let format = stream?.format
        let frames = Int64(stream?.frameCount ?? 0)
        let duration = format.map { $0.sampleRate > 0 ? Double(frames) / $0.sampleRate : 0 } ?? 0
        let contents = reader.contents
        var matrix = AECodecCapabilities.current
        matrix.nativeStems = !contents.stems.isEmpty
        matrix.nativeSpatialObjects = contents.objects.contains { !$0.isEstimated }
        matrix.headTracking = false
        let analysis = contents.analysis
        return AESourceInspectionReport(
            name: url.lastPathComponent,
            kind: .audioExperience,
            fileBytes: fileBytes,
            format: format,
            provenance: contents.provenance,
            frameCount: frames,
            durationSeconds: duration,
            isNativeContainer: true,
            streamCount: contents.streams.count,
            stemCount: contents.stems.count,
            objectCount: contents.objects.count,
            hasStems: !contents.stems.isEmpty,
            hasSpatialObjects: !contents.objects.isEmpty,
            hasAnalysis: analysis != nil,
            analysisMetrics: analysis?.metrics,
            capabilities: matrix,
            warnings: contents.isEverLossy ? ["Source audio originated from a lossy encode."] : []
        )
    }

    // MARK: Decode

    public func decode(_ url: URL) throws(AEError) -> AEDecodedAudio {
        try checkCancellation()
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw .io("Unable to read the source file.", url: url)
        }
        let kind = CompatibilityCodecRegistry.detect(data: data, url: url)
        if (kind == .flac || kind == .mpeg4Audio), AppleLosslessDecoder.isAvailable {
            return try AppleLosslessDecoder.decode(url)
        }
        return try decodeData(data, kind: kind, url: url)
    }

    private func decodeData(_ data: Data, kind: AEAudioFileKind, url: URL) throws(AEError) -> AEDecodedAudio {
        switch kind {
        case .wave:
            return try RIFFWaveCodec.decode(data, name: url.lastPathComponent)
        case .aiff:
            return try AIFFCodec.decode(data, name: url.lastPathComponent)
        case .caf:
            return try CAFCodec.decode(data, name: url.lastPathComponent)
        case .flac:
            throw AEError(code: .capabilityUnavailable, message: "FLAC decoding requires the platform converter.")
        case .audioExperience:
            let reader = try AEContainerReader(data: data)
            guard let stream = reader.streams.first(where: { $0.role == .master }) ?? reader.streams.first else {
                throw .malformed("The container declares no audio streams.")
            }
            let packets = reader.packets(forStream: stream.streamID)
            guard !packets.isEmpty else {
                throw .malformed("The container's master stream has no packets.")
            }
            let codec = stream.format.codec.uppercased()
            guard codec == "AELC" else {
                throw .unsupported("Compatibility stream \(codec) needs its own decoder; this tier decodes AELC only.")
            }
            let bitstream = AELCFrameStream.concatenate(packets.map(\.data))
            let decoded = try AELCDecoder.decode(
                bitstream,
                channelLayout: stream.format.channelLayout,
                sampleRate: stream.format.sampleRate
            )
            let contents = reader.contents
            var metadata: [String: String] = [:]
            for (key, value) in contents.metadata {
                switch value {
                case .string(let string): metadata[key] = string
                case .integer(let number): metadata[key] = String(number)
                case .number(let number): metadata[key] = String(number)
                case .data: break
                }
            }
            var provenance = contents.provenance ?? AEFormatInspection.provenance(
                container: "ae",
                codec: "AELC",
                format: decoded.pcm.format,
                data: data
            )
            provenance.isNativeContainer = true
            return AEDecodedAudio(
                pcm: decoded.pcm,
                provenance: provenance,
                kind: .audioExperience,
                metadata: metadata,
                artwork: contents.artwork
            )
        case .mpeg4Audio, .mpegAudio, .ogg:
            throw .capability(
                CompatibilityCodecRegistry.limitation(for: kind)
                    ?? "This file type requires a host decoder."
            )
        case .unknown:
            throw .unsupported("Unrecognized audio container.")
        }
    }

    // MARK: Convert

    public func convert(
        source: URL,
        destination: URL,
        options: AEConversionOptions = AEConversionOptions(),
        progress: (@Sendable (AEProgressUpdate) -> Void)? = nil
    ) throws(AEError) -> AEConversionResult {
        try checkCancellation()
        guard source.standardizedFileURL != destination.standardizedFileURL else {
            throw .invalid("Refusing to overwrite the source file. Choose a different destination.")
        }
        if FileManager.default.fileExists(atPath: destination.path), !options.overwrite {
            throw .io("Destination already exists; enable overwrite to replace it.", url: destination)
        }

        progress?(AEProgressUpdate(phase: .reading, completedUnits: 0, totalUnits: 4))
        let decoded = try decode(source)
        try checkCancellation()
        guard decoded.format.sampleFormat.isInteger else {
            throw .unsupported("Conversion requires integer PCM input.")
        }

        progress?(AEProgressUpdate(phase: .validating, completedUnits: 1, totalUnits: 4))
        let pcm = try applyBitDepth(decoded.pcm, bitDepth: options.bitDepth ?? defaultBitDepth(for: options.target))
        var provenance = options.provenanceOverride ?? decoded.provenance
        provenance.reencoded = true
        if provenance.isLossyOrigin {
            provenance.notes.append("Converted from a lossy source. No lost audio was restored.")
        }
        let metadata = decoded.metadata.merging(options.metadata) { _, new in new }
        let artwork = options.artwork ?? decoded.artwork

        progress?(AEProgressUpdate(phase: .encoding, completedUnits: 2, totalUnits: 4))
        let outputData: Data
        switch options.target {
        case .audioExperience(let profile):
            outputData = try makeContainer(
                pcm: pcm,
                provenance: provenance,
                metadata: metadata,
                artwork: artwork,
                profile: profile,
                options: options
            )
        case .wave:
            outputData = try RIFFWaveCodec.encode(
                AEDecodedAudio(pcm: pcm, provenance: provenance, kind: .wave, metadata: metadata, artwork: artwork)
            )
        case .aiff:
            outputData = try AIFFCodec.encode(
                AEDecodedAudio(pcm: pcm, provenance: provenance, kind: .aiff, metadata: metadata, artwork: artwork)
            )
        case .caf:
            outputData = try CAFCodec.encode(
                AEDecodedAudio(pcm: pcm, provenance: provenance, kind: .caf, metadata: metadata, artwork: artwork)
            )
        }
        try checkCancellation()

        progress?(AEProgressUpdate(phase: .verifying, completedUnits: 3, totalUnits: 4))
        var diff = AEPCMDiff(
            isBitIdentical: false,
            maximumAbsoluteDelta: -1,
            rmsResidual: 0,
            snrDB: nil,
            firstDifferingFrame: nil,
            firstDifferingChannel: nil,
            differingSampleCount: 0,
            comparedFrames: 0,
            channelCountMismatch: false,
            formatMismatch: false
        )
        var outputFrames = 0
        var outputProvenance: AESourceProvenance?
        if options.verifyOutput {
            let verified: AEDecodedAudio
            switch options.target {
            case .audioExperience:
                let reader = try AEContainerReader(data: outputData)
                guard let stream = reader.streams.first else {
                    throw AEError(code: .verificationFailed, message: "The staged container has no stream.")
                }
                outputFrames = Int(stream.frameCount)
                outputProvenance = reader.contents.provenance
                let bitstream = AELCFrameStream.concatenate(
                    reader.packets(forStream: stream.streamID).map(\.data)
                )
                let restored = try AELCDecoder.decode(
                    bitstream,
                    channelLayout: pcm.format.channelLayout,
                    sampleRate: pcm.format.sampleRate
                )
                verified = AEDecodedAudio(
                    pcm: restored.pcm,
                    provenance: reader.contents.provenance ?? provenance,
                    kind: .audioExperience
                )
            case .wave:
                verified = try RIFFWaveCodec.decode(outputData)
                outputFrames = verified.frameCount
                outputProvenance = verified.provenance
            case .aiff:
                verified = try AIFFCodec.decode(outputData)
                outputFrames = verified.frameCount
                outputProvenance = verified.provenance
            case .caf:
                verified = try CAFCodec.decode(outputData)
                outputFrames = verified.frameCount
                outputProvenance = verified.provenance
            }
            diff = PCMDiffAnalyzer.compare(pcm, verified.pcm)
            guard diff.isBitIdentical else {
                throw AEError(
                    code: .verificationFailed,
                    message: "Staged output is not bit-exact: \(diff.summary)"
                )
            }
        } else {
            outputFrames = pcm.frameCount
        }

        try checkCancellation()
        try commit(outputData, to: destination, overwrite: options.overwrite)
        progress?(AEProgressUpdate(phase: .finished, completedUnits: 4, totalUnits: 4))

        return AEConversionResult(
            destination: destination,
            kind: options.target.kind,
            byteCount: outputData.count,
            sourceFrames: decoded.frameCount,
            outputFrames: outputFrames,
            frameCountMatches: outputFrames == pcm.frameCount,
            isBitExact: diff.isBitIdentical,
            diff: diff,
            sourceProvenance: decoded.provenance,
            outputProvenance: outputProvenance
        )
    }

    // MARK: Streaming progress

    public nonisolated func convertStream(
        source: URL,
        destination: URL,
        options: AEConversionOptions = AEConversionOptions()
    ) -> AsyncThrowingStream<AEProgressUpdate, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    _ = try await self.convert(
                        source: source,
                        destination: destination,
                        options: options
                    ) { update in
                        continuation.yield(update)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    // MARK: Helpers

    private func makeContainer(
        pcm: AEIntegerPCM,
        provenance: AESourceProvenance,
        metadata: [String: String],
        artwork: AEArtworkDescriptor?,
        profile: AELCProfile,
        options: AEConversionOptions
    ) throws(AEError) -> Data {
        let encoded = try AELCEncoder.encode(pcm, profile: profile)
        let frameStream = try AELCFrameStream(data: encoded.data)
        let streamID: UInt16 = 1
        var packets: [AEAudioPacket] = []
        if frameStream.frames.isEmpty {
            packets.append(AEAudioPacket(
                streamID: streamID,
                sampleStart: 0,
                frameCount: 0,
                data: frameStream.header
            ))
        } else {
            var first = Data()
            first.append(frameStream.header)
            first.append(frameStream.frames[0].data)
            packets.append(AEAudioPacket(
                streamID: streamID,
                sampleStart: 0,
                frameCount: UInt32(frameStream.frames[0].frameCount),
                data: first
            ))
            for frame in frameStream.frames.dropFirst() {
                packets.append(AEAudioPacket(
                    streamID: streamID,
                    sampleStart: UInt64(frame.firstFrame),
                    frameCount: UInt32(frame.frameCount),
                    data: frame.data
                ))
            }
        }

        var containerProvenance = provenance
        containerProvenance.isNativeContainer = true
        var streamFormat = pcm.format
        streamFormat.codec = "AELC"

        var writer = AEContainerWriter(
            layoutProfile: options.layoutProfile,
            provenance: containerProvenance,
            streams: [
                AEStreamInfo(
                    streamID: streamID,
                    role: .master,
                    name: "Master",
                    format: streamFormat,
                    frameCount: UInt64(pcm.frameCount)
                )
            ],
            loudness: options.loudness,
            artwork: artwork,
            metadata: metadata.mapValues { .string($0) },
            includesMerkleIntegrity: options.includesMerkleIntegrity,
            fecParityShardCount: options.fecParityShardCount
        )
        try writer.addPackets(packets)
        return try writer.encoded()
    }

    private func applyBitDepth(_ pcm: AEIntegerPCM, bitDepth: Int?) throws(AEError) -> AEIntegerPCM {
        guard let bitDepth, bitDepth != pcm.format.sampleFormat.bitDepth else { return pcm }
        guard bitDepth == 16 || bitDepth == 24 || bitDepth == 32 else {
            throw .invalid("Bit depth must be 16, 24 or 32.")
        }
        let sampleFormat: AESampleFormat
        switch bitDepth {
        case 16: sampleFormat = .int16
        case 24: sampleFormat = .int24
        default: sampleFormat = .int32
        }
        var format = pcm.format
        format.sampleFormat = sampleFormat
        let sourceScale = Double(Int64(1) << (pcm.format.sampleFormat.bitDepth - 1))
        let targetScale = Double(Int64(1) << (bitDepth - 1))
        let range = sampleFormat.integerRange
        let channels = pcm.channels.map { plane in
            plane.map { sample -> Int32 in
                let scaled = (Double(sample) / sourceScale * targetScale).rounded()
                return Int32(min(max(Int64(scaled), range.lowerBound), range.upperBound))
            }
        }
        return AEIntegerPCM(format: format, channels: channels)
    }

    private func defaultBitDepth(for target: AEConversionOptions.Target) -> Int? {
        switch target {
        case .audioExperience: nil
        case .wave(let depth), .aiff(let depth), .caf(let depth): depth
        }
    }

    private func commit(_ data: Data, to url: URL, overwrite: Bool) throws(AEError) {
        let directory = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw .io("Unable to create the destination folder.", url: directory)
        }
        let temporary = directory.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        do {
            try data.write(to: temporary, options: [.atomic])
            let handle = try FileHandle(forWritingTo: temporary)
            try handle.synchronize()
            try handle.close()
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw .io("Unable to stage the output file.", url: url)
        }
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                guard overwrite else {
                    try? FileManager.default.removeItem(at: temporary)
                    throw AEError(code: .ioFailure, message: "Destination exists.")
                }
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: url)
            }
        } catch let error as AEError {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw .io("Unable to commit the output file.", url: url)
        }
    }

    private func checkCancellation() throws(AEError) {
        if Task.isCancelled { throw .cancelled() }
    }
}
