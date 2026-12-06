import CryptoKit
import Foundation

/// Shared JSON coding and integrity helpers.
public enum CloudCoding {
    public static func makeEncoder(sortedKeys: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if sortedKeys {
            encoder.outputFormatting = [.sortedKeys]
        }
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public static func encode<T: Encodable>(_ value: T, sortedKeys: Bool = false) throws -> Data {
        do {
            return try makeEncoder(sortedKeys: sortedKeys).encode(value)
        } catch {
            throw CloudError.invalidPayload("Value could not be encoded for the cloud.")
        }
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try makeDecoder().decode(type, from: data)
        } catch {
            throw CloudError.decoding("The data does not match the expected schema.")
        }
    }
}

/// SHA-256 integrity digests for snapshots, documents and archives.
public enum CloudDigest {
    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256Hex(of string: String) -> String {
        sha256Hex(Data(string.utf8))
    }
}

/// zlib compression for larger account artifacts.
public enum CloudCompression {
    public static func compress(_ data: Data) throws -> Data {
        do {
            return try (data as NSData).compressed(using: .zlib) as Data
        } catch {
            throw CloudError.invalidPayload("Intelligence payload could not be compressed.")
        }
    }

    public static func decompress(_ data: Data) throws -> Data {
        do {
            return try (data as NSData).decompressed(using: .zlib) as Data
        } catch {
            throw CloudError.decoding("Intelligence payload could not be decompressed.")
        }
    }
}

/// Stable, sortable identifiers for events and operations.
public enum CloudUUID {
    public static func string() -> String {
        UUID().uuidString.lowercased()
    }
}

/// ISO-8601 string used for audit and diagnostic surfaces.
public enum CloudDateFormatting {
    public static func iso8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}
