import XCTest
import Foundation
import AEFoundation
@testable import AEFormat

final class AEFormatTests: XCTestCase {

    // MARK: Fixtures

    private func makeStream(id: UInt16 = 1, codec: String = "AELC", role: AEStreamRole = .master) -> AEStreamInfo {
        AEStreamInfo(
            streamID: id,
            role: role,
            name: "Stream \(id)",
            format: AEAudioFormat(
                sampleRate: 48_000,
                sampleFormat: .int24,
                channelLayout: .stereo,
                codec: codec
            ),
            preRollFrames: 2112,
            frameCount: 48_000
        )
    }

    private func makeProvenance() -> AESourceProvenance {
        AESourceProvenance(
            sourceContainer: "wav",
            sourceCodec: "LPCM",
            bitrateKbps: 1_411,
            sampleRate: 48_000,
            bitDepth: 24,
            channelCount: 2,
            channelLayout: "stereo",
            encodedBy: "AELC v1 encoder",
            sourceDigest: String(repeating: "ab", count: 32),
            isLossyOrigin: false,
            isNativeContainer: true,
            stemsAreEstimated: false,
            objectsAreEstimated: true,
            reencoded: true,
            notes: ["Studio master", "24-bit source"]
        )
    }

    private func makeWriter(layout: AELayoutProfile = .streamable, fecParity: Int = 0) throws -> AEContainerWriter {
        let streams = [makeStream(), makeStream(id: 2, codec: "ALAC", role: .stem)]
        var writer = AEContainerWriter(
            layoutProfile: layout,
            provenance: makeProvenance(),
            streams: streams,
            stems: [
                AEStemDescriptor(
                    id: 1,
                    role: "Vocals",
                    name: "Lead Vocal",
                    streamID: 2,
                    defaultGainDB: -2.5,
                    azimuthDegrees: 10,
                    isNative: false,
                    modelVersion: "opentune.stems.v2"
                ),
            ],
            objects: [
                AESpatialObjectDescriptor(
                    objectID: 7,
                    streamID: 1,
                    name: "Guitar",
                    priority: 200,
                    azimuthDegrees: -30,
                    elevationDegrees: 12,
                    distanceMeters: 2.5,
                    gainDB: -3,
                    maximumSpreadDegrees: 45
                ),
            ],
            automation: [
                AEObjectAutomation(objectID: 7, keyframes: [
                    AEObjectKeyframe(tick: 0, azimuthDegrees: 0, elevationDegrees: 0),
                    AEObjectKeyframe(tick: 282_240_000, azimuthDegrees: 90, elevationDegrees: 15, curve: .slerp),
                ]),
            ],
            acoustic: AEAcousticEnvironment(
                preset: "concert",
                rt60OctaveBands: [1.8, 1.7, 1.6, 1.4, 1.2, 0.9, 0.6, 0.4],
                brirReference: "concert-hall-a"
            ),
            loudness: AELoudnessDescriptor(
                integratedLUFS: -9.4,
                loudnessRangeLU: 6.2,
                truePeakDBTP: -0.8,
                samplePeakDBFS: -1.0,
                channelTruePeaksDBTP: [-0.8, -1.1],
                shortTermEnvelope: [-10, -9.5, -9.2]
            ),
            analysis: AEAnalysisPayload(
                integratedLUFS: -9.4,
                truePeakDBTP: -0.8,
                bpm: 128,
                beatConfidence: 0.93,
                musicalKey: "A minor",
                camelotCode: "8A",
                tuningCents: -3.2,
                stereoCorrelation: 0.42,
                beats: [0, 11_025_000, 22_050_000],
                downbeats: [0],
                sections: [
                    AEAnalysisSection(label: "Intro", startTicks: 0, endTicks: 11_025_000, confidence: 0.8),
                    AEAnalysisSection(label: "Segment 2", startTicks: 11_025_000, endTicks: 22_050_000, confidence: 0.2),
                ],
                cuePoints: AEDJCuePoints(mixInTick: 5_512_500, mixOutTick: 20_000_000, vocalEnterTick: 6_000_000),
                chromaMean: [0.1, 0.2, 0.3],
                mfccMean: [1, 2, 3, 4],
                fingerprint: [1, 2, 3, 4, 5]
            ),
            transition: AETransitionCueDescriptor(
                mixInTick: 5_512_500,
                mixOutTick: 20_000_000,
                vocalMaskIntervals: [6_000_000, 9_000_000],
                loopableBars: 8,
                isGaplessBoundary: true,
                energyCurve: [0.2, 0.5, 0.9]
            ),
            lyrics: [
                AETimedLyricLine(text: "First line", startTicks: 1_000, endTicks: 2_000),
                AETimedLyricLine(text: "Second line", startTicks: 3_000, locale: "en-US"),
            ],
            translations: ["fr-FR": [AETimedLyricLine(text: "Première ligne", startTicks: 1_000)]],
            artwork: AEArtworkDescriptor(mimeType: "image/jpeg", pixelWidth: 600, pixelHeight: 600, data: Data([0xFF, 0xD8, 0xFF, 0x01])),
            metadata: [
                "musicbrainz.recording": .string("abc-123"),
                "track.gain": .number(-9.4),
                "source.channels": .integer(2),
                "embedded.blob": .data(Data([1, 2, 3])),
            ],
            includesMerkleIntegrity: true,
            fecParityShardCount: fecParity
        )
        for index in 0..<3 {
            try writer.addPacket(AEAudioPacket(
                streamID: 1,
                sampleStart: UInt64(index * 16_000),
                frameCount: 16_000,
                data: Data((0..<64).map { UInt8(($0 + index) % 251) })
            ))
        }
        return writer
    }

