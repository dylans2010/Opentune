import Foundation

/// Self-describing blob for `WCSession.sendMessageData`: a snapshot manifest
/// followed by the compressed snapshot payload, packed into one `Data`.
///
/// Layout (all integers big-endian):
///   bytes 0..<4   magic "LWSS"
///   bytes 4..<8   manifest JSON length (UInt32)
///   bytes 8..<8+n manifest JSON
///   bytes 8+n...  compressed snapshot data
///
/// The blob carries everything the receiver needs to validate and import —
/// no separate manifest message or ordering assumptions required.
public enum WSEInlineSnapshot {
    public enum InlineError: Error, Equatable {
        case malformed
        case manifestTooLarge
        case payloadTooLarge
    }

    private static let magic: [UInt8] = [0x4C, 0x57, 0x53, 0x53] // "LWSS"
    private static let version: UInt8 = 1

    public static func pack(manifest: WSESnapshotManifest, compressedData: Data) throws -> Data {
        let manifestData = try WSECodec.encode(manifest)
        guard manifestData.count <= Int(UInt32.max) else { throw InlineError.manifestTooLarge }
        guard compressedData.count <= WSEConstants.maximumSnapshotBytes else { throw InlineError.payloadTooLarge }
        var blob = Data(capacity: 8 + manifestData.count + compressedData.count)
        blob.append(contentsOf: magic)
        var length = UInt32(manifestData.count).bigEndian
        blob.append(Data(bytes: &length, count: 4))
        blob.append(version)
        blob.append(contentsOf: manifestData)
        blob.append(compressedData)
        return blob
    }

    public static func unpack(_ blob: Data) throws -> (manifest: WSESnapshotManifest, compressedData: Data) {
        guard blob.count >= 9 else { throw InlineError.malformed }
        let bytes = [UInt8](blob)
        guard Array(bytes[0..<4]) == magic else { throw InlineError.malformed }
        let length = bytes[4..<8].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard bytes[8] == version else { throw InlineError.malformed }
        let manifestLength = Int(length)
        let manifestEnd = 9 + manifestLength
        guard manifestEnd <= bytes.count else { throw InlineError.malformed }
        let manifestData = Data(bytes[9..<manifestEnd])
        let manifest = try WSECodec.decode(WSESnapshotManifest.self, from: manifestData)
        let compressedData = Data(bytes[manifestEnd...])
        return (manifest, compressedData)
    }
}
