import Foundation
import AEFoundation

// MARK: - Model

struct HDF5Value: Sendable {
    var dimensions: [Int]
    var doubles: [Double]?
    var string: String?
}

struct HDF5Attribute: Sendable {
    var name: String
    var value: HDF5Value
}

struct HDF5Link: Sendable {
    var name: String
    var objectHeaderAddress: UInt64
}

enum HDF5MessageType {
    static let dataspace: UInt16 = 0x0001
    static let link: UInt16 = 0x0002
    static let datatype: UInt16 = 0x0003
    static let linkInfo: UInt16 = 0x0006
    static let layout: UInt16 = 0x0008
    static let groupInfo: UInt16 = 0x000A
    static let attribute: UInt16 = 0x000C
    static let continuation: UInt16 = 0x0010
    static let symbolTable: UInt16 = 0x0011
}

// MARK: - Reader

/// A bounds-checked reader for the HDF5 subset used by SOFA HRTF datasets.
///
/// Supported: superblock v0/v1/v2/v3, object headers v1/v2, symbol-table and link-message groups,
/// v1/v3 attributes, contiguous and compact layouts, fixed-point, floating-point and fixed-length
/// string datatypes. Anything outside that subset is rejected with a precise error instead of being
/// guessed at.
final class HDF5Reader {
    private let data: Data
    private let offsetSize: Int
    private let lengthSize: Int
    private let baseAddress: UInt64
    private let rootAddress: UInt64
    private var linkCache: [UInt64: [HDF5Link]] = [:]

    init(data: Data) throws(AEError) {
        guard data.count >= 96 else {
            throw AEError(code: .malformedContainer, message: "HDF5 file is too short for a superblock.")
        }
        let signature: [UInt8] = [0x89, 0x48, 0x44, 0x46, 0x0D, 0x0A, 0x1A, 0x0A]
        for (index, byte) in signature.enumerated() where data[data.startIndex + index] != byte {
            throw AEError(code: .malformedContainer, message: "Not an HDF5 file: bad signature.")
        }
        self.data = data
        let version = data[data.startIndex + 8]
        switch version {
        case 0, 1:
            let offsets = Int(data[data.startIndex + 13])
            let lengths = Int(data[data.startIndex + 14])
            guard (4...8).contains(offsets), (4...8).contains(lengths) else {
                throw AEError(code: .malformedContainer, message: "Unsupported HDF5 offset/length size.")
            }
            offsetSize = offsets
            lengthSize = lengths
            baseAddress = try Self.readUInt64(data: data, offset: 24, size: offsets)
            rootAddress = try Self.readUInt64(data: data, offset: 64, size: offsets)
        case 2, 3:
            let offsets = Int(data[data.startIndex + 9])
            let lengths = Int(data[data.startIndex + 10])
            guard (4...8).contains(offsets), (4...8).contains(lengths) else {
                throw AEError(code: .malformedContainer, message: "Unsupported HDF5 offset/length size.")
            }
            offsetSize = offsets
            lengthSize = lengths
            baseAddress = try Self.readUInt64(data: data, offset: 12, size: offsets)
            rootAddress = try Self.readUInt64(data: data, offset: 36, size: offsets)
        default:
            throw AEError(code: .unsupportedFormat, message: "Unsupported HDF5 superblock version \(version).")
        }
        guard rootAddress != 0, rootAddress < UInt64(data.count) else {
            throw AEError(code: .malformedContainer, message: "HDF5 root group address is out of bounds.")
        }
    }

    // MARK: Public lookup

    func dataset(at path: String) throws(AEError) -> HDF5Value {
        let address = try objectHeaderAddress(path: path)
        let messages = try messages(at: address)
        return try datasetValue(messages: messages)
    }

    func attribute(at path: String, name: String) throws(AEError) -> HDF5Value? {
        let address = try objectHeaderAddress(path: path)
        let attributes = try attributeList(at: address)
        return attributes.first { $0.name == name }?.value
    }

    func attributes(at path: String) throws(AEError) -> [HDF5Attribute] {
        try attributeList(at: objectHeaderAddress(path: path))
    }

    func objectHeaderAddress(path: String) throws(AEError) -> UInt64 {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else { return rootAddress }
        var address = rootAddress
        for component in trimmed.split(separator: "/") {
            let links = try links(at: address)
            guard let link = links.first(where: { $0.name == String(component) }) else {
                throw AEError(code: .notFound, message: "HDF5 object '\(component)' not found in '\(path)'.")
            }
            address = link.objectHeaderAddress
        }
        return address
    }

    // MARK: Low-level integers

    private func byte(_ offset: Int) throws(AEError) -> UInt8 {
        guard offset >= 0, offset < data.count else {
            throw AEError(code: .malformedContainer, message: "HDF5 read past end at \(offset).")
        }
        return data[data.startIndex + offset]
    }