    private func makeMinimalContainer(extraChunks: [Data]) throws -> Data {
        let header = AESuperblockHeader(
            layoutProfile: .streamable,
            headerFlags: [.headerComplete, .finalized]
        )
        var file = header.encoded()
        for chunk in extraChunks { file.append(chunk) }
        return file
    }

    private func makeChunk(fourCC: String, payload: Data, flags: AEChunkFlags = []) -> Data {
        var writer = AEBinaryWriter()
        writer.writeFourCC(fourCC)
        writer.writeUInt32(flags.rawValue)
        writer.writeUInt64(UInt64(payload.count))
        writer.writeUInt32(0)
        writer.write(payload)
        let unpadded = AEChunkHeader.headerByteCount + payload.count + 4
        let padding = (8 - (unpadded % 8)) % 8
        writer.appendZeros(padding)
        let crc = AECRC32C.chunk(
            fourCC: fourCC,
            flags: flags,
            payloadLength: UInt64(payload.count),
            sequenceID: 0,
            payload: payload
        )
        writer.writeUInt32(crc)
        return writer.data
    }

    // MARK: Superblock

    func testSuperblockByteLayout() throws {
        let header = AESuperblockHeader(
            layoutProfile: .archival,
            featureFlags: [.losslessNative, .multiStem, .fecRecovery],
            totalDurationTicks: 0x0102_0304_0506_0708,
            primaryTocOffset: 0x1112_1314_1516_1718,
            provenanceSummary: [.lossyOrigin, .reencoded],
            headerFlags: [.headerComplete, .finalized, .seekable, .hasFooter]
        )
        let data = header.encoded()
        XCTAssertEqual(data.count, 64)
        XCTAssertEqual(Array(data.prefix(8)), AESuperblockHeader.magic)

        func uint16(_ offset: Int) -> UInt16 {
            UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
        }
        func uint32(_ offset: Int) -> UInt32 {
            UInt32(data[offset]) | UInt32(data[offset + 1]) << 8
                | UInt32(data[offset + 2]) << 16 | UInt32(data[offset + 3]) << 24
        }
        func uint64(_ offset: Int) -> UInt64 {
            var value: UInt64 = 0
            for index in 0..<8 { value |= UInt64(data[offset + index]) << UInt64(index * 8) }
            return value
        }

        XCTAssertEqual(uint16(0x08), 1)
        XCTAssertEqual(uint16(0x0A), 0)
        XCTAssertEqual(uint32(0x0C), 2)
        XCTAssertEqual(uint64(0x10), AEFeatureFlags.losslessNative.rawValue | AEFeatureFlags.multiStem.rawValue | AEFeatureFlags.fecRecovery.rawValue)
        XCTAssertEqual(uint64(0x18), UInt64(AESuperclock.rate))
        XCTAssertEqual(uint64(0x20), 0x0102_0304_0506_0708)
        XCTAssertEqual(uint64(0x28), 0x1112_1314_1516_1718)
        XCTAssertEqual(uint32(0x30), AEProvenanceSummary.lossyOrigin.rawValue | AEProvenanceSummary.reencoded.rawValue)
        XCTAssertEqual(uint32(0x34), 0b1111)
        XCTAssertEqual(uint32(0x38), 0)
        XCTAssertEqual(uint32(0x3C), AECRC32C.checksum(Data(data.prefix(0x3C))))

        let decoded = try AESuperblockHeader.decode(from: data)
        XCTAssertEqual(decoded.layoutProfile, .archival)
        XCTAssertEqual(decoded.totalDurationTicks, 0x0102_0304_0506_0708)
        XCTAssertEqual(decoded.primaryTocOffset, 0x1112_1314_1516_1718)
    }

