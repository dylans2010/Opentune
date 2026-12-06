import Foundation

/// Canonical, portable reference to a music track shared across social features.
/// All fields decode additively to preserve backwards compatibility with persisted records.
public struct SocialTrackRef: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    /// Primary track identifier (e.g., YouTube/Innertube videoId or catalog ID).
    public var id: String
    /// Optional explicit videoId if distinct from `id`.
    public var videoId: String?
    public var title: String
    public var artist: String
    public var album: String?
    public var durationSeconds: Double?
    public var artworkURL: URL?
    public var isrc: String?
    /// External provider links keyed by provider identifier (e.g. "youtube", "appleMusic", "spotify").
    public var externalLinks: [String: URL]
    public var schemaVersion: Int

    public init(
        id: String,
        videoId: String? = nil,
        title: String,
        artist: String,
        album: String? = nil,
        durationSeconds: Double? = nil,
        artworkURL: URL? = nil,
        isrc: String? = nil,
        externalLinks: [String: URL] = [:],
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.id = id
        self.videoId = videoId ?? id
        self.title = title
        self.artist = artist
        self.album = album
        self.durationSeconds = durationSeconds
        self.artworkURL = artworkURL
        self.isrc = isrc
        self.externalLinks = externalLinks
        self.schemaVersion = schemaVersion
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case videoId
        case title
        case artist
        case album
        case durationSeconds
        case artworkURL
        case isrc
        case externalLinks
        case schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedId = try container.decodeIfPresent(String.self, forKey: .id)
        let decodedVideoId = try container.decodeIfPresent(String.self, forKey: .videoId)
        guard let resolvedId = decodedId ?? decodedVideoId, !resolvedId.isEmpty else {
            throw DecodingError.dataCorruptedError(
                forKey: .id,
                in: container,
                debugDescription: "SocialTrackRef requires either id or videoId."
            )
        }
        self.id = resolvedId
        self.videoId = decodedVideoId ?? resolvedId
        self.title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.artist = try container.decodeIfPresent(String.self, forKey: .artist) ?? ""
        self.album = try container.decodeIfPresent(String.self, forKey: .album)
        self.durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds)
        self.artworkURL = try container.decodeIfPresent(URL.self, forKey: .artworkURL)
        self.isrc = try container.decodeIfPresent(String.self, forKey: .isrc)
        self.externalLinks = try container.decodeIfPresent([String: URL].self, forKey: .externalLinks) ?? [:]
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}
