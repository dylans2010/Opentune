import Foundation

/// Compresses sorted posting document IDs with delta encoding plus base-128
/// varints. The format is stable and byte-comparable, so a caller can store the
/// blob and ask for the original IDs back.
enum SKIPostingsCompressor {
    /// Delta + varint encode. `ids` must be sorted ascending.
    static func encode(_ ids: [Int]) -> Data {
        var data = Data()
        var previous = 0
        for id in ids {
            let delta = id - previous
            previous = id
            guard delta >= 0 else { continue }
            var value = UInt64(delta)
            while value >= 0x80 {
                data.append(UInt8(value & 0x7F) | 0x80)
                value >>= 7
            }
            data.append(UInt8(value))
        }
        return data
    }

    /// Rebuilds the ascending document IDs. Malformed trailing bytes stop the
    /// decode instead of producing a wrong id.
    static func decode(_ data: Data) -> [Int] {
        var ids: [Int] = []
        var previous = 0
        var value: UInt64 = 0
        var shift: UInt64 = 0
        for byte in data {
            value |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 {
                previous += Int(value)
                ids.append(previous)
                value = 0
                shift = 0
            } else {
                shift += 7
                if shift > 63 { return ids }
            }
        }
        return ids
    }
}