    func testSuperblockRejections() throws {
        var data = AESuperblockHeader().encoded()
        data[0x0C] ^= 0x01
        XCTAssertThrowsError(try AESuperblockHeader.decode(from: data)) { error in
            XCTAssertEqual((error as? AEError)?.code, .integrityFailure)
        }

        var badMagic = Data(AESuperblockHeader().encoded())
        badMagic[0] = 0x00
        XCTAssertThrowsError(try AESuperblockHeader.decode(from: badMagic))

        // Recompute the CRC after tampering so the deeper validation is exercised.
        var reserved = Data(AESuperblockHeader().encoded())
        reserved[0x38] = 0x01
        let crc = AECRC32C.checksum(Data(reserved.prefix(0x3C)))
        for index in 0..<4 { reserved[0x3C + index] = UInt8((crc >> UInt32(index * 8)) & 0xFF) }
        XCTAssertThrowsError(try AESuperblockHeader.decode(from: reserved)) { error in
            XCTAssertEqual((error as? AEError)?.code, .malformedContainer)
        }

        var version = Data(AESuperblockHeader().encoded())
        version[0x08] = 2
        let versionCRC = AECRC32C.checksum(Data(version.prefix(0x3C)))
        for index in 0..<4 { version[0x3C + index] = UInt8((versionCRC >> UInt32(index * 8)) & 0xFF) }
        XCTAssertThrowsError(try AESuperblockHeader.decode(from: version)) { error in
            XCTAssertEqual((error as? AEError)?.code, .unsupportedFormat)
        }
    }

    // MARK: Round trip

    func testFullContainerRoundTrip() throws {
        let writer = try makeWriter()
        let data = try writer.encoded()
        XCTAssertEqual(data.count % 8, 0)

        let reader = try AEContainerReader(data: data)
        let contents = reader.contents
        XCTAssertEqual(contents.header.layoutProfile, .streamable)
        XCTAssertEqual(contents.streams.count, 2)
        XCTAssertEqual(contents.streams[1].format.codec, "ALAC")
        XCTAssertEqual(contents.stems.count, 1)
        XCTAssertEqual(contents.stems[0].name, "Lead Vocal")
        XCTAssertFalse(contents.stems[0].isNative)
        XCTAssertEqual(contents.objects.first?.objectID, 7)
        XCTAssertEqual(contents.objects.first?.priority, 200)
        XCTAssertEqual(contents.automation.first?.keyframes.count, 2)
        XCTAssertEqual(contents.automation.first?.keyframes[1].curve, .slerp)
        XCTAssertEqual(contents.acoustic?.preset, "concert")
        XCTAssertEqual(contents.loudness?.integratedLUFS ?? 0, -9.4, accuracy: 0.001)
        XCTAssertEqual(contents.analysis?.bpm, 128)
        XCTAssertEqual(contents.analysis?.sections.count, 2)
        XCTAssertEqual(contents.analysis?.cuePoints.mixInTick, 5_512_500)
        XCTAssertEqual(contents.transition?.loopableBars, 8)
        XCTAssertTrue(contents.transition?.isGaplessBoundary ?? false)
        XCTAssertEqual(contents.lyrics.map(\.text), ["First line", "Second line"])
        XCTAssertEqual(contents.lyrics[0].endTicks, 2_000)
        XCTAssertEqual(contents.translations["fr-FR"]?.first?.text, "Première ligne")
        XCTAssertEqual(contents.artwork?.mimeType, "image/jpeg")
        XCTAssertEqual(contents.metadata["musicbrainz.recording"], .string("abc-123"))
        XCTAssertEqual(contents.metadata["track.gain"], .number(-9.4))
        XCTAssertEqual(contents.metadata["source.channels"], .integer(2))
        XCTAssertEqual(contents.metadata["embedded.blob"], .data(Data([1, 2, 3])))
        XCTAssertEqual(contents.packets.count, 3)
        XCTAssertTrue(contents.merkleVerified)
        XCTAssertTrue(contents.hasFooter)
        XCTAssertTrue(contents.header.featureFlags.contains(.multiStem))
        XCTAssertTrue(contents.header.provenanceSummary.contains(.estimatedObjects))
        XCTAssertTrue(contents.provenance?.reencoded ?? false)
        XCTAssertEqual(contents.header.totalDurationTicks, UInt64(AESuperclock.rate))
        XCTAssertTrue(contents.chunkIndex.contains { $0.fourCC == AEFourCC.mdat })
    }

