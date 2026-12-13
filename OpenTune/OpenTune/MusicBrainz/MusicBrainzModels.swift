import Foundation

enum MusicBrainzEntityType: String, Codable, CaseIterable, Hashable, Sendable {
    case artist
    case recording
    case release
    case releaseGroup = "release-group"
    case work
    case label
    case area
    case place
    case event
    case instrument
    case series
    case tag
    case url

    var title: String {
        switch self {
        case .artist: return String(localized: "Artist")
        case .recording: return String(localized: "Recording")
        case .release: return String(localized: "Release")
        case .releaseGroup: return String(localized: "Release Group")
        case .work: return String(localized: "Work")
        case .label: return String(localized: "Label")
        case .area: return String(localized: "Area")
        case .place: return String(localized: "Place")
        case .event: return String(localized: "Event")
        case .instrument: return String(localized: "Instrument")
        case .series: return String(localized: "Series")
        case .tag: return String(localized: "Tag")
        case .url: return String(localized: "URL")
        }
    }
}

struct MusicBrainzPartialDate: Codable, Hashable, Sendable, Comparable {
    var rawValue: String

    init(_ rawValue: String?) {
        self.rawValue = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(try? container.decode(String.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    var isEmpty: Bool { rawValue.isEmpty }

    var precision: Precision {
        if rawValue.range(of: #"^\d{4}$"#, options: .regularExpression) != nil { return .year }
        if rawValue.range(of: #"^\d{4}-\d{2}$"#, options: .regularExpression) != nil { return .month }
        if rawValue.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil { return .day }
        return .unknown
    }

    var date: Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        switch precision {
        case .year:
            guard let year = Int(rawValue) else { return nil }
            return calendar.date(from: DateComponents(year: year, month: 1, day: 1))
        case .month:
            let parts = rawValue.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 2 else { return nil }
            return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: 1))
        case .day:
            let parts = rawValue.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { return nil }
            return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        case .unknown:
            return nil
        }
    }

    var displayText: String {
        guard let date else { return rawValue.isEmpty ? String(localized: "Unknown date") : rawValue }
        let style: Date.FormatStyle.DateStyle = precision == .day ? .long : .abbreviated
        if precision == .year { return rawValue }
        if precision == .month {
            return date.formatted(.dateTime.month(.wide).year())
        }
        return date.formatted(date: style, time: .omitted)
    }

    static func < (lhs: MusicBrainzPartialDate, rhs: MusicBrainzPartialDate) -> Bool {
        switch (lhs.date, rhs.date) {
        case let (l?, r?): return l < r
        case (nil, .some): return false
        case (.some, nil): return true
        default: return lhs.rawValue < rhs.rawValue
        }
    }

    enum Precision: String, Codable, Hashable, Sendable {
        case year, month, day, unknown
    }
}

struct MusicBrainzArtistReference: Codable, Hashable, Sendable {
    var id: String
    var name: String
    var sortName: String?
    var disambiguation: String?
    var type: String?

    enum CodingKeys: String, CodingKey {
        case id, name, disambiguation, type
        case sortName = "sort-name"
    }
}

struct MusicBrainzArtistCredit: Codable, Hashable, Sendable {
    var name: String?
    var joinPhrase: String?
    var artist: MusicBrainzArtistReference?

    enum CodingKeys: String, CodingKey {
        case name, artist
        case joinPhrase = "joinphrase"
    }
}

struct MusicBrainzAlias: Codable, Hashable, Sendable {
    var name: String?
    var sortName: String?
    var type: String?
    var locale: String?
    var primary: Bool?
    var beginDate: MusicBrainzPartialDate?
    var endDate: MusicBrainzPartialDate?

    enum CodingKeys: String, CodingKey {
        case name, type, locale, primary
        case sortName = "sort-name"
        case beginDate = "begin-date"
        case endDate = "end-date"
    }
}

struct MusicBrainzTag: Codable, Hashable, Sendable {
    var name: String
    var count: Int?
}

struct MusicBrainzArea: Codable, Hashable, Sendable {
    var id: String?
    var name: String?
    var type: String?
    var iso3166_1Codes: [String]?

    enum CodingKeys: String, CodingKey {
        case id, name, type
        case iso3166_1Codes = "iso-3166-1-codes"
    }
}

struct MusicBrainzLifeSpan: Codable, Hashable, Sendable {
    var begin: MusicBrainzPartialDate?
    var end: MusicBrainzPartialDate?
    var ended: Bool?
}

struct MusicBrainzURLReference: Codable, Hashable, Sendable {
    var id: String?
    var resource: String?
}

struct MusicBrainzReleaseReference: Codable, Hashable, Sendable {
    var id: String
    var title: String
    var date: MusicBrainzPartialDate?
    var country: String?
    var status: String?
    var disambiguation: String?
    var releaseGroup: MusicBrainzReleaseGroupReference?

    enum CodingKeys: String, CodingKey {
        case id, title, date, country, status, disambiguation
        case releaseGroup = "release-group"
    }
}

struct MusicBrainzReleaseGroupReference: Codable, Hashable, Sendable {
    var id: String
    var title: String
    var primaryType: String?
    var secondaryTypes: [String]?

    enum CodingKeys: String, CodingKey {
        case id, title
        case primaryType = "primary-type"
        case secondaryTypes = "secondary-types"
    }
}

struct MusicBrainzRecordingReference: Codable, Hashable, Sendable {
    var id: String
    var title: String
    var length: Int?
}

struct MusicBrainzWorkReference: Codable, Hashable, Sendable {
    var id: String
    var title: String
    var type: String?
}

struct MusicBrainzRelatedEntityReference: Codable, Hashable, Sendable {
    var id: String
    var name: String?
    var title: String?
    var type: String?
    var disambiguation: String?

    var displayName: String { name ?? title ?? "Unknown entity" }
}

struct MusicBrainzLabelReference: Codable, Hashable, Sendable {
    var id: String?
    var name: String?
    var type: String?
    var disambiguation: String?
}

struct MusicBrainzRelation: Codable, Hashable, Sendable {
    var type: String?
    var typeID: String?
    var direction: String?
    var targetType: String?
    var targetCredit: String?
    var begin: MusicBrainzPartialDate?
    var end: MusicBrainzPartialDate?
    var ended: Bool?
    var attributes: [String]?
    var artist: MusicBrainzArtistReference?
    var label: MusicBrainzLabelReference?
    var recording: MusicBrainzRecordingReference?
    var release: MusicBrainzReleaseReference?
    var releaseGroup: MusicBrainzReleaseGroupReference?
    var work: MusicBrainzWorkReference?
    var area: MusicBrainzRelatedEntityReference?
    var place: MusicBrainzRelatedEntityReference?
    var event: MusicBrainzRelatedEntityReference?
    var instrument: MusicBrainzRelatedEntityReference?
    var series: MusicBrainzRelatedEntityReference?
    var url: MusicBrainzURLReference?

    enum CodingKeys: String, CodingKey {
        case type, direction, begin, end, ended, attributes, artist, label, recording, release, work, area, place, event, instrument, series, url
        case typeID = "type-id"
        case targetType = "target-type"
        case targetCredit = "target-credit"
        case releaseGroup = "release-group"
    }

    var displayTargetName: String {
        if let targetCredit {
            let trimmed = targetCredit.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return artist?.name ?? label?.name ?? recording?.title ?? work?.title ?? releaseGroup?.title ?? release?.title
            ?? area?.displayName ?? place?.displayName ?? event?.displayName ?? instrument?.displayName
            ?? series?.displayName ?? url?.resource ?? "Unknown entity"
    }
}

struct MusicBrainzArtist: Codable, Hashable, Sendable {
    var id: String
    var name: String
    var sortName: String?
    var type: String?
    var disambiguation: String?
    var gender: String?
    var country: String?
    var area: MusicBrainzArea?
    var beginArea: MusicBrainzArea?
    var endArea: MusicBrainzArea?
    var lifeSpan: MusicBrainzLifeSpan?
    var aliases: [MusicBrainzAlias]?
    var tags: [MusicBrainzTag]?
    var relations: [MusicBrainzRelation]?
    var releaseGroups: [MusicBrainzReleaseGroup]?
    var score: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, type, disambiguation, gender, country, area, aliases, tags, relations, score
        case sortName = "sort-name"
        case beginArea = "begin-area"
        case endArea = "end-area"
        case lifeSpan = "life-span"
        case releaseGroups = "release-groups"
    }
}

struct MusicBrainzReleaseGroup: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var primaryType: String?
    var secondaryTypes: [String]?
    var disambiguation: String?
    var firstReleaseDate: MusicBrainzPartialDate?
    var artistCredit: [MusicBrainzArtistCredit]?
    var releases: [MusicBrainzReleaseReference]?
    var tags: [MusicBrainzTag]?
    var relations: [MusicBrainzRelation]?
    var score: Int?

    enum CodingKeys: String, CodingKey {
        case id, title, disambiguation, releases, tags, relations, score
        case primaryType = "primary-type"
        case secondaryTypes = "secondary-types"
        case firstReleaseDate = "first-release-date"
        case artistCredit = "artist-credit"
    }

    var artistNames: String {
        MusicBrainzArtistCredit.display(artistCredit)
    }

    var classification: String {
        ([primaryType].compactMap { $0 } + (secondaryTypes ?? [])).joined(separator: " · ")
    }
}

struct MusicBrainzLabelInfo: Codable, Hashable, Sendable {
    var catalogNumber: String?
    var label: MusicBrainzLabelReference?

