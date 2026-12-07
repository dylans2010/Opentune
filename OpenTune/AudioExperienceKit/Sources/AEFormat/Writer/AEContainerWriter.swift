import Foundation
import AEFoundation

// MARK: - Writer

/// Builds an `AEBF v1` container.
///
/// The writer is a value type: callers configure it, then call `encoded()` for an in-memory file or
/// `write(to:)` for an atomic on-disk commit. Every section is emitted through the shared framing so
/// the CRC, padding and alignment rules cannot drift between writer and reader.
public struct AEContainerWriter: Sendable {
    public var layoutProfile: AELayoutProfile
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
    /// Adds an MRKL chunk and verifies the tree before writing.
    public var includesMerkleIntegrity: Bool
    /// Adds an RSFE chunk protecting the entire file prefix before the footer.
    public var fecParityShardCount: Int

    private var packets: [AEAudioPacket] = []

    public init(
        layoutProfile: AELayoutProfile = .streamable,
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
        includesMerkleIntegrity: Bool = true,
        fecParityShardCount: Int = 0
    ) {
        self.layoutProfile = layoutProfile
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
        self.includesMerkleIntegrity = includesMerkleIntegrity
        self.fecParityShardCount = fecParityShardCount
    }

    public var packetCount: Int { packets.count }

    public mutating func addPacket(_ packet: AEAudioPacket) throws(AEError) {
        guard packets.count < 10_000_000 else { throw .limit("Too many packets.") }
        guard packet.data.count <= AELimits.maximumChunkPayloadBytes else {
            throw .limit("Packet exceeds the payload cap.")
        }
        packets.append(packet)
    }

    public mutating func addPackets(_ newPackets: [AEAudioPacket]) throws(AEError) {
        for packet in newPackets { try addPacket(packet) }
    }

    // MARK: Encoding