    func testArchivalLayoutPlacesTOCAtTail() throws {
        let archival = try makeWriter(layout: .archival).encoded()
        let reader = try AEContainerReader(data: archival)
        let mdat = try XCTUnwrap(reader.contents.chunkIndex.first { $0.fourCC == AEFourCC.mdat })
        let seek = try XCTUnwrap(reader.contents.chunkIndex.first { $0.fourCC == AEFourCC.seek })
        XCTAssertGreaterThan(seek.byteOffset, mdat.byteOffset)

        let streamable = try makeWriter(layout: .streamable).encoded()
        let streamReader = try AEContainerReader(data: streamable)
        let streamMDAT = try XCTUnwrap(streamReader.contents.chunkIndex.first { $0.fourCC == AEFourCC.mdat })
        let streamSeek = try XCTUnwrap(streamReader.contents.chunkIndex.first { $0.fourCC == AEFourCC.seek })
        XCTAssertLessThan(streamSeek.byteOffset, streamMDAT.byteOffset)
    }

    func testSeekLookups() throws {
        let reader = try AEContainerReader(data: try makeWriter().encoded())
        XCTAssertEqual(reader.contents.seekTable.count, 3)

        XCTAssertNil(reader.seekEntry(forTick: -1))
        let first = try XCTUnwrap(reader.seekEntry(forTick: 0))
        XCTAssertEqual(first.sampleFrame, 0)
        let mid = try XCTUnwrap(reader.seekEntry(forTick: 200_000_000))
        XCTAssertEqual(mid.streamID, 1)
        XCTAssertEqual(mid.sampleFrame, 32_000)
        let exact = try XCTUnwrap(reader.seekEntry(forTick: 94_080_000))
        XCTAssertEqual(exact.sampleFrame, 16_000)

        let packet = try XCTUnwrap(reader.packet(forStream: 1, frame: 20_000))
        XCTAssertEqual(packet.sampleStart, 16_000)
        XCTAssertNil(reader.packet(forStream: 2, frame: 0))
    }

    // MARK: Framing and validation

    func testUnknownAncillaryIsSkippedAndCriticalIsRejected() throws {
        let ancillary = makeChunk(fourCC: "zxcv", payload: Data([1, 2, 3]))
        let valid = try makeMinimalContainer(extraChunks: [ancillary])
        let reader = try AEContainerReader(data: valid)
        XCTAssertEqual(reader.contents.unknownChunks, ["zxcv"])

        let critical = makeChunk(fourCC: "ZWQX", payload: Data([1, 2, 3]), flags: .critical)
        let rejected = try makeMinimalContainer(extraChunks: [critical])
        XCTAssertThrowsError(try AEContainerReader(data: rejected)) { error in
            XCTAssertEqual((error as? AEError)?.code, .unsupportedFormat)
        }
    }