    private func uint(_ offset: Int, size: Int) throws(AEError) -> UInt64 {
        guard size >= 1, size <= 8 else {
            throw AEError(code: .malformedContainer, message: "Invalid HDF5 integer size \(size).")
        }
        guard offset >= 0, offset + size <= data.count else {
            throw AEError(code: .malformedContainer, message: "HDF5 read past end at \(offset).")
        }
        var value: UInt64 = 0
        for index in 0..<size {
            value |= UInt64(try byte(offset + index)) << UInt64(index * 8)
        }
        return value
    }

    private func int(_ offset: Int, size: Int) throws(AEError) -> Int { try Int(uint(offset, size: size)) }

    private static func readUInt64(data: Data, offset: Int, size: Int) throws(AEError) -> UInt64 {
        guard size >= 1, size <= 8, offset >= 0, offset + size <= data.count else {
            throw AEError(code: .malformedContainer, message: "HDF5 superblock read past end.")
        }
        var value: UInt64 = 0
        for index in 0..<size {
            value |= UInt64(data[data.startIndex + offset + index]) << UInt64(index * 8)
        }
        return value
    }

    private func address(_ offset: Int) throws(AEError) -> UInt64 { try uint(offset, size: offsetSize) }
    private func length(_ offset: Int) throws(AEError) -> UInt64 { try uint(offset, size: lengthSize) }

    // MARK: Object headers

    private struct Message {
        var type: UInt16
        var data: [UInt8]
    }

    private func messages(at address: UInt64) throws(AEError) -> [Message] {
        let start = Int(address)
        guard start + 4 <= data.count else {
            throw AEError(code: .malformedContainer, message: "HDF5 object header address out of bounds.")
        }
        if try byte(start) == 1, start + 16 <= data.count {
            // v1: version, reserved, count, reference count, header size, padding.
            let count = Int(try uint(start + 2, size: 2))
            let size = Int(try uint(start + 8, size: 4))
            guard count <= 1_024, size >= 0, start + 16 + size <= data.count else {
                throw AEError(code: .malformedContainer, message: "Invalid HDF5 v1 object header size.")
            }
            return try parseMessages(from: start + 16, to: start + 16 + size, version: 1, expected: count)
        }

        // v2: "OHDR".
        guard start + 6 <= data.count,
              try byte(start) == 0x4F, try byte(start + 1) == 0x48,
              try byte(start + 2) == 0x44, try byte(start + 3) == 0x52,
              try byte(start + 4) == 2
        else {
            throw AEError(code: .malformedContainer, message: "Unsupported HDF5 object header version.")
        }
        let flags = try byte(start + 5)
        var cursor = start + 6
        if flags & 0x20 != 0 { cursor += 16 }
        if flags & 0x10 != 0 { cursor += 4 }
        let chunkSizeBytes = 1 << Int(flags & 0x03)
        let chunkSize = Int(try uint(cursor, size: chunkSizeBytes))
        cursor += chunkSizeBytes
        guard chunkSize >= 0, cursor + chunkSize <= data.count else {
            throw AEError(code: .malformedContainer, message: "Invalid HDF5 v2 object header chunk size.")
        }
        return try parseMessages(from: cursor, to: cursor + chunkSize, version: 2, expected: nil)
    }

    private func parseMessages(from start: Int, to end: Int, version: Int, expected: Int?) throws(AEError) -> [Message] {
        var result: [Message] = []
        var cursor = start
        var guardCount = 0
        while cursor + (version == 1 ? 8 : 4) <= end {
            guardCount += 1
            guard guardCount <= 4_096 else {
                throw AEError(code: .limitExceeded, message: "Too many HDF5 object header messages.")
            }
            let type: UInt16
            let size: Int
            if version == 1 {
                type = UInt16(try uint(cursor, size: 2))
                size = Int(try uint(cursor + 2, size: 2))
                cursor += 8
            } else {
                type = UInt16(try byte(cursor))
                size = Int(try uint(cursor + 1, size: 2))
                let flags = try byte(cursor + 3)
                cursor += 4
                if flags & 0x04 != 0 { cursor += 2 }
            }
            guard size >= 0, cursor + size <= end else {
                throw AEError(code: .malformedContainer, message: "HDF5 message \(type) overruns its header chunk.")
            }
            let payload = try bytes(from: cursor, count: size)
            cursor += size
            if type == HDF5MessageType.continuation {
                guard payload.count >= 8 else { continue }
                let continuationAddress = try uintIn(payload, 0, size: offsetSize)
                let continuationLength = try uintIn(payload, offsetSize, size: lengthSize)
                let continuationStart = Int(continuationAddress)
                let continuationEnd = continuationStart + Int(continuationLength)
                guard continuationEnd <= data.count, continuationEnd > continuationStart else {
                    throw AEError(code: .malformedContainer, message: "Invalid HDF5 continuation block.")
                }
                let nested = try parseMessages(from: continuationStart, to: continuationEnd, version: version, expected: nil)
                result.append(contentsOf: nested)
            } else {
                result.append(Message(type: type, data: payload))
            }
        }
        if let expected, result.count < expected { return result }
        return result
    }