    public func encoded() throws(AEError) -> Data {
        try validate()

        var pending: [PendingChunk] = []

        if let provenance {
            let payload = try AEChunkCodec.encodeProvenance(provenance)
            pending.append(PendingChunk(fourCC: AEFourCC.prov, flags: .critical, payload: payload))
        }
        if !streams.isEmpty {
            let payload = try AEChunkCodec.encodeStreams(streams)
            pending.append(PendingChunk(fourCC: AEFourCC.strm, flags: .critical, payload: payload))
        }
        if !stems.isEmpty {
            pending.append(PendingChunk(fourCC: AEFourCC.stem, payload: try AEChunkCodec.encodeStems(stems)))
        }
        if !objects.isEmpty {
            pending.append(PendingChunk(fourCC: AEFourCC.aobj, payload: try AEChunkCodec.encodeObjects(objects)))
        }
        if !automation.isEmpty {
            pending.append(PendingChunk(fourCC: AEFourCC.otml, payload: try AEChunkCodec.encodeAutomation(automation)))
        }
        if let acoustic {
            pending.append(PendingChunk(fourCC: AEFourCC.acst, payload: try AEChunkCodec.encodeAcoustic(acoustic)))
        }
        if let loudness {
            pending.append(PendingChunk(fourCC: AEFourCC.loud, payload: try AEChunkCodec.encodeLoudness(loudness)))
        }
        if let analysis {
            pending.append(PendingChunk(fourCC: AEFourCC.anly, payload: try AEChunkCodec.encodeAnalysis(analysis)))
        }
        if let transition {
            pending.append(PendingChunk(fourCC: AEFourCC.trns, payload: try AEChunkCodec.encodeTransition(transition)))
        }
        if !lyrics.isEmpty {
            pending.append(PendingChunk(fourCC: AEFourCC.lyrc, payload: try AEChunkCodec.encodeLyrics(lyrics)))
        }
        if !translations.isEmpty {
            var writer = AEBinaryWriter(capacity: 64)
            let locales = translations.keys.sorted()
            writer.writeUInt16(UInt16(locales.count))
            for locale in locales {
                try AEChunkIO.string(&writer, locale)
                let encoded = try AEChunkCodec.encodeLyrics(translations[locale] ?? [])
                writer.writeUInt32(UInt32(encoded.count))
                writer.write(encoded)
            }
            pending.append(PendingChunk(fourCC: AEFourCC.ltrn, payload: writer.data))
        }
        if let artwork {
            pending.append(PendingChunk(fourCC: AEFourCC.artw, payload: try AEChunkCodec.encodeArtwork(artwork)))
        }
        if !metadata.isEmpty {
            pending.append(PendingChunk(fourCC: AEFourCC.xmet, payload: try AEChunkCodec.encodeMetadata(metadata)))
        }

        let mdatPayload = try AEChunkCodec.encodePackets(packets)
        var mdatFlags: AEChunkFlags = .critical
        if includesMerkleIntegrity, !packets.isEmpty { mdatFlags.insert(.hasMerkleLeaf) }
        let mdat = PendingChunk(fourCC: AEFourCC.mdat, flags: mdatFlags, payload: mdatPayload)

        var merkleChunk: PendingChunk?
        if includesMerkleIntegrity, !packets.isEmpty {
            let tree = AEMerkleTree.build(packetData: packets.map(\.data))
            merkleChunk = PendingChunk(fourCC: AEFourCC.mrkl, payload: try AEMerkleChunkVerifier.encode(tree))
        }

        // Place SEEK first with a correctly sized placeholder so offsets are stable.
        let seekEntriesCount = packets.count
        let provisionalIndexCount = pending.count + 1 + (merkleChunk == nil ? 0 : 1)
        let seekPayloadSize = 4 + provisionalIndexCount * 24 + 4 + seekEntriesCount * 28
        let seek = PendingChunk(fourCC: AEFourCC.seek, payload: Data(count: seekPayloadSize))

        let seekPosition: Int
        switch layoutProfile {
        case .streamable:
            seekPosition = min(pending.count, provenance == nil ? 0 : (streams.isEmpty ? 1 : 2))
            pending.insert(seek, at: seekPosition)
            if let merkleChunk { pending.append(merkleChunk) }
            pending.append(mdat)
        case .archival, .sidecarOnly:
            if let merkleChunk { pending.append(merkleChunk) }
            pending.append(mdat)
            seekPosition = pending.count
            pending.append(seek)
        }

        // Absolute offsets for every chunk.
        var startOffsets: [Int] = []
        var running = AESuperblockHeader.byteCount
        for chunk in pending {
            startOffsets.append(running)
            running += AEChunkFraming.totalLength(payloadLength: chunk.payload.count)
        }
        let prefixLengthBeforeRSFE = running

        guard let mdatIndex = pending.firstIndex(where: { $0.fourCC == AEFourCC.mdat }) else {
            throw AEError(code: .internalFailure, message: "Missing MDAT chunk.")
        }
        let mdatStart = startOffsets[mdatIndex]
        let mdatPayloadStart = mdatStart + AEChunkHeader.headerByteCount

        // Packet byte offsets for the seek table.
        var seekEntries: [AESeekEntry] = []
        seekEntries.reserveCapacity(packets.count)
        var packetOffset = mdatPayloadStart + 4
        let rates = Dictionary(uniqueKeysWithValues: streams.map { ($0.streamID, $0.format.sampleRate) })
        for packet in packets {
            let rate = rates[packet.streamID] ?? 48_000
            let tick = AESuperclock.ticks(
                frames: Int64(clamping: packet.sampleStart),
                sampleRate: rate
            )
            seekEntries.append(AESeekEntry(
                tick: tick,
                sampleFrame: packet.sampleStart,
                byteOffset: UInt64(packetOffset),
                streamID: packet.streamID
            ))
            guard packetOffset <= Int.max - 18 - packet.data.count else {
                throw .limit("Packet offsets overflow.")
            }
            packetOffset += 18 + packet.data.count
        }

        // The index excludes SEEK itself, and later RSFE/FOOT chunks.
        var chunkIndex: [AEChunkIndexEntry] = []
        chunkIndex.reserveCapacity(pending.count - 1)
        for (index, chunk) in pending.enumerated() where chunk.fourCC != AEFourCC.seek {
            chunkIndex.append(AEChunkIndexEntry(
                fourCC: chunk.fourCC,
                byteOffset: UInt64(startOffsets[index]),
                totalLength: UInt64(AEChunkFraming.totalLength(payloadLength: chunk.payload.count)),
                sequenceID: UInt32(index)
            ))
        }
        let finalSeekPayload = try AEChunkCodec.encodeSeekTable(chunkIndex: chunkIndex, seekEntries: seekEntries)
        guard finalSeekPayload.count == seekPayloadSize else {
            throw AEError(
                code: .internalFailure,
                message: "SEEK size drift (\(finalSeekPayload.count) != \(seekPayloadSize))."
            )
        }
        pending[seekPosition].payload = finalSeekPayload

        let durationTicks = durationTicks(packetRates: rates)
        let header = makeHeader(
            durationTicks: durationTicks,
            tocOffset: UInt64(startOffsets[seekPosition])
        )

        var file = header.encoded()
        for (index, chunk) in pending.enumerated() {
            file.append(try chunk.serialized(sequenceID: UInt32(index), at: startOffsets[index]))
        }
        guard file.count == prefixLengthBeforeRSFE else {
            throw AEError(code: .internalFailure, message: "Container prefix length drifted.")
        }

        if fecParityShardCount > 0, file.count > 0 {
            let region = try AERSFECodec.protect(
                data: file,
                parityShardCount: min(fecParityShardCount, 254),
                rangeStart: 0
            )
            let rsfe = PendingChunk(
                fourCC: AEFourCC.rsfe,
                flags: [.fecProtected],
                payload: region.encoded()
            )
            file.append(try rsfe.serialized(sequenceID: UInt32(pending.count), at: file.count))
        }

        // Footer digest covers every byte before the FOOT chunk.
        let digest = AESHA256.digest(file)
        let footPayloadLength = 48
        let footTotal = AEChunkFraming.totalLength(payloadLength: footPayloadLength)
        let footer = AEChunkCodec.Footer(
            totalFileSize: UInt64(file.count + footTotal),
            tocOffset: UInt64(startOffsets[seekPosition]),
            digest: digest
        )
        let foot = PendingChunk(fourCC: AEFourCC.foot, payload: AEChunkCodec.encodeFooter(footer))
        file.append(try foot.serialized(sequenceID: UInt32(pending.count + 1), at: file.count))

        guard Int64(file.count) <= AELimits.maximumContainerFileBytes else {
            throw .limit("Container exceeds \(AELimits.maximumContainerFileBytes) bytes.")
        }
        return file
    }

