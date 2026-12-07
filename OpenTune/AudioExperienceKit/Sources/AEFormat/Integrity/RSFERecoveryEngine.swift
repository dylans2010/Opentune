import Foundation
import AEFoundation

// MARK: - GF(2^8)

/// Arithmetic in GF(2^8) with the AES/Rijndael polynomial 0x11D and generator 2.
struct AEGaloisField256: Sendable {
    private static let tables: ([UInt8], [UInt8]) = {
        var exp = [UInt8](repeating: 0, count: 512)
        var log = [UInt8](repeating: 0, count: 256)
        var value: UInt16 = 1
        for index in 0..<255 {
            exp[index] = UInt8(value)
            log[Int(UInt8(value))] = UInt8(index)
            value <<= 1
            if value & 0x100 != 0 { value ^= 0x11D }
        }
        for index in 255..<512 { exp[index] = exp[index - 255] }
        return (exp, log)
    }()

    static func multiply(_ a: UInt8, _ b: UInt8) -> UInt8 {
        if a == 0 || b == 0 { return 0 }
        let tables = Self.tables
        let sum = Int(tables.1[Int(a)]) + Int(tables.1[Int(b)])
        return tables.0[sum]
    }

    static func divide(_ a: UInt8, _ b: UInt8) -> UInt8 {
        if b == 0 { return 0 }
        if a == 0 { return 0 }
        let tables = Self.tables
        var index = Int(tables.1[Int(a)]) - Int(tables.1[Int(b)])
        if index < 0 { index += 255 }
        return tables.0[index]
    }

    static func power(_ base: UInt8, _ exponent: Int) -> UInt8 {
        if exponent == 0 { return 1 }
        if base == 0 { return 0 }
        let tables = Self.tables
        let index = (Int(tables.1[Int(base)]) * exponent) % 255
        return tables.0[index]
    }
}

// MARK: - RSFE payload

/// The payload of the `RSFE` chunk: parity shards protecting a contiguous byte range.
public struct AERSFEProtectedRegion: Sendable, Hashable {
    public static let currentVersion: UInt8 = 1

    /// Absolute byte offset in the container of the protected range.
    public var rangeStart: UInt64
    /// Length of the protected range in bytes.
    public var rangeLength: UInt64
    public var shardSize: UInt32
    public var dataShardCount: UInt32
    public var parityShardCount: UInt32
    public var parity: Data

    public init(
        rangeStart: UInt64,
        rangeLength: UInt64,
        shardSize: UInt32,
        dataShardCount: UInt32,
        parityShardCount: UInt32,
        parity: Data
    ) {
        self.rangeStart = rangeStart
        self.rangeLength = rangeLength
        self.shardSize = shardSize
        self.dataShardCount = dataShardCount
        self.parityShardCount = parityShardCount
        self.parity = parity
    }

    public var totalShardCount: Int { Int(dataShardCount) + Int(parityShardCount) }

    public func encoded() -> Data {
        var writer = AEBinaryWriter(capacity: 32 + parity.count)
        writer.writeUInt8(Self.currentVersion)
        writer.writeUInt64(rangeStart)
        writer.writeUInt64(rangeLength)
        writer.writeUInt32(shardSize)
        writer.writeUInt32(dataShardCount)
        writer.writeUInt32(parityShardCount)
        writer.writeUInt32(UInt32(parity.count))
        writer.write(parity)
        return writer.data
    }

    public static func decode(_ data: Data) throws(AEError) -> AERSFEProtectedRegion {
        var reader = try AEBinaryReader(data: data)
        let version = try reader.readUInt8()
        guard version == currentVersion else { throw .unsupported("Unknown RSFE version \(version).") }
        let rangeStart = try reader.readUInt64()
        let rangeLength = try reader.readUInt64()
        let shardSize = try reader.readUInt32()
        let dataShards = try reader.readUInt32()
        let parityShards = try reader.readUInt32()
        let parityLength = Int(try reader.readUInt32())
        guard dataShards > 0, parityShards > 0, dataShards + parityShards <= 255 else {
            throw .malformed("Invalid RSFE shard counts.")
        }
        guard shardSize > 0, shardSize <= 64 * 1024 * 1024 else {
            throw .malformed("Invalid RSFE shard size \(shardSize).")
        }
        guard parityLength == Int(parityShards) * Int(shardSize) else {
            throw .malformed("RSFE parity length does not match shard geometry.")
        }
        guard parityLength <= AELimits.maximumChunkPayloadBytes, parityLength <= reader.remaining else {
            throw .limit("RSFE parity exceeds payload.")
        }
        let parity = try reader.readData(parityLength)
        return AERSFEProtectedRegion(
            rangeStart: rangeStart,
            rangeLength: rangeLength,
            shardSize: shardSize,
            dataShardCount: dataShards,
            parityShardCount: parityShards,
            parity: parity
        )
    }
}

