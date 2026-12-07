import Foundation

/// Builds a minimal, byte-exact HDF5 v0 file with the SOFA free-field HRIR structure.
///
/// This exercises the SDK's HDF5 subset reader without shipping a third-party dataset. It is a
/// deliberately small writer: superblock v0, v1 object headers, symbol-table groups, v1 attributes,
/// contiguous float32 datasets.
struct SOFAFixtureBuilder {
    var directions: Int = 4
    var taps: Int = 8
    var sampleRate: Float = 48_000
    var chunkedIRLayout: Bool = false
    var truncateTo: Int?

    private var bytes: [UInt8] = []
    private var patches: [(offset: Int, value: UInt64)] = []

    mutating func build() -> Data {
        bytes = Array(repeating: 0, count: 96)
        // Superblock v0.
        write([0x89, 0x48, 0x44, 0x46, 0x0D, 0x0A, 0x1A, 0x0A], at: 0)
        bytes[8] = 0
        bytes[9] = 0
        bytes[10] = 0
        bytes[11] = 0
        bytes[12] = 0
        bytes[13] = 8
        bytes[14] = 8
        writeUInt16(2, at: 16)
        writeUInt16(2, at: 18)
        writeUInt64(0, at: 24)

        let rootHeaderOffset = bytes.count
        patches.append((64, UInt64(rootHeaderOffset)))
        // Root object header: two attributes then the symbol table message. Message payloads begin
        // after the 16-byte header, each preceded by an 8-byte message header.
        let rootSymbolTableOffset = bytes.count + 16 + (8 + 72) + (8 + 64) + 8
        append(objectHeader(messages: [
            (0x000C, stringAttributeMessage(name: "SOFAConventions", value: "SimpleFreeFieldHRIR")),
            (0x000C, stringAttributeMessage(name: "Version", value: "1.0")),
            (0x0011, symbolTablePayload(btree: 0, heap: 0)),
        ]))
        let rootBtreeOffset = bytes.count
        append(btreeNode(level: 0, entries: [(0, 0), (5, 0)]))
        patches.append((rootSymbolTableOffset, UInt64(rootBtreeOffset)))

        let (rootHeapBytes, rootHeapDataOffset) = heap(strings: ["Data\0", "SourcePosition\0"])
        let rootHeapOffset = bytes.count
        append(rootHeapBytes)
        patches.append((rootSymbolTableOffset + 8, UInt64(rootHeapOffset)))
        patches.append((rootHeapOffset + 24, UInt64(rootHeapOffset + 32)))
        _ = rootHeapDataOffset

        // Data group.
        let dataHeaderOffset = bytes.count
        let dataSymbolTableOffset = bytes.count + 16 + 8
        append(objectHeader(messages: [(0x0011, symbolTablePayload(btree: 0, heap: 0))]))
        let dataBtreeOffset = bytes.count
        append(btreeNode(level: 0, entries: [(0, 0), (3, 0)]))
        patches.append((dataSymbolTableOffset, UInt64(dataBtreeOffset)))
        let (dataHeapBytes, _) = heap(strings: ["IR\0", "SamplingRate\0"])
        let dataHeapOffset = bytes.count
        append(dataHeapBytes)
        patches.append((dataSymbolTableOffset + 8, UInt64(dataHeapOffset)))
        patches.append((dataHeapOffset + 24, UInt64(dataHeapOffset + 32)))

        // IR dataset.
        let irHeaderOffset = bytes.count
        let irDataOffset = bytes.count + 128
        append(datasetObjectHeader(
            dimensions: [directions, 2, taps],
            contiguousDataOffset: irDataOffset,
            byteCount: directions * 2 * taps * 4,
            chunked: chunkedIRLayout
        ))
        patches.append((dataBtreeOffset + 32, UInt64(irHeaderOffset)))
        let irOffset = irDataOffset
        appendFloat32Data(startOffset: irOffset)

        // SamplingRate dataset.
        let samplingHeaderOffset = bytes.count
        let samplingDataOffset = bytes.count + 128
        append(datasetObjectHeader(
            dimensions: [1],
            contiguousDataOffset: samplingDataOffset,
            byteCount: 4,
            chunked: false
        ))
        patches.append((dataBtreeOffset + 48, UInt64(samplingHeaderOffset)))
        appendFloat32([sampleRate], at: samplingDataOffset)

        // SourcePosition group.
        let sourceHeaderOffset = bytes.count
        let sourceSymbolTableOffset = bytes.count + 16 + 8
        append(objectHeader(messages: [(0x0011, symbolTablePayload(btree: 0, heap: 0))]))
        let sourceBtreeOffset = bytes.count
        append(btreeNode(level: 0, entries: [(0, 0)]))
        patches.append((sourceSymbolTableOffset, UInt64(sourceBtreeOffset)))
        let (sourceHeapBytes, _) = heap(strings: ["SourcePosition\0"])
        let sourceHeapOffset = bytes.count
        append(sourceHeapBytes)
        patches.append((sourceSymbolTableOffset + 8, UInt64(sourceHeapOffset)))
        patches.append((sourceHeapOffset + 24, UInt64(sourceHeapOffset + 32)))

        let sourceDatasetOffset = bytes.count
        let sourceDataOffset = bytes.count + 160
        append(datasetObjectHeader(
            dimensions: [directions, 3],
            contiguousDataOffset: sourceDataOffset,
            byteCount: directions * 3 * 4,
            chunked: false
        ))
        patches.append((sourceBtreeOffset + 32, UInt64(sourceDatasetOffset)))
        let positions = fixturePositions()
        appendFloat32(positions, at: sourceDataOffset)

        // Patch the root group's children.
        patches.append((rootBtreeOffset + 32, UInt64(dataHeaderOffset)))
        patches.append((rootBtreeOffset + 48, UInt64(sourceHeaderOffset)))

        for patch in patches where patch.value != 0 {
            writeUInt64(patch.value, at: patch.offset)
        }
        let data = Data(bytes)
        if let truncateTo, truncateTo < data.count {
            return data.prefix(truncateTo)
        }
        return data
    }