    /// Atomically writes the container: temp file, fsync, rename.
    public func write(to url: URL, overwrite: Bool = false) throws(AEError) {
        let data = try encoded()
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
            throw .io("Unable to stage the container write.", url: url)
        }

        let exists = FileManager.default.fileExists(atPath: url.path)
        if exists {
            guard overwrite else {
                try? FileManager.default.removeItem(at: temporary)
                throw AEError(code: .ioFailure, message: "Destination exists; pass overwrite to replace it.")
            }
            do {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
            } catch {
                try? FileManager.default.removeItem(at: temporary)
                throw .io("Unable to replace the existing container.", url: url)
            }
        } else {
            do {
                try FileManager.default.moveItem(at: temporary, to: url)
            } catch {
                try? FileManager.default.removeItem(at: temporary)
                throw .io("Unable to move the staged container into place.", url: url)
            }
        }
    }

    // MARK: Validation and metadata

    private func validate() throws(AEError) {
        guard streams.count <= AELimits.maximumStreamCount else { throw .limit("Too many streams.") }
        guard stems.count <= AELimits.maximumStemCount else { throw .limit("Too many stems.") }
        guard objects.count <= AELimits.maximumObjectCount else { throw .limit("Too many objects.") }
        var ids = Set<String>()
        for stream in streams {
            guard stream.streamID != 0 else { throw .invalid("Stream identifiers must be non-zero.") }
            guard ids.insert("\(stream.streamID)").inserted else {
                throw .invalid("Duplicate stream identifier \(stream.streamID).")
            }
            try stream.format.validated()
        }
        if layoutProfile == .sidecarOnly, !packets.isEmpty {
            throw .invalid("A sidecar container cannot contain audio packets.")
        }
        if let artwork, artwork.data.count > AELimits.maximumArtworkBytes {
            throw .limit("Artwork exceeds the cap.")
        }
        for packet in packets {
            guard streams.contains(where: { $0.streamID == packet.streamID }) else {
                throw .invalid("Packet references unknown stream \(packet.streamID).")
            }
        }
        if fecParityShardCount > 0, fecParityShardCount >= 255 {
            throw .invalid("Parity shard count must be below 255.")
        }
    }

    private func durationTicks(packetRates: [UInt16: Double]) -> UInt64 {
        var ticks: Int64 = 0
        for packet in packets {
            let rate = packetRates[packet.streamID] ?? 48_000
            let end = AESuperclock.ticks(
                frames: Int64(clamping: packet.sampleStart + UInt64(packet.frameCount)),
                sampleRate: rate
            )
            ticks = max(ticks, end)
        }
        if ticks == 0 {
            for stream in streams {
                ticks = max(ticks, Int64(clamping: stream.durationTicks))
            }
        }
        return UInt64(max(0, ticks))
    }

    private func featureFlags() -> AEFeatureFlags {
        var flags: AEFeatureFlags = []
        let codecs = Set(streams.map { $0.format.codec.uppercased() })
        if codecs.contains("AELC") { flags.insert(.losslessNative) }
        if !codecs.isDisjoint(with: ["ALAC", "FLAC", "LPCM", "WAV", "AIFF"]) { flags.insert(.compatibilityStream) }
        if !stems.isEmpty { flags.insert(.multiStem) }
        if objects.contains(where: { !$0.isEstimated }) { flags.insert(.nativeObjects) }
        if streams.contains(where: { $0.format.channelLayout.isAmbisonic }) { flags.insert(.hoaBed) }
        if acoustic != nil { flags.insert(.acousticEnvironment) }
        if !lyrics.isEmpty { flags.insert(.synchronizedLyrics) }
        if fecParityShardCount > 0 { flags.insert(.fecRecovery) }
        if includesMerkleIntegrity, !packets.isEmpty { flags.insert(.merkleIntegrity) }
        if streams.contains(where: { $0.role == .residual }) { flags.insert(.masteringResidual) }
        if !translations.isEmpty { flags.insert(.translation) }
        if artwork != nil { flags.insert(.artwork) }
        return flags
    }

    private func provenanceSummary() -> AEProvenanceSummary {
        var summary: AEProvenanceSummary = []
        if provenance?.isLossyOrigin == true { summary.insert(.lossyOrigin) }
        if provenance?.stemsAreEstimated == true || stems.contains(where: { !$0.isNative }) { summary.insert(.estimatedStems) }
        if provenance?.objectsAreEstimated == true || objects.contains(where: \.isEstimated) { summary.insert(.estimatedObjects) }
        if provenance?.reencoded == true { summary.insert(.reencoded) }
        return summary
    }

    private func makeHeader(durationTicks: UInt64, tocOffset: UInt64) -> AESuperblockHeader {
        var flags: AEHeaderFlags = [.headerComplete, .finalized, .seekable, .hasFooter]
        if layoutProfile == .sidecarOnly { flags.remove(.seekable) }
        return AESuperblockHeader(
            layoutProfile: layoutProfile,
            featureFlags: featureFlags(),
            superclockRate: UInt64(AESuperclock.rate),
            totalDurationTicks: durationTicks,
            primaryTocOffset: tocOffset,
            provenanceSummary: provenanceSummary(),
            headerFlags: flags
        )
    }
}