    func testEveryTruncatedPrefixFailsCleanly() throws {
        let data = try makeWriter(fecParity: 2).encoded()
        for length in 0..<data.count {
            let prefix = data.prefix(length)
            XCTAssertThrowsError(try AEContainerReader(data: Data(prefix)), "prefix \(length) should fail") { error in
                XCTAssertTrue(error is AEError, "prefix \(length) threw a non-AEError")
            }
        }
        XCTAssertNoThrow(try AEContainerReader(data: data))
    }

    func testFlippedBitFailsCRC() throws {
        var data = try makeWriter().encoded()
        // Flip a byte inside the MDAT payload, not the footer.
        let mdatOffset = try XCTUnwrap(
            (try AEContainerReader(data: data)).contents.chunkIndex.first { $0.fourCC == AEFourCC.mdat }?.byteOffset
        )
        data[Int(mdatOffset) + 30] ^= 0x40
        XCTAssertThrowsError(try AEContainerReader(data: data)) { error in
            XCTAssertEqual((error as? AEError)?.code, .integrityFailure)
        }
    }

    func testDuplicateCriticalAndPaddingAudit() throws {
        let valid = try makeWriter().encoded()
        let report = AEContainerSanitizer.inspect(valid)
        XCTAssertTrue(report.isFullyValid)
        XCTAssertEqual(report.chunkCount, (try AEContainerReader(data: valid)).contents.chunkIndex.count)

        var broken = try makeWriter().encoded()
        broken[70] = 0xFF
        let brokenReport = AEContainerSanitizer.inspect(broken)
        XCTAssertFalse(brokenReport.isFullyValid)
    }

    // MARK: Merkle

    func testMerkleTamperDetection() throws {
        let payloads = [Data([1, 2, 3]), Data([4, 5, 6]), Data([7, 8, 9]), Data([10])]
        let tree = AEMerkleTree.build(packetData: payloads)
        let encoded = try AEMerkleChunkVerifier.encode(tree)
        let decoded = try AEMerkleChunkVerifier.decode(encoded)
        XCTAssertEqual(decoded.root, tree.root)
        XCTAssertNil(AEMerkleChunkVerifier.verify(packetData: payloads, tree: decoded))

        XCTAssertEqual(
            AEMerkleChunkVerifier.verify(packetData: [payloads[0], Data([99]), payloads[2], payloads[3]], tree: decoded),
            1
        )

        var tampered = encoded
        tampered[40] ^= 0xFF
        XCTAssertThrowsError(try AEMerkleChunkVerifier.decode(tampered))

        var rootTampered = encoded
        rootTampered[10] ^= 0x01
        XCTAssertThrowsError(try AEMerkleChunkVerifier.decode(rootTampered))
    }

    // MARK: Reed-Solomon

    func testReedSolomonRecoversUpToParityCountShards() throws {
        let source = Data((0..<20_000).map { UInt8(($0 * 31) % 251) })
        let region = try AERSFECodec.protect(data: source, parityShardCount: 4, rangeStart: 0, preferredShardSize: 1024)
        XCTAssertEqual(region.dataShardCount, 20)

        var shards: [Data?] = []
        for index in 0..<Int(region.dataShardCount) {
            let start = index * Int(region.shardSize)
            let end = min(start + Int(region.shardSize), source.count)
            var shard = source.subdata(in: start..<end)
            if shard.count < Int(region.shardSize) {
                shard.append(Data(count: Int(region.shardSize) - shard.count))
            }
            shards.append(shard)
        }
        for index in 0..<Int(region.parityShardCount) {
            let start = index * Int(region.shardSize)
            shards.append(region.parity.subdata(in: start..<(start + Int(region.shardSize))))
        }

        // Drop three data shards and one parity shard.
        shards[2] = nil
        shards[7] = nil
        shards[19] = nil
        shards[22] = nil
        let recovered = try AERSFECodec.recover(shards: shards, region: region)
        XCTAssertEqual(recovered, source)

        // Five erasures exceeds the four parity shards.
        var tooMany: [Data?] = shards
        tooMany[0] = nil
        tooMany[5] = nil
        XCTAssertThrowsError(try AERSFECodec.recover(shards: tooMany, region: region))
    }