    enum CodingKeys: String, CodingKey {
        case label
        case catalogNumber = "catalog-number"
    }
}

struct MusicBrainzTrack: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var number: String?
    var position: Int?
    var title: String
    var length: Int?
    var recording: MusicBrainzRecordingReference?
    var artistCredit: [MusicBrainzArtistCredit]?

    enum CodingKeys: String, CodingKey {
        case id, number, position, title, length, recording
        case artistCredit = "artist-credit"
    }
}

struct MusicBrainzMedium: Codable, Hashable, Sendable {
    var position: Int?
    var format: String?
    var title: String?
    var trackCount: Int?
    var tracks: [MusicBrainzTrack]?

    enum CodingKeys: String, CodingKey {
        case position, format, title, tracks
        case trackCount = "track-count"
    }
}

struct MusicBrainzRelease: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var status: String?
    var quality: String?
    var packaging: String?
    var disambiguation: String?
    var date: MusicBrainzPartialDate?
    var country: String?
    var barcode: String?
    var asin: String?
    var artistCredit: [MusicBrainzArtistCredit]?
    var releaseGroup: MusicBrainzReleaseGroupReference?
    var labelInfo: [MusicBrainzLabelInfo]?
    var media: [MusicBrainzMedium]?
    var tags: [MusicBrainzTag]?
    var relations: [MusicBrainzRelation]?
    var score: Int?

    enum CodingKeys: String, CodingKey {
        case id, title, status, quality, packaging, disambiguation, date, country, barcode, asin, media, tags, relations, score
        case artistCredit = "artist-credit"
        case releaseGroup = "release-group"
        case labelInfo = "label-info"
    }

    var artistNames: String {
        MusicBrainzArtistCredit.display(artistCredit)
    }

    var trackCount: Int {
        media?.reduce(0) { $0 + ($1.trackCount ?? $1.tracks?.count ?? 0) } ?? 0
    }
}