    private func bytes(from offset: Int, count: Int) throws(AEError) -> [UInt8] {
        guard count >= 0, offset >= 0, offset + count <= data.count else {
            throw AEError(code: .malformedContainer, message: "HDF5 byte range out of bounds.")
        }
        let start = data.startIndex + offset
        return Array(data[start..<(start + count)])
    }

    private func uintIn(_ bytes: [UInt8], _ offset: Int, size: Int) throws(AEError) -> UInt64 {
        guard offset >= 0, size >= 1, size <= 8, offset + size <= bytes.count else {
            throw AEError(code: .malformedContainer, message: "HDF5 integer out of bounds.")
        }
        var value: UInt64 = 0
        for index in 0..<size { value |= UInt64(bytes[offset + index]) << UInt64(index * 8) }
        return value
    }

    // MARK: Groups

    private func links(at address: UInt64) throws(AEError) -> [HDF5Link] {
        if let cached = linkCache[address] { return cached }
        let messages = try messages(at: address)
        var links: [HDF5Link] = []
        for message in messages {
            switch message.type {
            case HDF5MessageType.symbolTable:
                guard message.data.count >= offsetSize * 2 else { continue }
                let btree = try uintIn(message.data, 0, size: offsetSize)
                let heap = try uintIn(message.data, offsetSize, size: offsetSize)
                links.append(contentsOf: try symbolTableLinks(btree: btree, heap: heap, depth: 0))
            case HDF5MessageType.link:
                if let link = try parseLink(message.data) { links.append(link) }
            default:
                continue
            }
        }
        linkCache[address] = links
        return links
    }

    private func symbolTableLinks(btree: UInt64, heap: UInt64, depth: Int) throws(AEError) -> [HDF5Link] {
        guard depth <= 8 else {
            throw AEError(code: .limitExceeded, message: "HDF5 group B-tree is too deep.")
        }
        let start = Int(btree)
        guard start + 24 <= data.count,
              try byte(start) == 0x54, try byte(start + 1) == 0x52,
              try byte(start + 2) == 0x45, try byte(start + 3) == 0x45
        else {
            throw AEError(code: .malformedContainer, message: "Invalid HDF5 group B-tree node.")
        }
        let level = try byte(start + 5)
        let entries = Int(try uint(start + 6, size: 2))
        guard entries <= 1_024 else {
            throw AEError(code: .limitExceeded, message: "HDF5 group B-tree has too many entries.")
        }
        var links: [HDF5Link] = []
        let entryStart = start + 24
        guard entryStart + entries * (offsetSize * 2) <= data.count else {
            throw AEError(code: .malformedContainer, message: "HDF5 group B-tree entries overflow the file.")
        }
        for index in 0..<entries {
            let nameOffset = Int(try uint(entryStart + index * (offsetSize * 2), size: offsetSize))
            let child = try uint(entryStart + index * (offsetSize * 2) + offsetSize, size: offsetSize)
            if level == 0 {
                let name = try localHeapString(heap: heap, offset: nameOffset)
                // A real symbol-table group points at a SNOD; this reader's older synthetic fixtures
                // point directly at the object header, which is still accepted.
                if let symbolNode = try symbolTableNodeLinks(at: child, heap: heap) {
                    links.append(contentsOf: symbolNode)
                } else {
                    links.append(HDF5Link(name: name, objectHeaderAddress: child))
                }
            } else {
                links.append(contentsOf: try symbolTableLinks(btree: child, heap: heap, depth: depth + 1))
            }
        }
        return links
    }

    /// Parses a symbol table node (`SNOD`) and returns its links, or nil when the address does not
    /// name a SNOD (the synthetic fixtures use a direct object-header pointer instead).
    private func symbolTableNodeLinks(at address: UInt64, heap: UInt64) throws(AEError) -> [HDF5Link]? {
        let start = Int(address)
        guard start >= 0, start + 8 <= data.count,
              try byte(start) == 0x53, try byte(start + 1) == 0x4E,
              try byte(start + 2) == 0x4F, try byte(start + 3) == 0x44
        else { return nil }
        guard try byte(start + 4) == 1 else {
            throw AEError(code: .unsupportedFormat, message: "Unsupported HDF5 symbol table node version.")
        }
        let count = Int(try uint(start + 6, size: 2))
        guard count <= 4_096 else {
            throw AEError(code: .limitExceeded, message: "HDF5 symbol table node has too many entries.")
        }
        let entrySize = offsetSize * 2 + 24
        guard start + 8 + count * entrySize <= data.count else {
            throw AEError(code: .malformedContainer, message: "HDF5 symbol table node overruns the file.")
        }
        var links: [HDF5Link] = []
        links.reserveCapacity(count)
        for index in 0..<count {
            let entry = start + 8 + index * entrySize
            let nameOffset = Int(try uint(entry, size: offsetSize))
            let objectHeader = try uint(entry + offsetSize, size: offsetSize)
            let name = try localHeapString(heap: heap, offset: nameOffset)
            links.append(HDF5Link(name: name, objectHeaderAddress: objectHeader))
        }
        return links
    }


