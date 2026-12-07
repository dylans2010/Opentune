import Foundation
import AEFoundation

// MARK: - Sanitizer

/// Inspects and canonicalizes untrusted containers.
public enum AEContainerSanitizer {
    public enum IssueKind: String, Codable, Sendable, Hashable {
        case badMagic
        case badHeaderCRC
        case truncatedChunk
        case chunkCRCMismatch
        case nonZeroPadding
        case unknownCriticalChunk
        case unknownAncillaryChunk
        case footerMismatch
        case trailingBytes
        case duplicateChunk
        case oversized
    }

    public struct Issue: Codable, Sendable, Hashable {
        public var kind: IssueKind
        public var offset: Int
        public var message: String

        public init(kind: IssueKind, offset: Int, message: String) {
            self.kind = kind
            self.offset = offset
            self.message = message
        }
    }

    public struct Report: Codable, Sendable, Hashable {
        public var issues: [Issue]
        public var chunkCount: Int
        public var isStructurallyValid: Bool
        public var isFullyValid: Bool
        public var totalBytes: Int
        public var hasFooter: Bool

        public init(
            issues: [Issue],
            chunkCount: Int,
            isStructurallyValid: Bool,
            isFullyValid: Bool,
            totalBytes: Int,
            hasFooter: Bool
        ) {
            self.issues = issues
            self.chunkCount = chunkCount
            self.isStructurallyValid = isStructurallyValid
            self.isFullyValid = isFullyValid
            self.totalBytes = totalBytes
            self.hasFooter = hasFooter
        }
    }