struct MusicBrainzRecording: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var length: Int?
    var video: Bool?
    var firstReleaseDate: MusicBrainzPartialDate?
    var disambiguation: String?
    var artistCredit: [MusicBrainzArtistCredit]?
    var isrcs: [String]?
    var releases: [MusicBrainzReleaseReference]?
    var tags: [MusicBrainzTag]?
    var relations: [MusicBrainzRelation]?
    var score: Int?

    enum CodingKeys: String, CodingKey {
        case id, title, length, video, disambiguation, isrcs, releases, tags, relations, score
        case firstReleaseDate = "first-release-date"
        case artistCredit = "artist-credit"
    }

    var artistNames: String {
        MusicBrainzArtistCredit.display(artistCredit)
    }
}

struct MusicBrainzWork: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var type: String?
    var language: String?
    var languages: [String]?
    var iswcs: [String]?
    var aliases: [MusicBrainzAlias]?
    var tags: [MusicBrainzTag]?
    var relations: [MusicBrainzRelation]?
    var score: Int?
}

struct MusicBrainzLabel: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var type: String?
    var labelCode: Int?
    var disambiguation: String?
    var country: String?
    var area: MusicBrainzArea?
    var lifeSpan: MusicBrainzLifeSpan?
    var aliases: [MusicBrainzAlias]?
    var tags: [MusicBrainzTag]?
    var relations: [MusicBrainzRelation]?
    var score: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, type, disambiguation, country, area, aliases, tags, relations, score
        case labelCode = "label-code"
        case lifeSpan = "life-span"
    }
}

struct MusicBrainzPlace: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var type: String?
    var address: String?
    var area: MusicBrainzArea?
    var coordinates: MusicBrainzCoordinates?
    var lifeSpan: MusicBrainzLifeSpan?
    var aliases: [MusicBrainzAlias]?
    var relations: [MusicBrainzRelation]?
    var score: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, type, address, area, coordinates, aliases, relations, score
        case lifeSpan = "life-span"
    }
}

struct MusicBrainzCoordinates: Codable, Hashable, Sendable {
    var latitude: Double?
    var longitude: Double?
}

struct MusicBrainzEvent: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var type: String?
    var time: String?
    var cancelled: Bool?
    var lifeSpan: MusicBrainzLifeSpan?
    var relations: [MusicBrainzRelation]?
    var score: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, type, time, cancelled, relations, score
        case lifeSpan = "life-span"
    }
}

struct MusicBrainzAreaDetail: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var type: String?
    var aliases: [MusicBrainzAlias]?
    var relations: [MusicBrainzRelation]?
    var score: Int?
}