    // MARK: Content

    private func fixturePositions() -> [Float] {
        // SOFA convection: azimuth (degrees, counter-clockwise positive), elevation, radius.
        let base: [(Float, Float, Float)] = [
            (0, 0, 1),
            (90, 0, 1),
            (-90, 0, 1),
            (0, 90, 1),
        ]
        var values: [Float] = []
        for index in 0..<directions {
            let position = base[index % base.count]
            values.append(position.0)
            values.append(position.1)
            values.append(position.2)
        }
        return values
    }

    private mutating func appendFloat32Data(startOffset: Int) {
        var values: [Float] = []
        for direction in 0..<directions {
            for ear in 0..<2 {
                for tap in 0..<taps {
                    let delay = direction == 0 ? 0 : direction
                    values.append(tap == delay ? Float(0.5 + 0.1 * Double(ear)) : 0)
                }
            }
        }
        appendFloat32(values, at: startOffset)
    }

    // MARK: Writers

    private mutating func append(_ newBytes: [UInt8]) {
        bytes.append(contentsOf: newBytes)
    }

    private mutating func appendFloat32(_ values: [Float], at offset: Int) {
        if bytes.count < offset + values.count * 4 {
            bytes.append(contentsOf: Array(repeating: 0, count: offset + values.count * 4 - bytes.count))
        }
        for (index, value) in values.enumerated() {
            let bits = value.bitPattern
            for byte in 0..<4 {
                bytes[offset + index * 4 + byte] = UInt8((bits >> UInt32(byte * 8)) & 0xFF)
            }
        }
    }

    private mutating func write(_ newBytes: [UInt8], at offset: Int) {
        if bytes.count < offset + newBytes.count {
            bytes.append(contentsOf: Array(repeating: 0, count: offset + newBytes.count - bytes.count))
        }
        for (index, byte) in newBytes.enumerated() { bytes[offset + index] = byte }
    }