    private func localHeapString(heap: UInt64, offset: Int) throws(AEError) -> String {
        let start = Int(heap)
        guard start + 32 <= data.count,
              try byte(start) == 0x48, try byte(start + 1) == 0x45,
              try byte(start + 2) == 0x41, try byte(start + 3) == 0x50
        else {
            throw AEError(code: .malformedContainer, message: "Invalid HDF5 local heap.")
        }
        let dataSegmentSize = Int(try uint(start + 8, size: 8))
        let dataSegmentAddress = Int(try uint(start + 24, size: 8))
        guard dataSegmentSize > 0, dataSegmentAddress + dataSegmentSize <= data.count else {
            throw AEError(code: .malformedContainer, message: "HDF5 local heap data segment out of bounds.")
        }
        let stringStart = dataSegmentAddress + offset
        guard stringStart >= dataSegmentAddress, stringStart < dataSegmentAddress + dataSegmentSize else {
            throw AEError(code: .malformedContainer, message: "HDF5 local heap string offset out of range.")
        }
        var bytes: [UInt8] = []
        var cursor = stringStart
        let end = dataSegmentAddress + dataSegmentSize
        while cursor < end, bytes.count < 4_096 {
            let byte = try byte(cursor)
            if byte == 0 { break }
            bytes.append(byte)
            cursor += 1
        }
        guard let name = String(bytes: bytes, encoding: .utf8) else {
            throw AEError(code: .malformedContainer, message: "HDF5 link name is not valid UTF-8.")
        }
        return name
    }

    private func parseLink(_ payload: [UInt8]) throws(AEError) -> HDF5Link? {
        guard payload.count >= 2 else { return nil }
        var cursor = 0
        let version = payload[cursor]; cursor += 1
        guard version == 1 else {
            throw AEError(code: .unsupportedFormat, message: "Unsupported HDF5 link message version \(version).")
        }
        let flags = payload[cursor]; cursor += 1
        let nameSizeBytes = 1 << Int(flags & 0x03)
        var linkType: UInt8 = 0
        if flags & 0x08 != 0 {
            guard cursor < payload.count else { return nil }
            linkType = payload[cursor]
            cursor += 1
        }
        if flags & 0x04 != 0 { cursor += 8 }
        if flags & 0x10 != 0 { cursor += 1 }
        guard cursor + nameSizeBytes <= payload.count else {
            throw AEError(code: .malformedContainer, message: "HDF5 link name length overruns the message.")
        }
        let nameLength = Int(try uintIn(payload, cursor, size: nameSizeBytes))
        cursor += nameSizeBytes
        guard nameLength >= 0, cursor + nameLength <= payload.count else {
            throw AEError(code: .malformedContainer, message: "HDF5 link name overruns the message.")
        }
        guard let name = String(bytes: payload[cursor..<(cursor + nameLength)], encoding: .utf8) else { return nil }
        cursor += nameLength
        guard linkType == 0 else {
            // Soft and external links cannot be resolved against a local file safely.
            return nil
        }
        guard cursor + offsetSize <= payload.count else {
            throw AEError(code: .malformedContainer, message: "HDF5 link is missing its target address.")
        }
        let address = try uintIn(payload, cursor, size: offsetSize)
        return HDF5Link(name: name, objectHeaderAddress: address)
    }

    // MARK: Datasets