struct MusicBrainzInstrument: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var type: String?
    var description: String?
    var aliases: [MusicBrainzAlias]?
    var relations: [MusicBrainzRelation]?
    var score: Int?
}

struct MusicBrainzSeries: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var type: String?
    var disambiguation: String?
    var aliases: [MusicBrainzAlias]?
    var relations: [MusicBrainzRelation]?
    var score: Int?
}


struct MusicBrainzURLEntity: Codable, Hashable, Sendable {
    var id: String
    var resource: String?
    var relations: [MusicBrainzRelation]?
    var score: Int?
}

struct MusicBrainzTagDetail: Codable, Hashable, Sendable {
    var name: String
    var score: Int?
}

struct MusicBrainzSearchResponse<Payload: Codable & Sendable>: Codable, Sendable {
    var count: Int?
    var offset: Int?
    var results: [Payload]

    enum CodingKeys: String, CodingKey {
        case count, offset
        case artists, recordings, releases, releaseGroups = "release-groups", works, labels, areas, places, events, instruments, series, tags, urls
    }

    init(count: Int?, offset: Int?, results: [Payload]) {
        self.count = count
        self.offset = offset
        self.results = results
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        count = try container.decodeIfPresent(Int.self, forKey: .count)
        offset = try container.decodeIfPresent(Int.self, forKey: .offset)
        if let value = try container.decodeIfPresent([Payload].self, forKey: .artists) { results = value }
        else if let value = try container.decodeIfPresent([Payload].self, forKey: .recordings) { results = value }
        else if let value = try container.decodeIfPresent([Payload].self, forKey: .releases) { results = value }
        else if let value = try container.decodeIfPresent([Payload].self, forKey: .releaseGroups) { results = value }
        else if let value = try container.decodeIfPresent([Payload].self, forKey: .works) { results = value }
        else if let value = try container.decodeIfPresent([Payload].self, forKey: .labels) { results = value }
        else if let value = try container.decodeIfPresent([Payload].self, forKey: .areas) { results = value }
        else if let value = try container.decodeIfPresent([Payload].self, forKey: .places) { results = value }
        else if let value = try container.decodeIfPresent([Payload].self, forKey: .events) { results = value }
        else if let value = try container.decodeIfPresent([Payload].self, forKey: .instruments) { results = value }
        else if let value = try container.decodeIfPresent([Payload].self, forKey: .series) { results = value }
        else if let value = try container.decodeIfPresent([Payload].self, forKey: .tags) { results = value }
        else if let value = try container.decodeIfPresent([Payload].self, forKey: .urls) { results = value }
        else { results = [] }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(count, forKey: .count)
        try container.encodeIfPresent(offset, forKey: .offset)
        try container.encode(results, forKey: .artists)
    }
}

extension MusicBrainzArtistCredit {
    static func display(_ credits: [MusicBrainzArtistCredit]?) -> String {
        guard let credits, !credits.isEmpty else { return "" }
        return credits.map { credit in
            (credit.name ?? credit.artist?.name ?? "") + (credit.joinPhrase ?? "")
        }.joined()
    }
}

struct MusicBrainzCoverArtImage: Codable, Hashable, Sendable, Identifiable {
    struct Thumbnails: Codable, Hashable, Sendable {
        var small: String?
        var large: String?
        var _250: String?
        var _500: String?
        var _1200: String?

        enum CodingKeys: String, CodingKey {
            case small, large
            case _250 = "250"
            case _500 = "500"
            case _1200 = "1200"
        }
    }

    var id: Int?
    var image: String?
    var thumbnails: Thumbnails?
    var front: Bool?
    var back: Bool?
    var types: [String]?
    var comment: String?
    var approved: Bool?
    var edit: Int?

    var stableID: String {
        if let id { return String(id) }
        return image ?? UUID().uuidString
    }

    var identity: String { stableID }

    static func secureURLString(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        guard raw.hasPrefix("http://coverartarchive.org/") else { return raw }
        return "https://coverartarchive.org/" + raw.dropFirst("http://coverartarchive.org/".count)
    }

    var preferredThumbnailURLString: String? {
        Self.secureURLString(thumbnails?._500) ?? Self.secureURLString(thumbnails?._250) ?? Self.secureURLString(thumbnails?.large) ?? Self.secureURLString(image)
    }

    var fullImageURLString: String? {
        Self.secureURLString(image)
    }
}

struct MusicBrainzCoverArtResponse: Codable, Hashable, Sendable {
    var images: [MusicBrainzCoverArtImage]?
    var release: String?
}

struct MusicBrainzEntityMatch: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var entityType: MusicBrainzEntityType
    var title: String
    var subtitle: String
    var mbid: String?
    var score: Int?
    var artworkURL: String?
    var payload: String?
}
