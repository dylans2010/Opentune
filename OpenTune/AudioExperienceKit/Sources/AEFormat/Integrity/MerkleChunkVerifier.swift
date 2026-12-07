import Foundation
import AEFoundation

// MARK: - Merkle tree

/// A SHA-256 Merkle tree over packet payloads.
///
/// Leaves are domain-separated (`0x00 || payload`) and internal nodes are `0x01 || left || right`,
/// which prevents second-preimage confusion between a leaf and an internal node.
public struct AEMerkleTree: Sendable, Hashable {
    public let leaves: [[UInt8]]
    public let root: [UInt8]

    public init(leaves: [[UInt8]]) {
        self.leaves = leaves
        self.root = Self.root(leaves: leaves)
    }

    init(leaves: [[UInt8]], root: [UInt8]) {
        self.leaves = leaves
        self.root = root
    }

    public static func build(packetData: [Data]) -> AEMerkleTree {
        AEMerkleTree(leaves: packetData.map { leafHash($0) })
    }

    public static func leafHash(_ data: Data) -> [UInt8] {
        var buffer = Data([0x00])
        buffer.append(data)
        return AESHA256.digest(buffer)
    }

    public static func nodeHash(_ left: [UInt8], _ right: [UInt8]) -> [UInt8] {
        var buffer = Data([0x01])
        buffer.append(contentsOf: left)
        buffer.append(contentsOf: right)
        return AESHA256.digest(buffer)
    }

    private static func root(leaves: [[UInt8]]) -> [UInt8] {
        guard !leaves.isEmpty else {
            return AESHA256.digest(Data([0x00]))
        }
        var level = leaves
        while level.count > 1 {
            var next: [[UInt8]] = []
            next.reserveCapacity((level.count + 1) / 2)
            var index = 0
            while index < level.count {
                let left = level[index]
                let right = index + 1 < level.count ? level[index + 1] : left
                next.append(nodeHash(left, right))
                index += 2
            }
            level = next
        }
        return level[0]
    }

    /// Recomputes every leaf hash and the root from payloads.
    public func matches(packetData: [Data]) -> Bool {
        let rebuilt = AEMerkleTree.build(packetData: packetData)
        guard rebuilt.leaves.count == leaves.count else { return false }
        guard zip(rebuilt.leaves, leaves).allSatisfy({ $0 == $1 }) else { return false }
        return rebuilt.root == root
    }
}

// MARK: - MRKL chunk

/// Encodes and verifies the `MRKL` chunk.
public enum AEMerkleChunkVerifier {
    public static func encode(_ tree: AEMerkleTree) throws(AEError) -> Data {
        guard tree.leaves.count <= AELimits.maximumSeekEntries else { throw .limit("Too many Merkle leaves.") }
        guard tree.root.count == 32 else { throw .invalid("Merkle root must be 32 bytes.") }
        var writer = AEBinaryWriter(capacity: 36 + tree.leaves.count * 32)
        writer.writeUInt32(UInt32(tree.leaves.count))
        writer.write(tree.root)
        for leaf in tree.leaves {
            guard leaf.count == 32 else { throw .invalid("Merkle leaf must be 32 bytes.") }
            writer.write(leaf)
        }
        return writer.data
    }

    public static func decode(_ payload: Data) throws(AEError) -> AEMerkleTree {
        var reader = try AEBinaryReader(data: payload)
        let count = Int(try reader.readUInt32())
        guard count <= AELimits.maximumSeekEntries, count <= reader.remaining / 32 else {
            throw .malformed("Merkle leaf count \(count) exceeds payload.")
        }
        let root = try reader.readBytes(32)
        var leaves: [[UInt8]] = []
        leaves.reserveCapacity(count)
        for _ in 0..<count { leaves.append(try reader.readBytes(32)) }
        let tree = AEMerkleTree(leaves: leaves, root: root)
        guard tree.root == AEMerkleTree(leaves: leaves).root else {
            throw AEError(code: .integrityFailure, message: "Merkle root does not match its leaves.")
        }
        return tree
    }

    /// Verifies packet payloads against a decoded tree. Returns the first mismatching index.
    public static func verify(packetData: [Data], tree: AEMerkleTree) -> Int? {
        guard packetData.count == tree.leaves.count else { return min(packetData.count, tree.leaves.count) }
        for (index, payload) in packetData.enumerated() {
            if AEMerkleTree.leafHash(payload) != tree.leaves[index] { return index }
        }
        return nil
    }
}
