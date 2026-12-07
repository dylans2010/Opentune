import Foundation
import AEFoundation
import CAERuntime

// MARK: - Layout profiles

/// The physical layout strategy of a container.
public enum AELayoutProfile: UInt32, Codable, Sendable, Hashable, CaseIterable {
    /// Chunk index close to the head so progressive HTTP readers can start quickly.
    case streamable = 1
    /// Chunk index at the tail, written in one pass for mastering exports.
    case archival = 2
    /// Metadata-only sidecar; no audio packets.
    case sidecarOnly = 3

    public var displayName: String {
        switch self {
        case .streamable: "Progressive Streamable"
        case .archival: "Archival Mastering"
        case .sidecarOnly: "Sidecar Only"
        }
    }
}

// MARK: - Feature flags

/// Capabilities actually present in a container. Never set optimistically.
public struct AEFeatureFlags: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) { self.rawValue = rawValue }

    public static let losslessNative = AEFeatureFlags(rawValue: 1 << 0)
    public static let compatibilityStream = AEFeatureFlags(rawValue: 1 << 1)
    public static let multiStem = AEFeatureFlags(rawValue: 1 << 2)
    public static let nativeObjects = AEFeatureFlags(rawValue: 1 << 3)
    public static let hoaBed = AEFeatureFlags(rawValue: 1 << 4)
    public static let acousticEnvironment = AEFeatureFlags(rawValue: 1 << 5)
    public static let synchronizedLyrics = AEFeatureFlags(rawValue: 1 << 6)
    public static let fecRecovery = AEFeatureFlags(rawValue: 1 << 7)
    public static let merkleIntegrity = AEFeatureFlags(rawValue: 1 << 8)
    public static let masteringResidual = AEFeatureFlags(rawValue: 1 << 9)
    public static let translation = AEFeatureFlags(rawValue: 1 << 10)
    public static let artwork = AEFeatureFlags(rawValue: 1 << 11)
}

/// Summary bits mirroring the full provenance chunk so a reader can classify without parsing it.
public struct AEProvenanceSummary: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let lossyOrigin = AEProvenanceSummary(rawValue: 1 << 0)
    public static let estimatedStems = AEProvenanceSummary(rawValue: 1 << 1)
    public static let estimatedObjects = AEProvenanceSummary(rawValue: 1 << 2)
    public static let reencoded = AEProvenanceSummary(rawValue: 1 << 3)
}

/// Header lifecycle bits.
public struct AEHeaderFlags: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let headerComplete = AEHeaderFlags(rawValue: 1 << 0)
    public static let finalized = AEHeaderFlags(rawValue: 1 << 1)
    public static let seekable = AEHeaderFlags(rawValue: 1 << 2)
    public static let hasFooter = AEHeaderFlags(rawValue: 1 << 3)
}

// MARK: - Superblock

/// The fixed 64-byte superblock at offset zero of every `.ae` file.
///
/// Wire layout (little endian):
/// ```
/// 0x00 magic[8]   0x08 major u16  0x0A minor u16  0x0C layout u32
/// 0x10 flags u64  0x18 superclock 0x20 duration   0x28 toc offset
/// 0x30 prov u32   0x34 header u32 0x38 reserved   0x3C crc32c
/// ```
public struct AESuperblockHeader: Codable, Sendable, Hashable {
    public static let magic: [UInt8] = [0x41, 0x45, 0x42, 0x46, 0x0D, 0x0A, 0x1A, 0x0A]
    public static let byteCount = 64
    public static let currentMajor: UInt16 = 1
    public static let currentMinor: UInt16 = 0

    public var versionMajor: UInt16
    public var versionMinor: UInt16
    public var layoutProfile: AELayoutProfile
    public var featureFlags: AEFeatureFlags
    public var superclockRate: UInt64
    public var totalDurationTicks: UInt64
    public var primaryTocOffset: UInt64
    public var provenanceSummary: AEProvenanceSummary
    public var headerFlags: AEHeaderFlags

