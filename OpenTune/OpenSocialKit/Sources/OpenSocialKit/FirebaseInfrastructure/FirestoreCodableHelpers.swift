import Foundation
@preconcurrency import FirebaseFirestore

/// Bounded query limits enforced across OpenSocialKit to keep Firestore reads predictable and cheap.
public enum SocialQueryLimits {
    public static let defaultPageSize = 30
    public static let maxPageSize = 100
    public static let maxFriendsQuery = 250
    public static let maxConversationMessagesPage = 50
    public static let maxPlaylistTracksBatch = 100
    public static let maxSearchResults = 25
    public static let maxNotificationsPage = 40
    public static let maxRevisionsPage = 50
    public static let maxInFilterBatchSize = 30
}

/// Clean Codable encode/decode helpers for Firestore dictionaries and JSON payloads.
public enum FirestoreCodableHelpers {
    /// Shared JSON encoder configured with ISO-8601 fractional-second dates.
    public static func makeJSONEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    /// Shared JSON decoder matching `makeJSONEncoder()`.
    public static func makeJSONDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }

    /// Encodes a `Codable` value into a Firestore-compatible `[String: Any]` dictionary.
    public static func encodeToDictionary<T: Encodable>(_ value: T) throws -> [String: Any] {
        do {
            return try Firestore.Encoder().encode(value)
        } catch {
            throw SocialError.encodingError(error.localizedDescription)
        }
    }

    /// Decodes a `Codable` value from a Firestore `[String: Any]` dictionary.
    public static func decode<T: Decodable>(_ type: T.Type, from dictionary: [String: Any]) throws -> T {
        do {
            return try Firestore.Decoder().decode(type, from: dictionary)
        } catch {
            throw SocialError.decodingError(error.localizedDescription)
        }
    }

    /// Decodes a `Codable` value from a Firestore `DocumentSnapshot`.
    public static func decode<T: Decodable>(_ type: T.Type, from snapshot: DocumentSnapshot) throws -> T {
        guard snapshot.exists, let data = snapshot.data() else {
            throw SocialError.notFound("Document \(snapshot.documentID) does not exist.")
        }
        return try decode(type, from: data)
    }

    /// Splits a list of IDs into chunks compatible with Firestore `in` / `array-contains-any` limits.
    public static func chunkedForInQuery<T>(_ values: [T], chunkSize: Int = SocialQueryLimits.maxInFilterBatchSize) -> [[T]] {
        let size = max(1, min(chunkSize, SocialQueryLimits.maxInFilterBatchSize))
        guard !values.isEmpty else { return [] }
        return stride(from: 0, to: values.count, by: size).map {
            Array(values[$0..<min($0 + size, values.count)])
        }
    }
}