    func testContainerFECRecovery() throws {
        var data = try makeWriter(fecParity: 4).encoded()
        let reader = try AEContainerReader(data: data)
        let mdat = try XCTUnwrap(reader.contents.chunkIndex.first { $0.fourCC == AEFourCC.mdat })
        // Corrupt a contiguous burst inside the MDAT payload.
        let start = Int(mdat.byteOffset) + AEChunkHeader.headerByteCount + 8
        for offset in start..<(start + 120) { data[offset] ^= 0xA5 }

        let repaired = try AEContainerSanitizer.repair(data)
        XCTAssertFalse(repaired.repairedRanges.isEmpty)
        let repairedReader = try AEContainerReader(data: repaired.data)
        XCTAssertEqual(repairedReader.contents.packets.count, 3)
    }

    // MARK: Caps

    func testArtworkAndMetadataCaps() throws {
        let oversized = AEArtworkDescriptor(
            mimeType: "image/png",
            pixelWidth: 1,
            pixelHeight: 1,
            data: Data(count: AELimits.maximumArtworkBytes + 1)
        )
        XCTAssertThrowsError(try AEChunkCodec.encodeArtwork(oversized))

        var metadata: [String: AEMetadataValue] = [:]
        for index in 0..<4_097 { metadata["key\(index)"] = .integer(Int64(index)) }
        XCTAssertThrowsError(try AEChunkCodec.encodeMetadata(metadata))
    }

    func testSidecarCodableRoundTrip() throws {
        let digest = String(repeating: "12", count: 32)
        let key = AESidecarManifest.makeInvalidationKey(contentDigest: digest, settingsDigest: String(repeating: "34", count: 32))
        let manifest = AESidecarManifest(
            contentDigest: digest,
            invalidationKey: key,
            optimizationState: .optimized,
            provenance: makeProvenance(),
            metrics: AEAnalysisMetrics(integratedLUFS: -9.4, truePeakDBTP: -0.8),
            notes: ["no re-containerization for lossy sources"]
        )
        let data = try manifest.encoded()
        let decoded = try AESidecarManifest.decode(data)
        XCTAssertEqual(decoded.contentDigest, digest)
        XCTAssertEqual(decoded.invalidationKey, key)
        XCTAssertEqual(decoded.optimizationState, .optimized)
        XCTAssertEqual(decoded.notes, manifest.notes)
        XCTAssertEqual(decoded.metrics?.integratedLUFS, -9.4)

        XCTAssertEqual(
            AESidecarManifest.makeInvalidationKey(contentDigest: digest, settingsDigest: String(repeating: "34", count: 32)),
            key
        )

        var invalid = manifest
        invalid.contentDigest = "not-a-digest"
        XCTAssertThrowsError(try invalid.encoded())
    }

    func testSanitizerRebuildsCanonically() throws {
        let writer = try makeWriter(layout: .streamable)
        let data = try writer.encoded()
        let sanitized = try AEContainerSanitizer.sanitized(data)
        let reader = try AEContainerReader(data: sanitized)
        XCTAssertEqual(reader.contents.packets.count, 3)
        XCTAssertEqual(reader.contents.stems.count, 1)
        XCTAssertEqual(reader.contents.metadata.count, 4)
        XCTAssertTrue(reader.contents.merkleVerified)
    }

    // MARK: Chunk codecs

    func testProvenanceRoundTripPreservesHonesty() throws {
        let provenance = makeProvenance()
        let decoded = try AEChunkCodec.decodeProvenance(try AEChunkCodec.encodeProvenance(provenance))
        XCTAssertEqual(decoded, provenance)
        XCTAssertFalse(decoded.isLossyOrigin)
        XCTAssertTrue(decoded.objectsAreEstimated)
        XCTAssertEqual(decoded.sourceDigest, provenance.sourceDigest)
    }

    func testLyricsRoundTripWithoutFabricatedTiming() throws {
        let lines = [
            AETimedLyricLine(text: "Hello", startTicks: 100, endTicks: 200),
            AETimedLyricLine(text: "World", startTicks: 300),
        ]
        let decoded = try AEChunkCodec.decodeLyrics(try AEChunkCodec.encodeLyrics(lines))
        XCTAssertEqual(decoded.map(\.text), ["Hello", "World"])
        XCTAssertEqual(decoded[0].endTicks, 200)
        XCTAssertNil(decoded[1].endTicks)
    }
}
