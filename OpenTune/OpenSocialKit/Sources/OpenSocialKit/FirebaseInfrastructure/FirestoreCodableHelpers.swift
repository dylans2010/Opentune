import Foundation
@preconcurrency import FirebaseFirestore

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

public enum FirestoreCodableHelpers {
    public static func makeJSONEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    public static func makeJSONDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }

    public static func encodeToDictionary<T: Encodable>(_ value: T) throws -> [String: Any] {
        do {
            return try Firestore.Encoder().encode(value)
        } catch {
            throw SocialError.encodingError(error.localizedDescription)
        }
    }

    public static func decode<T: Decodable>(_ type: T.Type, from dictionary: [String: Any]) throws -> T {
        do {
            return try Firestore.Decoder().decode(type, from: dictionary)
        } catch {
            throw SocialError.decodingError(error.localizedDescription)
        }
    }

    public static func decode<T: Decodable>(_ type: T.Type, from snapshot: DocumentSnapshot) throws -> T {
        guard snapshot.exists, let data = snapshot.data() else {
            throw SocialError.notFound("Document \(snapshot.documentID) does not exist.")
        }
        return try decode(type, from: data)
    }

    public static func chunkedForInQuery<T>(_ values: [T], chunkSize: Int = SocialQueryLimits.maxInFilterBatchSize) -> [[T]] {
        let size = max(1, min(chunkSize, SocialQueryLimits.maxInFilterBatchSize))
        guard !values.isEmpty else { return [] }
        return stride(from: 0, to: values.count, by: size).map {
            Array(values[$0..<min($0 + size, values.count)])
        }
    }
}