    /// Full structural and CRC audit without trusting any length field.
    public static func inspect(_ data: Data) -> Report {
        var issues: [Issue] = []
        guard data.count >= AESuperblockHeader.byteCount else {
            return Report(
                issues: [Issue(kind: .truncatedChunk, offset: 0, message: "Shorter than a superblock.")],
                chunkCount: 0,
                isStructurallyValid: false,
                isFullyValid: false,
                totalBytes: data.count,
                hasFooter: false
            )
        }
        if (try? AESuperblockHeader.decode(from: data)) == nil {
            let magicOK = data.count >= 8 && Array(data.prefix(8)) == AESuperblockHeader.magic
            issues.append(Issue(
                kind: magicOK ? .badHeaderCRC : .badMagic,
                offset: 0,
                message: "Superblock validation failed."
            ))
        }

        let headerRecords = Dictionary(
            AEContainerScanner.scanChunkHeaders(in: data).map { ($0.offset, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var offset = AESuperblockHeader.byteCount
        var chunkCount = 0
        var seen = Set<String>()
        var hasFooter = false
        while offset + AEChunkHeader.headerByteCount <= data.count {
            guard let chunk = try? AEContainerScanner.scanChunk(in: data, at: offset, verifyCRC: true) else {
                // Distinguish a framing failure from a CRC failure by scanning the header alone.
                let record = headerRecords[offset]
                if record == nil {
                    issues.append(Issue(
                        kind: .truncatedChunk,
                        offset: offset,
                        message: "Chunk header or payload runs past the end of the file."
                    ))
                    break
                }
                let recomputed = AECRC32C.chunk(
                    fourCC: record!.fourCC,
                    flags: record!.flags,
                    payloadLength: record!.payloadLength,
                    sequenceID: record!.sequenceID,
                    payload: Data(data[(data.startIndex + offset + AEChunkHeader.headerByteCount)..<(data.startIndex + offset + AEChunkHeader.headerByteCount + Int(record!.payloadLength))])
                )
                let paddingStart = offset + AEChunkHeader.headerByteCount + Int(record!.payloadLength)
                let crcOffset = paddingStart + AEChunkFraming.paddingLength(payloadLength: Int(record!.payloadLength))
                var storedCRC = UInt32.max
                if crcOffset + 4 <= data.count, var crcReader = try? AEBinaryReader(data: data, offset: crcOffset) {
                    storedCRC = (try? crcReader.readUInt32()) ?? UInt32.max
                }
                if storedCRC == recomputed {
                    issues.append(Issue(
                        kind: .nonZeroPadding,
                        offset: offset,
                        message: "Chunk \(record!.fourCC) has invalid padding."
                    ))
                } else {
                    issues.append(Issue(
                        kind: .chunkCRCMismatch,
                        offset: offset,
                        message: "Chunk \(record!.fourCC) CRC mismatch (computed 0x\(String(recomputed, radix: 16)))."
                    ))
                }
                offset += record!.totalLength
                chunkCount += 1
                continue
            }

            chunkCount += 1
            if !seen.insert(chunk.fourCC).inserted, AEFourCC.isCritical(chunk.fourCC) {
                issues.append(Issue(
                    kind: .duplicateChunk,
                    offset: chunk.offset,
                    message: "Duplicate critical chunk \(chunk.fourCC)."
                ))
            }
            if !AEFourCC.isKnown(chunk.fourCC) {
                issues.append(Issue(
                    kind: chunk.flags.contains(.critical) ? .unknownCriticalChunk : .unknownAncillaryChunk,
                    offset: chunk.offset,
                    message: "Unknown chunk \(chunk.fourCC)."
                ))
            }
            let padding = AEChunkFraming.paddingLength(payloadLength: Int(chunk.payloadLength))
            if padding > 0 {
                let paddingStart = chunk.offset + AEChunkHeader.headerByteCount + Int(chunk.payloadLength)
                for index in 0..<padding where data[data.startIndex + paddingStart + index] != 0 {
                    issues.append(Issue(
                        kind: .nonZeroPadding,
                        offset: paddingStart,
                        message: "Non-zero padding in \(chunk.fourCC)."
                    ))
                    break
                }
            }
            if chunk.fourCC == AEFourCC.foot { hasFooter = true }
            offset = chunk.offset + chunk.totalLength
            if chunk.fourCC == AEFourCC.foot { break }
        }

        if offset < data.count {
            let trailing = Data(data[(data.startIndex + offset)...])
            if !trailing.allSatisfy({ $0 == 0 }) {
                issues.append(Issue(kind: .trailingBytes, offset: offset, message: "Trailing bytes after the last chunk."))
            }
        }

        let hasFatal = issues.contains { issue in
            switch issue.kind {
            case .badMagic, .badHeaderCRC, .truncatedChunk, .unknownCriticalChunk: true
            default: false
            }
        }
        return Report(
            issues: issues,
            chunkCount: chunkCount,
            isStructurallyValid: !hasFatal,
            isFullyValid: issues.isEmpty,
            totalBytes: data.count,
            hasFooter: hasFooter
        )
    }

    /// Rebuilds a canonical container from the decoded model, dropping unknown chunks and
    /// recomputing all CRCs, digests and offsets. Throws if the source is not decodable.
    public static func sanitized(_ data: Data, includeMerkle: Bool = true) throws(AEError) -> Data {
        let reader: AEContainerReader
        do {
            reader = try AEContainerReader(data: data)
        } catch let error as AEError {
            throw error
        } catch {
            throw AEError(code: .malformedContainer, message: "Container could not be decoded.")
        }
        let contents = reader.contents
        var writer = AEContainerWriter(
            layoutProfile: contents.header.layoutProfile,
            provenance: contents.provenance,
            streams: contents.streams,
            stems: contents.stems,
            objects: contents.objects,
            automation: contents.automation,
            acoustic: contents.acoustic,
            loudness: contents.loudness,
            analysis: contents.analysis,
            transition: contents.transition,
            lyrics: contents.lyrics,
            translations: contents.translations,
            artwork: contents.artwork,
            metadata: contents.metadata,
            includesMerkleIntegrity: includeMerkle,
            fecParityShardCount: 0
        )
        try writer.addPackets(contents.packets)
        return try writer.encoded()
    }

    /// Attempts Reed-Solomon recovery of a damaged container using its RSFE chunk.
    ///
    /// Returns the repaired bytes plus the byte ranges that had to be reconstructed. Recovery is
    /// only possible when the RSFE chunk itself is intact and the number of damaged shards does not
    /// exceed its parity count.
    public static func repair(_ data: Data) throws(AEError) -> (data: Data, repairedRanges: [Range<Int>]) {
        let records = AEContainerScanner.scanChunkHeaders(in: data)
        guard let rsfeRecord = records.first(where: { $0.fourCC == AEFourCC.rsfe }) else {
            throw AEError(code: .capabilityUnavailable, message: "Container has no RSFE parity to repair it.")
        }
        guard rsfeRecord.offset + rsfeRecord.totalLength <= data.count else {
            throw .malformed("RSFE chunk is truncated.")
        }
        let rsfePayload = Data(data[
            (data.startIndex + rsfeRecord.offset + AEChunkHeader.headerByteCount)
                ..< (data.startIndex + rsfeRecord.offset + AEChunkHeader.headerByteCount + Int(rsfeRecord.payloadLength))
        ])
        let region = try AERSFEProtectedRegion.decode(rsfePayload)
        let rangeStart = Int(region.rangeStart)
        let rangeLength = Int(region.rangeLength)
        guard rangeStart >= 0, rangeLength > 0, rangeStart <= data.count, rangeLength <= data.count - rangeStart else {
            throw .malformed("RSFE protected range lies outside the file.")
        }
        let regionData = Data(data[(data.startIndex + rangeStart)..<(data.startIndex + rangeStart + rangeLength)])

        // Locate chunk-level CRC failures and mark the shards that overlap them as erasures.
        var damaged: [Range<Int>] = []
        for record in records where record.offset >= rangeStart && record.offset < rangeStart + rangeLength {
            let payloadStart = record.offset + AEChunkHeader.headerByteCount
            let payloadEnd = payloadStart + Int(record.payloadLength)
            guard payloadEnd <= data.count else {
                damaged.append(record.offset..<min(data.count, record.offset + record.totalLength))
                continue
            }
            let payload = Data(data[(data.startIndex + payloadStart)..<(data.startIndex + payloadEnd)])
            let computed = AECRC32C.chunk(
                fourCC: record.fourCC,
                flags: record.flags,
                payloadLength: record.payloadLength,
                sequenceID: record.sequenceID,
                payload: payload
            )
            let crcOffset = payloadStart + Int(record.payloadLength)
                + AEChunkFraming.paddingLength(payloadLength: Int(record.payloadLength))
            guard crcOffset + 4 <= data.count else {
                damaged.append(record.offset..<min(data.count, record.offset + record.totalLength))
                continue
            }
            var crcReader = try AEBinaryReader(data: data, offset: crcOffset)
            let stored = try crcReader.readUInt32()
            if stored != computed {
                damaged.append(record.offset..<min(data.count, record.offset + record.totalLength))
            }
        }

        let dataShardCount = Int(region.dataShardCount)
        let parityCount = Int(region.parityShardCount)
        let shardSize = Int(region.shardSize)
        guard regionRangeIsConsistent(rangeLength: regionData.count, dataShards: dataShardCount, shardSize: shardSize) else {
            throw .malformed("RSFE geometry does not match the protected range.")
        }
        var shards: [Data?] = []
        shards.reserveCapacity(dataShardCount + parityCount)
        for index in 0..<dataShardCount {
            let start = index * shardSize
            let end = min(start + shardSize, regionData.count)
            var shard = regionData.subdata(in: start..<end)
            if shard.count < shardSize { shard.append(Data(count: shardSize - shard.count)) }
            let isDamaged = damaged.contains { range in
                range.lowerBound < rangeStart + end && range.upperBound > rangeStart + start
            }
            shards.append(isDamaged ? nil : shard)
        }
        for index in 0..<parityCount {
            let start = index * shardSize
            let end = start + shardSize
            guard end <= region.parity.count else {
                throw .malformed("RSFE parity is truncated.")
            }
            shards.append(region.parity.subdata(in: start..<end))
        }

        let recovered = try AERSFECodec.recover(shards: shards, region: region)
        guard recovered.count == regionData.count else {
            throw .malformed("Recovered range length differs from the declaration.")
        }
        guard recovered != regionData || damaged.isEmpty else {
            throw AEError(code: .verificationFailed, message: "Recovery did not change the damaged range.")
        }

        var repaired = data
        repaired.replaceSubrange(
            (repaired.startIndex + rangeStart)..<(repaired.startIndex + rangeStart + rangeLength),
            with: recovered
        )
        // Verify the repaired container before returning it.
        _ = try AEContainerReader(data: repaired, verifyMerkle: false)
        return (repaired, damaged.map { ($0.lowerBound - rangeStart)..<($0.upperBound - rangeStart) })
    }

    private static func regionRangeIsConsistent(rangeLength: Int, dataShards: Int, shardSize: Int) -> Bool {
        guard dataShards > 0, shardSize > 0 else { return false }
        let capacity = dataShards * shardSize
        return rangeLength > capacity - shardSize && rangeLength <= capacity
    }
}