    public init(
        versionMajor: UInt16 = AESuperblockHeader.currentMajor,
        versionMinor: UInt16 = AESuperblockHeader.currentMinor,
        layoutProfile: AELayoutProfile = .streamable,
        featureFlags: AEFeatureFlags = [],
        superclockRate: UInt64 = UInt64(AESuperclock.rate),
        totalDurationTicks: UInt64 = 0,
        primaryTocOffset: UInt64 = 0,
        provenanceSummary: AEProvenanceSummary = [],
        headerFlags: AEHeaderFlags = []
    ) {
        self.versionMajor = versionMajor
        self.versionMinor = versionMinor
        self.layoutProfile = layoutProfile
        self.featureFlags = featureFlags
        self.superclockRate = superclockRate
        self.totalDurationTicks = totalDurationTicks
        self.primaryTocOffset = primaryTocOffset
        self.provenanceSummary = provenanceSummary
        self.headerFlags = headerFlags
    }

    /// Serializes exactly 64 bytes including the trailing CRC-32C over bytes 0...59.
    public func encoded() -> Data {
        var writer = AEBinaryWriter(capacity: Self.byteCount)
        writer.write(Self.magic)
        writer.writeUInt16(versionMajor)
        writer.writeUInt16(versionMinor)
        writer.writeUInt32(layoutProfile.rawValue)
        writer.writeUInt64(featureFlags.rawValue)
        writer.writeUInt64(superclockRate)
        writer.writeUInt64(totalDurationTicks)
        writer.writeUInt64(primaryTocOffset)
        writer.writeUInt32(provenanceSummary.rawValue)
        writer.writeUInt32(headerFlags.rawValue)
        writer.writeUInt32(0) // reserved
        let crc = AECRC32C.checksum(writer.data)
        writer.writeUInt32(crc)
        return writer.data
    }

    /// Parses and strictly validates a 64-byte superblock.
    public static func decode(from data: Data) throws(AEError) -> AESuperblockHeader {
        guard data.count >= byteCount else {
            throw .malformed("Superblock truncated: \(data.count) of \(byteCount) bytes.")
        }
        let block = data.prefix(byteCount)
        let storedCRC = block.withUnsafeBytes { buffer -> UInt32 in
            let base = buffer.baseAddress!.assumingMemoryBound(to: UInt8.self)
            return UInt32(base[0x3C]) | UInt32(base[0x3D]) << 8
                | UInt32(base[0x3E]) << 16 | UInt32(base[0x3F]) << 24
        }
        let computed = Data(block.prefix(0x3C)).withUnsafeBytes { buffer in
            ae_crc32c(buffer.baseAddress, 0x3C)
        }
        guard storedCRC == computed else {
            throw AEError(
                code: .integrityFailure,
                message: String(format: "Superblock CRC mismatch: stored 0x%08X, computed 0x%08X.", storedCRC, computed)
            )
        }

        var reader: AEBinaryReader
        do {
            reader = try AEBinaryReader(data: Data(block))
        } catch {
            throw .malformed("Unable to read superblock.")
        }
        let magicBytes = try reader.readBytes(8)
        guard magicBytes == magic else {
            throw .malformed("Not an Audio Experience container (bad magic).")
        }
        let major = try reader.readUInt16()
        guard major == currentMajor else {
            throw .unsupported("Unsupported container major version \(major); this build reads v\(currentMajor).")
        }
        let minor = try reader.readUInt16()
        let rawLayout = try reader.readUInt32()
        guard let layout = AELayoutProfile(rawValue: rawLayout) else {
            throw .malformed("Unknown layout profile \(rawLayout).")
        }
        let features = AEFeatureFlags(rawValue: try reader.readUInt64())
        let rate = try reader.readUInt64()
        guard rate > 0, rate <= 4_000_000_000 else {
            throw .malformed("Implausible superclock rate \(rate).")
        }
        let duration = try reader.readUInt64()
        let toc = try reader.readUInt64()
        let prov = AEProvenanceSummary(rawValue: try reader.readUInt32())
        let headerFlags = AEHeaderFlags(rawValue: try reader.readUInt32())
        let reserved = try reader.readUInt32()
        guard reserved == 0 else {
            throw .malformed("Reserved header field must be zero in v1.0.")
        }
        _ = try reader.readUInt32()

        return AESuperblockHeader(
            versionMajor: major,
            versionMinor: minor,
            layoutProfile: layout,
            featureFlags: features,
            superclockRate: rate,
            totalDurationTicks: duration,
            primaryTocOffset: toc,
            provenanceSummary: prov,
            headerFlags: headerFlags
        )
    }

    public var isFinalized: Bool { headerFlags.contains(.finalized) }
    public var hasFooter: Bool { headerFlags.contains(.hasFooter) }
    public var isSeekable: Bool { headerFlags.contains(.seekable) }
}