// MARK: - Pending chunk

struct PendingChunk: Sendable {
    var fourCC: String
    var flags: AEChunkFlags = []
    var payload: Data

    var totalLength: Int { AEChunkFraming.totalLength(payloadLength: payload.count) }

    func serialized(sequenceID: UInt32, at offset: Int) throws(AEError) -> Data {
        try AEFourCC.validate(fourCC)
        guard payload.count <= AELimits.maximumChunkPayloadBytes else {
            throw .limit("Chunk \(fourCC) payload exceeds the cap.")
        }
        guard offset % 8 == 0 else {
            throw AEError(code: .internalFailure, message: "Chunk \(fourCC) is not 8-byte aligned.")
        }
        var writer = AEBinaryWriter(capacity: totalLength)
        writer.writeFourCC(fourCC)
        writer.writeUInt32(flags.rawValue)
        writer.writeUInt64(UInt64(payload.count))
        writer.writeUInt32(sequenceID)
        writer.write(payload)
        writer.appendZeros(AEChunkFraming.paddingLength(payloadLength: payload.count))
        let crc = AECRC32C.chunk(
            fourCC: fourCC,
            flags: flags,
            payloadLength: UInt64(payload.count),
            sequenceID: sequenceID,
            payload: payload
        )
        writer.writeUInt32(crc)
        guard writer.count == totalLength else {
            throw AEError(code: .internalFailure, message: "Chunk \(fourCC) framing drifted.")
        }
        return writer.data
    }
}
