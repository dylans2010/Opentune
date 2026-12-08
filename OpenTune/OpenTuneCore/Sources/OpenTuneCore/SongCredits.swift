import Foundation

/// the track (label, copyright and contributor lines). Nothing is invented: a
public struct SongCredits: Hashable, Sendable {
    public var videoId: String
    public var title: String
    public var artists: [String]
    public var featuredArtists: [String]
    public var album: String?
    public var releaseYear: Int?
    public var releaseDate: String?
    public var genre: String?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var durationText: String?
    public var isExplicit: Bool?
    public var isLocalTrack: Bool
    public var recordLabel: String?
    public var copyright: String?
    public var producers: [String]
    public var writers: [String]
    public var sourceName: String
    public var sourceURL: URL?
    public var albumId: String?
    public var artistId: String?

    public init(
        videoId: String, title: String, artists: [String], featuredArtists: [String] = [],
        album: String? = nil, releaseYear: Int? = nil, releaseDate: String? = nil, genre: String? = nil,
        trackNumber: Int? = nil, discNumber: Int? = nil, durationText: String? = nil,
        isExplicit: Bool? = nil, isLocalTrack: Bool = false, recordLabel: String? = nil,
        copyright: String? = nil, producers: [String] = [], writers: [String] = [],
        sourceName: String, sourceURL: URL? = nil, albumId: String? = nil, artistId: String? = nil
    ) {
        self.videoId = videoId
        self.title = title
        self.artists = artists
        self.featuredArtists = featuredArtists
        self.album = album
        self.releaseYear = releaseYear
        self.releaseDate = releaseDate
        self.genre = genre
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.durationText = durationText
        self.isExplicit = isExplicit
        self.isLocalTrack = isLocalTrack
        self.recordLabel = recordLabel
        self.copyright = copyright
        self.producers = producers
        self.writers = writers
        self.sourceName = sourceName
        self.sourceURL = sourceURL
        self.albumId = albumId
        self.artistId = artistId
    }

    public var allArtists: [String] {
        var seen = Set<String>()
        var names: [String] = []
        for name in artists + featuredArtists {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
            names.append(trimmed)
        }
        return names
    }

    public var isEmptyOfPublishedCredits: Bool {
        recordLabel == nil && copyright == nil && producers.isEmpty && writers.isEmpty
    }
}

public extension SongCredits {
    struct PublishedCredits: Hashable, Sendable {
        public var recordLabel: String?
        public var copyright: String?
        public var releasedOn: String?
        public var producers: [String]
        public var writers: [String]

        public init(
            recordLabel: String? = nil, copyright: String? = nil, releasedOn: String? = nil,
            producers: [String] = [], writers: [String] = []
        ) {
            self.recordLabel = recordLabel
            self.copyright = copyright
            self.releasedOn = releasedOn
            self.producers = producers
            self.writers = writers
        }

        public var isEmpty: Bool {
            recordLabel == nil && copyright == nil && releasedOn == nil && producers.isEmpty && writers.isEmpty
        }
    }

    static func publishedCredits(from description: String) -> PublishedCredits {
        var result = PublishedCredits()
        var producers: [String] = []
        var writers: [String] = []
        let lines = description.components(separatedBy: .newlines)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let lower = line.lowercased()

            if result.recordLabel == nil, lower.hasPrefix("provided to youtube by ") {
                let value = line.dropFirst("Provided to YouTube by ".count).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { result.recordLabel = value }
                continue
            }
            if result.copyright == nil, line.hasPrefix("℗") || line.hasPrefix("©") || line.hasPrefix("(P)") || line.hasPrefix("(C)") {
                let value = String(line.dropFirst(line.hasPrefix("(P)") || line.hasPrefix("(C)") ? 3 : 1))
                    .trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { result.copyright = value }
                continue
            }
            if result.releasedOn == nil, lower.hasPrefix("released on:") {
                let value = line.dropFirst("Released on:".count).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { result.releasedOn = value }
                continue
            }

            if let (label, value) = splitContributor(line), !value.isEmpty {
                switch label {
                case "producer", "producers", "produced by", "production":
                    producers.append(value)
                case "writer", "writers", "written by", "composer", "composers", "lyricist", "lyrics by", "songwriter":
                    writers.append(value)
                default:
                    break
                }
            }
        }
        result.producers = dedupe(producers)
        result.writers = dedupe(writers)
        return result
    }

    private static func splitContributor(_ line: String) -> (String, String)? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let label = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        guard !label.isEmpty, label.count <= 24, !value.isEmpty else { return nil }
        return (label, value)
    }

    private static func dedupe(_ names: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for name in names {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }
}