    private mutating func writeUInt16(_ value: UInt16, at offset: Int) {
        write([UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)], at: offset)
    }

    private mutating func writeUInt32(_ value: UInt32, at offset: Int) {
        write((0..<4).map { UInt8((value >> UInt32($0 * 8)) & 0xFF) }, at: offset)
    }

    private mutating func writeUInt64(_ value: UInt64, at offset: Int) {
        write((0..<8).map { UInt8((value >> UInt64($0 * 8)) & 0xFF) }, at: offset)
    }

    private func le16(_ value: UInt16) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
    }

    private func le32(_ value: UInt32) -> [UInt8] {
        (0..<4).map { UInt8((value >> UInt32($0 * 8)) & 0xFF) }
    }

    private func le64(_ value: UInt64) -> [UInt8] {
        (0..<8).map { UInt8((value >> UInt64($0 * 8)) & 0xFF) }
    }

    private func padded(_ values: [UInt8]) -> [UInt8] {
        var result = values
        while result.count % 8 != 0 { result.append(0) }
        return result
    }

    private func objectHeader(messages: [(UInt16, [UInt8])]) -> [UInt8] {
        var body: [UInt8] = []
        for (type, payload) in messages {
            let data = padded(payload)
            body += le16(type)
            body += le16(UInt16(data.count))
            body += [0, 0, 0, 0]
            body += data
        }
        var header: [UInt8] = [1, 0]
        header += le16(UInt16(messages.count))
        header += le32(1)
        header += le32(UInt32(body.count))
        header += [0, 0, 0, 0]
        return header + body
    }

    private func symbolTablePayload(btree: UInt64, heap: UInt64) -> [UInt8] {
        le64(btree) + le64(heap)
    }

    private func btreeNode(level: UInt8, entries: [(UInt64, UInt64)]) -> [UInt8] {
        var node: [UInt8] = Array("TREE".utf8)
        node += [0, level]
        node += le16(UInt16(entries.count))
        node += le64(0)
        node += le64(0)
        for entry in entries {
            node += le64(entry.0)
            node += le64(entry.1)
        }
        node += le64(0)
        return node
    }

    private func heap(strings: [String]) -> ([UInt8], Int) {
        var segment: [UInt8] = []
        for string in strings { segment += Array(string.utf8) }
        let paddedSegment = padded(segment)
        var header: [UInt8] = Array("HEAP".utf8)
        header += [0, 0, 0, 0]
        header += le64(UInt64(paddedSegment.count))
        header += le64(UInt64.max)
        header += le64(0)
        return (header + paddedSegment, 32)
    }

    private func stringAttributeMessage(name: String, value: String) -> [UInt8] {
        var nameBytes = Array(name.utf8)
        nameBytes.append(0)
        let namePad = padded(nameBytes)
        let datatype = padded([0x13, 0, 0, 0] + le32(32))
        let dataspace = padded([1, 0, 0, 0, 0, 0, 0, 0])
        var data = Array(value.utf8)
        while data.count < 32 { data.append(0) }
        var payload: [UInt8] = [1, 0]
        payload += le16(UInt16(namePad.count))
        payload += le16(UInt16(datatype.count))
        payload += le16(UInt16(dataspace.count))
        payload += namePad
        payload += datatype
        payload += dataspace
        payload += data
        return payload
    }

    private func datasetObjectHeader(
        dimensions: [Int],
        contiguousDataOffset: Int,
        byteCount: Int,
        chunked: Bool
    ) -> [UInt8] {
        var dataspace: [UInt8] = [1, UInt8(dimensions.count), 0, 0, 0, 0, 0, 0]
        for dimension in dimensions { dataspace += le64(UInt64(dimension)) }

        var datatype: [UInt8] = [0x11, 0, 0, 0]
        datatype += le32(4)
        datatype += [0, 0, 32, 0, 23, 8, 0, 23]
        datatype += le32(127)

        var layout: [UInt8]
        if chunked {
            layout = [3, 2]
            layout += le64(0) + le64(UInt64(byteCount)) + le32(0)
        } else {
            layout = [3, 1]
            layout += le64(UInt64(contiguousDataOffset))
            layout += le64(UInt64(byteCount))
        }

        return objectHeader(messages: [
            (0x0001, dataspace),
            (0x0003, datatype),
            (0x0008, layout),
        ])
    }
}