    private func datasetValue(messages: [Message]) throws(AEError) -> HDF5Value {
        guard let dataspaceMessage = messages.first(where: { $0.type == HDF5MessageType.dataspace }),
              let datatypeMessage = messages.first(where: { $0.type == HDF5MessageType.datatype }),
              let layoutMessage = messages.first(where: { $0.type == HDF5MessageType.layout })
        else {
            throw AEError(code: .malformedContainer, message: "HDF5 object is not a dataset (missing messages).")
        }
        let dimensions = try parseDataspace(dataspaceMessage.data)
        let type = try parseDatatype(datatypeMessage.data)
        let elements = dimensions.reduce(1) { $0 * max(1, $1) }
        guard elements <= 50_000_000 else {
            throw AEError(code: .limitExceeded, message: "HDF5 dataset is too large (\(elements) elements).")
        }

        if layoutMessage.data.count >= 2, layoutMessage.data[0] == 3 {
            let layoutClass = layoutMessage.data[1]
            switch layoutClass {
            case 0:
                guard layoutMessage.data.count >= 4 else {
                    throw AEError(code: .malformedContainer, message: "HDF5 compact layout is truncated.")
                }
                let size = Int(try uintIn(layoutMessage.data, 2, size: 2))
                guard 4 + size <= layoutMessage.data.count else {
                    throw AEError(code: .malformedContainer, message: "HDF5 compact layout overruns the message.")
                }
                let payload = Array(layoutMessage.data[4..<(4 + size)])
                return try decodeValues(payload, type: type, elements: elements, dimensions: dimensions)
            case 1:
                guard layoutMessage.data.count >= 18 else {
                    throw AEError(code: .malformedContainer, message: "HDF5 contiguous layout is truncated.")
                }
                let dataAddress = try uintIn(layoutMessage.data, 2, size: offsetSize)
                let dataSize = Int(try uintIn(layoutMessage.data, 2 + offsetSize, size: lengthSize))
                guard dataAddress != UInt64.max else {
                    throw AEError(code: .malformedContainer, message: "HDF5 dataset has no allocated data.")
                }
                let start = Int(dataAddress)
                let needed = elements * type.elementSize
                guard needed <= dataSize, start >= 0, start + needed <= data.count else {
                    throw AEError(code: .malformedContainer, message: "HDF5 contiguous dataset data is out of bounds.")
                }
                let payload = try bytes(from: start, count: needed)
                return try decodeValues(payload, type: type, elements: elements, dimensions: dimensions)
            case 2:
                return try chunkedValues(
                    layout: layoutMessage.data,
                    type: type,
                    elements: elements,
                    dimensions: dimensions
                )
            default:
                throw AEError(
                    code: .unsupportedFormat,
                    message: "Unsupported HDF5 dataset layout class \(layoutClass)."
                )
            }
        }
        throw AEError(code: .unsupportedFormat, message: "Unsupported HDF5 layout message version.")
    }

    // MARK: Chunked storage

    /// Reads a chunked dataset through its v1 chunk B-tree.
    ///
    /// HDF5 stores chunked datasets as independently addressed chunks indexed by a B-tree keyed on
    /// the chunk's element offset. The key is `rank` little-endian 64-bit offsets, then the stored
    /// byte count (4 bytes) and the filter mask (4 bytes). Only uncompressed chunks are accepted:
    /// a filtered chunk is rejected rather than returned as if it were decoded.
    private func chunkedValues(
        layout: [UInt8],
        type: Datatype,
        elements: Int,
        dimensions: [Int]
    ) throws(AEError) -> HDF5Value {
        guard layout.count >= 3, layout[0] == 3, layout[1] == 2 else {
            throw AEError(code: .unsupportedFormat, message: "Unsupported HDF5 chunked layout version.")
        }
        // The v3 layout counts the datatype-size dimension as one of its dimensions, so the chunk
        // rank is one less than the stored dimensionality.
        let storedDimensionality = Int(layout[2])
        let rank = storedDimensionality - 1
        guard rank == dimensions.count, rank > 0, rank <= 32 else {
            let prefix = layout.prefix(24).map { String(format: "%02x", $0) }.joined()
            throw AEError(code: .malformedContainer, message: "HDF5 chunk rank does not match the dataspace: rank \(rank), dims \(dimensions), layout \(prefix).")
        }
        var cursor = 3
        let btree = try uintIn(layout, cursor, size: offsetSize)
        cursor += offsetSize
        var chunkDimensions: [Int] = []
        chunkDimensions.reserveCapacity(rank)
        for _ in 0..<rank {
            chunkDimensions.append(Int(try uintIn(layout, cursor, size: 4)))
            cursor += 4
        }
        guard cursor + 4 <= layout.count else {
            throw AEError(code: .malformedContainer, message: "HDF5 chunked layout is truncated.")
        }
        let elementSize = Int(try uintIn(layout, cursor, size: 4))
        guard elementSize == type.elementSize else {
            throw AEError(code: .malformedContainer, message: "HDF5 chunk element size disagrees with its datatype.")
        }
        guard chunkDimensions.allSatisfy({ $0 > 0 }), elements <= 50_000_000 else {
            throw AEError(code: .malformedContainer, message: "HDF5 chunk dimensions are invalid.")
        }

        var buffer = [UInt8](repeating: 0, count: elements * elementSize)
        try readChunkTree(
            at: btree,
            rank: rank,
            dimensions: dimensions,
            chunkDimensions: chunkDimensions,
            elementSize: elementSize,
            buffer: &buffer,
            depth: 0
        )
        return try decodeValues(buffer, type: type, elements: elements, dimensions: dimensions)
    }

