import Foundation

// MARK: - Hex

public enum AEHex {
    public static func encode(_ bytes: [UInt8]) -> String {
        let alphabet = Array("0123456789abcdef".utf8)
        var output = [UInt8]()
        output.reserveCapacity(bytes.count * 2)
        for byte in bytes {
            output.append(alphabet[Int(byte >> 4)])
            output.append(alphabet[Int(byte & 0x0F)])
        }
        return String(decoding: output, as: UTF8.self)
    }

    public static func decode(_ string: String) -> [UInt8]? {
        let scalars = Array(string.lowercased().utf8)
        guard scalars.count % 2 == 0 else { return nil }
        var output = [UInt8]()
        output.reserveCapacity(scalars.count / 2)
        func value(_ c: UInt8) -> UInt8? {
            switch c {
            case 48...57: c - 48
            case 97...102: c - 87
            default: nil
            }
        }
        var index = 0
        while index < scalars.count {
            guard let high = value(scalars[index]), let low = value(scalars[index + 1]) else { return nil }
            output.append(high << 4 | low)
            index += 2
        }
        return output
    }
}

// MARK: - Bounded reader

/// A bounds-checked little-endian reader over `Data`.
///
/// Every read validates remaining length and throws `AEError.malformed` rather than trapping.
public struct AEBinaryReader: Sendable {
    public let data: Data
    public private(set) var offset: Int

    public init(data: Data, offset: Int = 0) throws(AEError) {
        guard offset >= 0, offset <= data.count else {
            throw AEError(code: .malformedContainer, message: "Reader offset \(offset) outside data (\(data.count) bytes).")
        }
        self.data = data
        self.offset = offset
    }

    public var remaining: Int { data.count - offset }
    public var isAtEnd: Bool { remaining == 0 }

    private mutating func require(_ count: Int) throws(AEError) {
        guard count >= 0, count <= remaining else {
            throw AEError(
                code: .malformedContainer,
                message: "Truncated input: needed \(count) bytes at offset \(offset), only \(remaining) remain."
            )
        }
    }

    public mutating func readUInt8() throws(AEError) -> UInt8 {
        try require(1)
        defer { offset += 1 }
        return data[data.startIndex + offset]
    }

    public mutating func readUInt16() throws(AEError) -> UInt16 {
        try require(2)
        defer { offset += 2 }
        let base = data.startIndex + offset
        return UInt16(data[base]) | UInt16(data[base + 1]) << 8
    }

    public mutating func readUInt32() throws(AEError) -> UInt32 {
        try require(4)
        defer { offset += 4 }
        let base = data.startIndex + offset
        return UInt32(data[base]) | UInt32(data[base + 1]) << 8
            | UInt32(data[base + 2]) << 16 | UInt32(data[base + 3]) << 24
    }

    public mutating func readUInt64() throws(AEError) -> UInt64 {
        try require(8)
        defer { offset += 8 }
        let base = data.startIndex + offset
        var value: UInt64 = 0
        for index in 0..<8 { value |= UInt64(data[base + index]) << UInt64(index * 8) }
        return value
    }

    public mutating func readInt8() throws(AEError) -> Int8 { Int8(bitPattern: try readUInt8()) }
    public mutating func readInt16() throws(AEError) -> Int16 { Int16(bitPattern: try readUInt16()) }
    public mutating func readInt32() throws(AEError) -> Int32 { Int32(bitPattern: try readUInt32()) }
    public mutating func readInt64() throws(AEError) -> Int64 { Int64(bitPattern: try readUInt64()) }

    public mutating func readFloat32() throws(AEError) -> Float {
        Float(bitPattern: try readUInt32())
    }

    public mutating func readFloat64() throws(AEError) -> Double {
        Double(bitPattern: try readUInt64())
    }

    public mutating func readBytes(_ count: Int) throws(AEError) -> [UInt8] {
        try require(count)
        defer { offset += count }
        let base = data.startIndex + offset
        return Array(data[base..<(base + count)])
    }

    public mutating func readData(_ count: Int) throws(AEError) -> Data {
        try require(count)
        defer { offset += count }
        return data.subdata(in: (data.startIndex + offset)..<(data.startIndex + offset + count))
    }

    public mutating func readFourCC() throws(AEError) -> String {
        let bytes = try readBytes(4)
        guard let string = String(bytes: bytes, encoding: .ascii) else {
            throw AEError(code: .malformedContainer, message: "Invalid FourCC bytes at offset \(offset - 4).")
        }
        return string
    }

    /// LEB128 unsigned varint, capped at 64 bits.
    public mutating func readVarint() throws(AEError) -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        for _ in 0..<10 {
            let byte = try readUInt8()
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
        throw AEError(code: .malformedContainer, message: "Varint exceeds 64 bits.")
    }

    /// ZigZag-decoded signed varint.
    public mutating func readSignedVarint() throws(AEError) -> Int64 {
        let raw = try readVarint()
        return Int64(bitPattern: (raw >> 1) ^ (~(raw & 1) &+ 1))
    }

    public mutating func skip(_ count: Int) throws(AEError) {
        try require(count)
        offset += count
    }