// MARK: - Codec

/// Systematic Reed-Solomon erasure coding over GF(2^8).
///
/// Data shards are transmitted unchanged; parity shard `j` is the evaluation of the message
/// polynomial at point `j + 1`. Because the data rows are the identity and the parity rows are
/// distinct Vandermonde rows, any `k` of the `k + m` shards reconstruct the data.
public enum AERSFECodec {

    public static func shardGeometry(
        byteCount: Int,
        requestedParity: Int,
        preferredShardSize: Int = 4096
    ) throws(AEError) -> (shardSize: Int, dataShards: Int, parityShards: Int) {
        guard byteCount > 0 else { throw .invalid("Cannot protect an empty range.") }
        guard requestedParity > 0, requestedParity < 255 else {
            throw .invalid("Parity shard count must be 1...254.")
        }
        let parity = min(requestedParity, 254)
        let maxDataShards = 255 - parity
        var shardSize = max(1, min(preferredShardSize, Int(UInt32.max)))
        var dataShards = (byteCount + shardSize - 1) / shardSize
        if dataShards > maxDataShards {
            shardSize = (byteCount + maxDataShards - 1) / maxDataShards
            dataShards = (byteCount + shardSize - 1) / shardSize
        }
        guard dataShards >= 1, dataShards <= maxDataShards else {
            throw .limit("Range cannot be protected with \(parity) parity shards.")
        }
        return (shardSize, dataShards, parity)
    }

    /// Protects `data` (which lives at absolute offset `rangeStart`) and returns the chunk payload.
    public static func protect(
        data: Data,
        parityShardCount: Int,
        rangeStart: UInt64,
        preferredShardSize: Int = 4096
    ) throws(AEError) -> AERSFEProtectedRegion {
        let geometry = try shardGeometry(
            byteCount: data.count,
            requestedParity: parityShardCount,
            preferredShardSize: preferredShardSize
        )
        let shards = split(data, shardSize: geometry.shardSize, count: geometry.dataShards)
        let parity = parityShards(for: shards, parityCount: geometry.parityShards, shardSize: geometry.shardSize)
        var parityData = Data()
        parityData.reserveCapacity(parity.count * geometry.shardSize)
        for shard in parity { parityData.append(contentsOf: shard) }
        return AERSFEProtectedRegion(
            rangeStart: rangeStart,
            rangeLength: UInt64(data.count),
            shardSize: UInt32(geometry.shardSize),
            dataShardCount: UInt32(geometry.dataShards),
            parityShardCount: UInt32(geometry.parityShards),
            parity: parityData
        )
    }

    /// Reconstructs the protected range. Missing or corrupt shards are passed as `nil`.
    /// Throws when more than `parityShardCount` shards are unavailable.
    public static func recover(
        shards: [Data?],
        region: AERSFEProtectedRegion
    ) throws(AEError) -> Data {
        let dataCount = Int(region.dataShardCount)
        let parityCount = Int(region.parityShardCount)
        let shardSize = Int(region.shardSize)
        guard shards.count == dataCount + parityCount else {
            throw .invalid("Expected \(dataCount + parityCount) shards, received \(shards.count).")
        }
        var available: [(row: Int, data: Data)] = []
        for index in 0..<shards.count {
            guard let shard = shards[index] else { continue }
            guard shard.count == shardSize else { throw .invalid("Shard \(index) has an invalid length.") }
            available.append((index, shard))
        }
        guard available.count >= dataCount else {
            throw AEError(
                code: .integrityFailure,
                message: "Only \(available.count) of \(dataCount) required shards are available."
            )
        }
        // Choose a solvable set of rows deterministically.
        for start in 0...(available.count - dataCount) {
            let selection = Array(available[start..<(start + dataCount)])
            guard let matrix = try? invertibleMatrix(rows: selection.map(\.row), dataCount: dataCount) else {
                continue
            }
            let inverse = matrix
            var result: [Data] = []
            for dataIndex in 0..<dataCount {
                var shard = [UInt8](repeating: 0, count: shardSize)
                for column in 0..<dataCount {
                    let coefficient = inverse[dataIndex][column]
                    if coefficient == 0 { continue }
                    let source = selection[column].data
                    for offset in 0..<shardSize {
                        shard[offset] ^= AEGaloisField256.multiply(coefficient, source[offset])
                    }
                }
                result.append(Data(shard))
            }
            var combined = Data()
            combined.reserveCapacity(dataCount * shardSize)
            for shard in result { combined.append(shard) }
            let length = Int(region.rangeLength)
            guard length <= combined.count else {
                throw .malformed("RSFE range length exceeds reconstructed data.")
            }
            return combined.prefix(length)
        }
        throw AEError(code: .integrityFailure, message: "The available shard set is singular.")
    }