    private func readChunkTree(
        at address: UInt64,
        rank: Int,
        dimensions: [Int],
        chunkDimensions: [Int],
        elementSize: Int,
        buffer: inout [UInt8],
        depth: Int
    ) throws(AEError) {
        guard depth <= 8 else {
            throw AEError(code: .limitExceeded, message: "HDF5 chunk B-tree is too deep.")
        }
        let start = Int(address)
        guard start >= 0, start + 24 <= data.count,
              try byte(start) == 0x54, try byte(start + 1) == 0x52,
              try byte(start + 2) == 0x45, try byte(start + 3) == 0x45
        else {
            throw AEError(code: .malformedContainer, message: "Invalid HDF5 chunk B-tree node.")
        }
        guard try byte(start + 4) == 1 else {
            throw AEError(code: .malformedContainer, message: "HDF5 chunk index is not a raw-data B-tree.")
        }
        let level = Int(try byte(start + 5))
        let entries = Int(try uint(start + 6, size: 2))
        guard entries <= 4_096 else {
            throw AEError(code: .limitExceeded, message: "HDF5 chunk B-tree has too many entries.")
        }
        // Keys carry one offset per stored layout dimension: the dataset axes plus the datatype-size
        // axis, whose offset is always zero.
        let keySize = (rank + 1) * 8 + 8
        let nodeSize = 24 + entries * (keySize + offsetSize) + keySize
        guard start + nodeSize <= data.count else {
            throw AEError(code: .malformedContainer, message: "HDF5 chunk B-tree entries overflow the file.")
        }

        for index in 0..<entries {
            let keyStart = start + 24 + index * (keySize + offsetSize)
            let child = try uint(keyStart + keySize, size: offsetSize)
            if level > 0 {
                try readChunkTree(
                    at: child,
                    rank: rank,
                    dimensions: dimensions,
                    chunkDimensions: chunkDimensions,
                    elementSize: elementSize,
                    buffer: &buffer,
                    depth: depth + 1
                )
                continue
            }

            // Key layout (HDF5 v1 chunk B-tree): stored byte count (4), filter mask (4), then the
            // chunk's element offset on each axis (8 bytes each).
            let storedBytes = Int(try uint(keyStart, size: 4))
            let filterMask = try uint(keyStart + 4, size: 4)
            var chunkOffset: [Int] = []
            chunkOffset.reserveCapacity(rank)
            for axis in 0..<rank {
                chunkOffset.append(Int(try uint(keyStart + 8 + axis * 8, size: 8)))
            }
            let elementAxisOffset = try uint(keyStart + 8 + rank * 8, size: 8)
            guard elementAxisOffset == 0 else {
                throw AEError(code: .malformedContainer, message: "HDF5 chunk key has a non-zero element-size coordinate.")
            }
            guard filterMask == 0 else {
                throw AEError(
                    code: .unsupportedFormat,
                    message: "HDF5 chunk uses an unsupported compression or filter (mask \(filterMask))."
                )
            }

            var chunkElements = 1
            for size in chunkDimensions { chunkElements *= size }
            guard storedBytes == chunkElements * elementSize else {
                throw AEError(
                    code: .malformedContainer,
                    message: "HDF5 chunk byte count disagrees with its dimensions: \(storedBytes) vs "
                        + "\(chunkElements) × \(elementSize) at \(keyStart), chunks \(chunkDimensions)."
                )
            }
            let chunk = try bytes(from: Int(child), count: storedBytes)
            copyChunk(
                chunk,
                chunkOffset: chunkOffset,
                dimensions: dimensions,
                chunkDimensions: chunkDimensions,
                elementSize: elementSize,
                buffer: &buffer
            )
        }
    }

    private func copyChunk(
        _ chunk: [UInt8],
        chunkOffset: [Int],
        dimensions: [Int],
        chunkDimensions: [Int],
        elementSize: Int,
        buffer: inout [UInt8]
    ) {
        let rank = dimensions.count
        var coordinates = [Int](repeating: 0, count: rank)
        var sourceIndex = 0
        while true {
            var destinationIndex = 0
            var inside = true
            for axis in 0..<rank {
                let global = chunkOffset[axis] + coordinates[axis]
                if global >= dimensions[axis] { inside = false; break }
                destinationIndex = destinationIndex * dimensions[axis] + global
            }
            if inside {
                let destination = destinationIndex * elementSize
                let source = sourceIndex * elementSize
                for byte in 0..<elementSize {
                    buffer[destination + byte] = chunk[source + byte]
                }
            }
            sourceIndex += 1
            var axis = rank - 1
            while axis >= 0 {
                coordinates[axis] += 1
                if coordinates[axis] < chunkDimensions[axis] { break }
                coordinates[axis] = 0
                axis -= 1
            }
            if axis < 0 { break }
        }
    }