    public mutating func seek(to newOffset: Int) throws(AEError) {
        guard newOffset >= 0, newOffset <= data.count else {
            throw AEError(code: .malformedContainer, message: "Seek to \(newOffset) outside data.")
        }
        offset = newOffset
    }

    public mutating func align(to alignment: Int) throws(AEError) {
        guard alignment > 0 else { return }
        let remainder = offset % alignment
        if remainder != 0 { try skip(alignment - remainder) }
    }
}

// MARK: - Writer

/// A little-endian builder mirroring `AEBinaryReader`.
public struct AEBinaryWriter: Sendable {
    public private(set) var data: Data

    public init() { data = Data() }
    public init(capacity: Int) {
        data = Data()
        data.reserveCapacity(capacity)
    }

    public var count: Int { data.count }

    public mutating func write(_ bytes: [UInt8]) { data.append(contentsOf: bytes) }
    public mutating func write(_ other: Data) { data.append(other) }
    public mutating func writeUInt8(_ value: UInt8) { data.append(value) }

    public mutating func writeUInt16(_ value: UInt16) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    public mutating func writeUInt32(_ value: UInt32) {
        for index in 0..<4 { data.append(UInt8((value >> UInt32(index * 8)) & 0xFF)) }
    }

    public mutating func writeUInt64(_ value: UInt64) {
        for index in 0..<8 { data.append(UInt8((value >> UInt64(index * 8)) & 0xFF)) }
    }

    public mutating func writeInt8(_ value: Int8) { writeUInt8(UInt8(bitPattern: value)) }
    public mutating func writeInt16(_ value: Int16) { writeUInt16(UInt16(bitPattern: value)) }
    public mutating func writeInt32(_ value: Int32) { writeUInt32(UInt32(bitPattern: value)) }
    public mutating func writeInt64(_ value: Int64) { writeUInt64(UInt64(bitPattern: value)) }
    public mutating func writeFloat32(_ value: Float) { writeUInt32(value.bitPattern) }
    public mutating func writeFloat64(_ value: Double) { writeUInt64(value.bitPattern) }

    public mutating func writeFourCC(_ value: String) {
        var bytes = Array(value.utf8.prefix(4))
        while bytes.count < 4 { bytes.append(0x20) }
        write(bytes)
    }

    public mutating func writeVarint(_ value: UInt64) {
        var remaining = value
        repeat {
            var byte = UInt8(remaining & 0x7F)
            remaining >>= 7
            if remaining != 0 { byte |= 0x80 }
            writeUInt8(byte)
        } while remaining != 0
    }

    public mutating func writeSignedVarint(_ value: Int64) {
        writeVarint(UInt64(bitPattern: (value << 1) ^ (value >> 63)))
    }

    public mutating func appendZeros(_ count: Int) {
        guard count > 0 else { return }
        data.append(contentsOf: repeatElement(0, count: count))
    }

    public mutating func align(to alignment: Int) {
        guard alignment > 1 else { return }
        let remainder = data.count % alignment
        if remainder != 0 { appendZeros(alignment - remainder) }
    }

    /// Patches a previously written 32-bit little-endian value.
    public mutating func patchUInt32(at offset: Int, _ value: UInt32) throws(AEError) {
        guard offset >= 0, offset + 4 <= data.count else {
            throw AEError(code: .invalidArgument, message: "Patch offset \(offset) out of range.")
        }
        for index in 0..<4 {
            data[data.startIndex + offset + index] = UInt8((value >> UInt32(index * 8)) & 0xFF)
        }
    }

    public mutating func patchUInt64(at offset: Int, _ value: UInt64) throws(AEError) {
        guard offset >= 0, offset + 8 <= data.count else {
            throw AEError(code: .invalidArgument, message: "Patch offset \(offset) out of range.")
        }
        for index in 0..<8 {
            data[data.startIndex + offset + index] = UInt8((value >> UInt64(index * 8)) & 0xFF)
        }
    }
}

// MARK: - Version

public enum AEVersionInfo {
    public static let sdkVersion = "1.0.0"
    public static let containerSpecVersion = "AEBF v1.0"
    public static let codecSpecVersion = "AELC v1.0"
    public static let spatialSpecVersion = "AESpatial v1.0"
    public static let analysisVersion = "mir-1"
    public static let profileSchemaVersion = 1
    public static let dspKernelVersion = "caedsp-1"

    public static var buildFlags: [String] {
        var flags: [String] = []
        #if DEBUG
        flags.append("debug")
        #else
        flags.append("release")
        #endif
        #if arch(arm64)
        flags.append("arm64")
        #elseif arch(x86_64)
        flags.append("x86_64")
        #endif
        #if os(macOS)
        flags.append("macos")
        #elseif os(iOS)
        flags.append("ios")
        #elseif os(Linux)
        flags.append("linux")
        #endif
        #if canImport(Accelerate)
        flags.append("accelerate")
        #endif
        #if canImport(SwiftUI)
        flags.append("swiftui")
        #endif
        return flags
    }

    public static var summary: String {
        "Audio Experience \(sdkVersion) · \(containerSpecVersion) · \(codecSpecVersion) · \(buildFlags.joined(separator: ","))"
    }
}
