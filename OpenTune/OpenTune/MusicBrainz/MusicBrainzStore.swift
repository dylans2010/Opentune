import Foundation
import OpenTuneCore

struct MusicBrainzEntityLink: Codable, Hashable, Sendable, Identifiable {
    enum LocalKind: String, Codable, Sendable {
        case song, album, artist
    }

    var id: String { "\(localKind.rawValue):\(localID)" }
    var localID: String
    var localKind: LocalKind
    var entityType: MusicBrainzEntityType
    var mbid: String
    var title: String
    var confidence: Double
    var matchedFields: [String]
    var verifiedAt: Date
    var ambiguous: Bool
    var schemaVersion: Int?
}

struct MusicBrainzFieldProvenance: Codable, Hashable, Sendable {
    var field: String
    var source: String
    var confidence: Double
    var verifiedAt: Date
}

struct MusicBrainzEnrichmentRecord: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var entityLinkID: String
    var fields: [String: String]
    var provenance: [MusicBrainzFieldProvenance]
    var updatedAt: Date
}

struct SavedMusicBrainzRelease: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var releaseGroupID: String
    var releaseID: String?
    var title: String
    var artistName: String
    var releaseDate: MusicBrainzPartialDate
    var primaryType: String?
    var secondaryTypes: [String]
    var releaseCountry: String?
    var labelName: String?
    var artworkURL: String?
    var savedAt: Date
    var followsRelease: Bool
    var reminderEnabled: Bool
    var reminderNotificationID: String?
    var lastVerifiedAt: Date?
    var playableSongID: String?

    init(
        releaseGroup: MusicBrainzReleaseGroup,
        release: MusicBrainzRelease? = nil,
        artworkURL: String? = nil,
        reminderEnabled: Bool = true
    ) {
        self.id = release?.id ?? releaseGroup.id
        self.releaseGroupID = releaseGroup.id
        self.releaseID = release?.id
        self.title = release?.title ?? releaseGroup.title
        self.artistName = release?.artistNames.isEmpty == false ? release?.artistNames ?? "" : releaseGroup.artistNames
        self.releaseDate = release?.date ?? releaseGroup.firstReleaseDate ?? MusicBrainzPartialDate(nil)
        self.primaryType = releaseGroup.primaryType
        self.secondaryTypes = releaseGroup.secondaryTypes ?? []
        self.releaseCountry = release?.country
        self.labelName = release?.labelInfo?.compactMap { $0.label?.name }.first
        self.artworkURL = artworkURL
        self.savedAt = Date()
        self.followsRelease = true
        self.reminderEnabled = reminderEnabled
        self.reminderNotificationID = nil
        self.lastVerifiedAt = nil
        self.playableSongID = nil
    }
}

actor MusicBrainzStore {
    private let directory: URL
    private var links: [String: MusicBrainzEntityLink] = [:]
    private var enrichments: [String: MusicBrainzEnrichmentRecord] = [:]
    private var savedReleases: [String: SavedMusicBrainzRelease] = [:]
    private var loaded = false

    init(directory: URL? = nil) {
        self.directory = directory ?? OpenTuneCacheLocations.authoritativeRoot.appendingPathComponent("MusicBrainz", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        links = read([String: MusicBrainzEntityLink].self, name: "entity-links.json") ?? [:]
        enrichments = read([String: MusicBrainzEnrichmentRecord].self, name: "metadata-enrichment.json") ?? [:]
        savedReleases = read([String: SavedMusicBrainzRelease].self, name: "saved-releases.json") ?? [:]
    }

    private func read<Value: Decodable>(_ type: Value.Type, name: String) -> Value? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    private func write<Value: Encodable>(_ value: Value, name: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    func link(localKind: MusicBrainzEntityLink.LocalKind, localID: String) -> MusicBrainzEntityLink? {
        loadIfNeeded()
        return links["\(localKind.rawValue):\(localID)"]
    }

    func storeLink(_ link: MusicBrainzEntityLink) {
        loadIfNeeded()
        links[link.id] = link
        write(links, name: "entity-links.json")
    }

    func removeLinks(matching predicate: (MusicBrainzEntityLink) -> Bool) {
        loadIfNeeded()
        for (key, value) in links where predicate(value) {
            links.removeValue(forKey: key)
        }
        write(links, name: "entity-links.json")
    }

    func allLinks() -> [MusicBrainzEntityLink] {
        loadIfNeeded()
        return Array(links.values)
    }

    func storeEnrichment(_ record: MusicBrainzEnrichmentRecord) {
        loadIfNeeded()
        enrichments[record.id] = record
        write(enrichments, name: "metadata-enrichment.json")
    }

    func enrichment(id: String) -> MusicBrainzEnrichmentRecord? {
        loadIfNeeded()
        return enrichments[id]
    }

    func allEnrichments() -> [MusicBrainzEnrichmentRecord] {
        loadIfNeeded()
        return Array(enrichments.values)
    }

    func savedRelease(id: String) -> SavedMusicBrainzRelease? {
        loadIfNeeded()
        return savedReleases[id]
    }

    func allSavedReleases() -> [SavedMusicBrainzRelease] {
        loadIfNeeded()
        return savedReleases.values.sorted { lhs, rhs in
            switch (lhs.releaseDate.date, rhs.releaseDate.date) {
            case let (l?, r?): return l < r
            case (nil, .some): return false
            case (.some, nil): return true
            default: return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        }
    }

    func storeSavedRelease(_ release: SavedMusicBrainzRelease) {
        loadIfNeeded()
        savedReleases[release.id] = release
        write(savedReleases, name: "saved-releases.json")
    }

    func removeSavedRelease(id: String) {
        loadIfNeeded()
        savedReleases.removeValue(forKey: id)
        write(savedReleases, name: "saved-releases.json")
    }

    func removeAllMusicBrainzContent() {
        links.removeAll()
        enrichments.removeAll()
        write(links, name: "entity-links.json")
        write(enrichments, name: "metadata-enrichment.json")
        // Saved releases are user data and remain on disk, but callers hide them while the flag is off.
    }
}