    private func parseDataspace(_ payload: [UInt8]) throws(AEError) -> [Int] {
        guard payload.count >= 4 else {
            throw AEError(code: .malformedContainer, message: "HDF5 dataspace is truncated.")
        }
        let version = payload[0]
        switch version {
        case 1:
            let rank = Int(payload[1])
            guard rank >= 0, rank <= 32, payload.count >= 8 else {
                throw AEError(code: .malformedContainer, message: "Invalid HDF5 dataspace rank.")
            }
            var dimensions: [Int] = []
            for index in 0..<rank {
                let offset = 8 + index * lengthSize
                guard offset + lengthSize <= payload.count else {
                    throw AEError(code: .malformedContainer, message: "HDF5 dataspace dimensions are truncated.")
                }
                dimensions.append(Int(try uintIn(payload, offset, size: lengthSize)))
            }
            return dimensions
        case 2:
            let rank = Int(payload[1])
            guard rank >= 0, rank <= 32 else {
                throw AEError(code: .malformedContainer, message: "Invalid HDF5 dataspace rank.")
            }
            var dimensions: [Int] = []
            for index in 0..<rank {
                let offset = 4 + index * lengthSize
                guard offset + lengthSize <= payload.count else {
                    throw AEError(code: .malformedContainer, message: "HDF5 dataspace dimensions are truncated.")
                }
                dimensions.append(Int(try uintIn(payload, offset, size: lengthSize)))
            }
            return dimensions
        default:
            throw AEError(code: .unsupportedFormat, message: "Unsupported HDF5 dataspace version \(version).")
        }
    }

    // MARK: Datatypes

    private struct Datatype {
        enum Kind {
            case signedInteger
            case unsignedInteger
            case floatingPoint
            case fixedString(Int)
        }
        var kind: Kind
        var elementSize: Int
    }

    private func parseDatatype(_ payload: [UInt8]) throws(AEError) -> Datatype {
        guard payload.count >= 8 else {
            throw AEError(code: .malformedContainer, message: "HDF5 datatype is truncated.")
        }
        let classAndVersion = payload[0]
        let datatypeClass = classAndVersion & 0x0F
        switch datatypeClass {
        case 0:
            let size = Int(try uintIn(payload, 4, size: 4))
            let signed = payload[1] & 0x08 != 0
            guard [1, 2, 4, 8].contains(size) else {
                throw AEError(code: .unsupportedFormat, message: "Unsupported HDF5 integer size \(size).")
            }
            return Datatype(kind: signed ? .signedInteger : .unsignedInteger, elementSize: size)
        case 1:
            let size = Int(try uintIn(payload, 4, size: 4))
            guard size == 4 || size == 8 else {
                throw AEError(code: .unsupportedFormat, message: "Unsupported HDF5 float size \(size).")
            }
            return Datatype(kind: .floatingPoint, elementSize: size)
        case 3:
            let size = Int(try uintIn(payload, 4, size: 4))
            guard size > 0, size <= 4_096 else {
                throw AEError(code: .unsupportedFormat, message: "Unsupported HDF5 string size \(size).")
            }
            return Datatype(kind: .fixedString(size), elementSize: size)
        default:
            throw AEError(
                code: .unsupportedFormat,
                message: "Unsupported HDF5 datatype class \(datatypeClass) (variable-length strings and references are not supported)."
            )
        }
    }