    // MARK: Internals

    private static func split(_ data: Data, shardSize: Int, count: Int) -> [Data] {
        var shards: [Data] = []
        shards.reserveCapacity(count)
        var offset = 0
        for _ in 0..<count {
            let end = min(offset + shardSize, data.count)
            var shard = Data(count: shardSize)
            if offset < data.count {
                shard = data.subdata(in: offset..<end)
                if shard.count < shardSize {
                    shard.append(Data(count: shardSize - shard.count))
                }
            }
            shards.append(shard)
            offset = end
        }
        return shards
    }

    private static func parityShards(for dataShards: [Data], parityCount: Int, shardSize: Int) -> [Data] {
        var output: [Data] = []
        output.reserveCapacity(parityCount)
        let k = dataShards.count
        for parityIndex in 0..<parityCount {
            var shard = [UInt8](repeating: 0, count: shardSize)
            for dataIndex in 0..<k {
                let coefficient = AEGaloisField256.power(UInt8(parityIndex + 1), dataIndex)
                if coefficient == 0 { continue }
                let source = dataShards[dataIndex]
                for offset in 0..<shardSize {
                    shard[offset] ^= AEGaloisField256.multiply(coefficient, source[offset])
                }
            }
            output.append(Data(shard))
        }
        return output
    }

    private static func evaluationRow(_ row: Int, dataCount: Int) -> [UInt8] {
        (0..<dataCount).map { AEGaloisField256.power(UInt8(row + 1), $0) }
    }

    private static func invertibleMatrix(rows: [Int], dataCount: Int) throws(AEError) -> [[UInt8]] {
        var matrix: [[UInt8]] = rows.map { row in
            row < dataCount
                ? (0..<dataCount).map { $0 == row ? 1 : 0 }
                : evaluationRow(row - dataCount, dataCount: dataCount)
        }
        var inverse: [[UInt8]] = (0..<dataCount).map { index in
            (0..<dataCount).map { $0 == index ? 1 : 0 }
        }
        for column in 0..<dataCount {
            var pivot = column
            while pivot < dataCount, matrix[pivot][column] == 0 { pivot += 1 }
            guard pivot < dataCount else {
                throw AEError(code: .integrityFailure, message: "Singular Reed-Solomon matrix.")
            }
            if pivot != column {
                matrix.swapAt(pivot, column)
                inverse.swapAt(pivot, column)
            }
            let scale = matrix[column][column]
            guard scale != 0 else {
                throw AEError(code: .integrityFailure, message: "Zero pivot while inverting the shard matrix.")
            }
            let inverseScale = AEGaloisField256.divide(1, scale)
            for index in 0..<dataCount {
                matrix[column][index] = AEGaloisField256.multiply(matrix[column][index], inverseScale)
                inverse[column][index] = AEGaloisField256.multiply(inverse[column][index], inverseScale)
            }
            for row in 0..<dataCount where row != column {
                let factor = matrix[row][column]
                if factor == 0 { continue }
                for index in 0..<dataCount {
                    matrix[row][index] ^= AEGaloisField256.multiply(factor, matrix[column][index])
                    inverse[row][index] ^= AEGaloisField256.multiply(factor, inverse[column][index])
                }
            }
        }
        return inverse
    }
}