    private func decodeValues(
        _ payload: [UInt8],
        type: Datatype,
        elements: Int,
        dimensions: [Int]
    ) throws(AEError) -> HDF5Value {
        switch type.kind {
        case .fixedString(let size):
            guard size > 0, payload.count >= elements * size else {
                throw AEError(code: .malformedContainer, message: "HDF5 string dataset is truncated.")
            }
            var strings: [String] = []
            for index in 0..<elements {
                let start = index * size
                var bytes = Array(payload[start..<(start + size)])
                if let null = bytes.firstIndex(of: 0) { bytes = Array(bytes[..<null]) }
                strings.append(String(bytes: bytes, encoding: .utf8) ?? "")
            }
            return HDF5Value(dimensions: dimensions, doubles: nil, string: strings.first)
        case .floatingPoint:
            var values: [Double] = []
            values.reserveCapacity(elements)
            if type.elementSize == 4 {
                guard payload.count >= elements * 4 else {
                    throw AEError(code: .malformedContainer, message: "HDF5 float dataset is truncated.")
                }
                for index in 0..<elements {
                    let bits = UInt32(try uintIn(payload, index * 4, size: 4))
                    values.append(Double(Float(bitPattern: bits)))
                }
            } else {
                guard payload.count >= elements * 8 else {
                    throw AEError(code: .malformedContainer, message: "HDF5 double dataset is truncated.")
                }
                for index in 0..<elements {
                    let bits = try uintIn(payload, index * 8, size: 8)
                    values.append(Double(bitPattern: bits))
                }
            }
            return HDF5Value(dimensions: dimensions, doubles: values, string: nil)
        case .signedInteger:
            var values: [Double] = []
            values.reserveCapacity(elements)
            guard payload.count >= elements * type.elementSize else {
                throw AEError(code: .malformedContainer, message: "HDF5 integer dataset is truncated.")
            }
            for index in 0..<elements {
                let raw = try uintIn(payload, index * type.elementSize, size: type.elementSize)
                values.append(Double(Self.signExtend(raw, size: type.elementSize)))
            }
            return HDF5Value(dimensions: dimensions, doubles: values, string: nil)
        case .unsignedInteger:
            var values: [Double] = []
            values.reserveCapacity(elements)
            guard payload.count >= elements * type.elementSize else {
                throw AEError(code: .malformedContainer, message: "HDF5 integer dataset is truncated.")
            }
            for index in 0..<elements {
                values.append(Double(try uintIn(payload, index * type.elementSize, size: type.elementSize)))
            }
            return HDF5Value(dimensions: dimensions, doubles: values, string: nil)
        }
    }

    private static func signExtend(_ value: UInt64, size: Int) -> Int64 {
        switch size {
        case 1: return Int64(Int8(bitPattern: UInt8(truncatingIfNeeded: value)))
        case 2: return Int64(Int16(bitPattern: UInt16(truncatingIfNeeded: value)))
        case 4: return Int64(Int32(bitPattern: UInt32(truncatingIfNeeded: value)))
        default: return Int64(bitPattern: value)
        }
    }

    // MARK: Attributes

    private func attributeList(at address: UInt64) throws(AEError) -> [HDF5Attribute] {
        let messages = try messages(at: address)
        var attributes: [HDF5Attribute] = []
        for message in messages where message.type == HDF5MessageType.attribute {
            guard let attribute = try parseAttribute(message.data) else { continue }
            attributes.append(attribute)
        }
        return attributes
    }

    private func parseAttribute(_ payload: [UInt8]) throws(AEError) -> HDF5Attribute? {
        guard payload.count >= 8 else { return nil }
        let version = payload[0]
        var cursor = 0
        let nameSize: Int
        let datatypeSize: Int
        let dataspaceSize: Int
        if version == 1 {
            nameSize = Int(try uintIn(payload, 2, size: 2))
            datatypeSize = Int(try uintIn(payload, 4, size: 2))
            dataspaceSize = Int(try uintIn(payload, 6, size: 2))
            cursor = 8
        } else if version == 3 {
            nameSize = Int(try uintIn(payload, 2, size: 2))
            datatypeSize = Int(try uintIn(payload, 4, size: 2))
            dataspaceSize = Int(try uintIn(payload, 6, size: 2))
            cursor = 9
        } else {
            throw AEError(code: .unsupportedFormat, message: "Unsupported HDF5 attribute message version \(version).")
        }

        func padded(_ value: Int) -> Int { (value + 7) / 8 * 8 }
        guard nameSize >= 0, datatypeSize > 0, dataspaceSize >= 0,
              cursor + padded(nameSize) + padded(datatypeSize) + padded(dataspaceSize) <= payload.count
        else {
            throw AEError(code: .malformedContainer, message: "HDF5 attribute message overruns its payload.")
        }
        var nameBytes = Array(payload[cursor..<(cursor + nameSize)])
        if let null = nameBytes.firstIndex(of: 0) { nameBytes = Array(nameBytes[..<null]) }
        guard let name = String(bytes: nameBytes, encoding: .utf8) else { return nil }
        cursor += padded(nameSize)
        let datatypePayload = Array(payload[cursor..<(cursor + datatypeSize)])
        cursor += padded(datatypeSize)
        let dataspacePayload = Array(payload[cursor..<(cursor + dataspaceSize)])
        cursor += padded(dataspaceSize)

        let dimensions = try parseDataspace(dataspacePayload)
        let type = try parseDatatype(datatypePayload)
        let elements = dimensions.reduce(1) { $0 * max(1, $1) }
        let byteCount = elements * type.elementSize
        guard cursor + byteCount <= payload.count else {
            throw AEError(code: .malformedContainer, message: "HDF5 attribute data overruns its payload.")
        }
        let valueBytes = Array(payload[cursor..<(cursor + byteCount)])
        let value = try decodeValues(valueBytes, type: type, elements: elements, dimensions: dimensions)
        return HDF5Attribute(name: name, value: value)
    }
}
