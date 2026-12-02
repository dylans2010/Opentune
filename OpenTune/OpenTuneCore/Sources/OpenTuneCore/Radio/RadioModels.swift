import Foundation

// MARK: - Station

/// A single internet radio station as served by the Radio Browser directory.
///
/// The directory is loosely typed: the same field may arrive as a number or a
/// string, tags may be an array or a comma separated string, and boolean flags
/// may be 0/1, true/false or "true"/"false". Decoding is deliberately
/// defensive and silently drops entries that cannot be played.
public struct RadioStation: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var streamURL: URL
    public var homepage: URL?
    public var faviconURL: URL?
    public var tags: [String]
    public var country: String
    public var countryCode: String
    public var language: String
    public var codec: String
    public var bitrate: Int
    public var hls: Bool
    public var votes: Int
    public var clickCount: Int
    public var lastCheckOK: Bool
    public var lastCheckTime: Date?

    public init(
        id: String,
        name: String,
        streamURL: URL,
        homepage: URL? = nil,
        faviconURL: URL? = nil,
        tags: [String] = [],
        country: String = "",
        countryCode: String = "",
        language: String = "",
        codec: String = "",
        bitrate: Int = 0,
        hls: Bool = false,
        votes: Int = 0,
        clickCount: Int = 0,
        lastCheckOK: Bool = true,
        lastCheckTime: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.streamURL = streamURL
        self.homepage = homepage
        self.faviconURL = faviconURL
        self.tags = tags
        self.country = country
        self.countryCode = countryCode
        self.language = language
        self.codec = codec
        self.bitrate = max(0, bitrate)
        self.hls = hls
        self.votes = max(0, votes)
        self.clickCount = max(0, clickCount)
        self.lastCheckOK = lastCheckOK
        self.lastCheckTime = lastCheckTime
    }

    private enum CodingKeys: String, CodingKey {
        case id = "stationuuid"
        case name
        case url
        case resolvedURL = "url_resolved"
        case homepage
        case favicon
        case tags
        case country
        case countryCode = "country_code"
        case countryCodeAlias = "countrycode"
        case language
        case codec
        case bitrate
        case hls
        case votes
        case clickCount = "clickcount"
        case lastCheckOK = "lastcheckok"
        case lastCheckTime = "lastchecktime"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        let id = (container.radioString(.id) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (container.radioString(.name) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawURLString = Self.firstNonEmpty(
            container.radioString(.resolvedURL),
            container.radioString(.url)
        ) ?? ""

        guard !id.isEmpty,
              !name.isEmpty,
              let streamURL = Self.supportedStreamURL(rawURLString) else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "Radio station is missing an id, name or http(s) stream URL"
            ))
        }

        self.id = id
        self.name = name
        self.streamURL = streamURL
        self.homepage = Self.supportedStreamURL(container.radioString(.homepage))
        self.faviconURL = Self.supportedStreamURL(container.radioString(.favicon))
        self.tags = container.radioTags(.tags)
        self.country = (container.radioString(.country) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawCountryCode = container.radioString(.countryCode) ?? container.radioString(.countryCodeAlias) ?? ""
        self.countryCode = rawCountryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.language = (container.radioString(.language) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.codec = (container.radioString(.codec) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.bitrate = max(0, container.radioInt(.bitrate) ?? 0)
        self.hls = container.radioBool(.hls) ?? false
        self.votes = max(0, container.radioInt(.votes) ?? 0)
        self.clickCount = max(0, container.radioInt(.clickCount) ?? 0)
        self.lastCheckOK = container.radioBool(.lastCheckOK) ?? true
        self.lastCheckTime = container.radioDate(.lastCheckTime)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(streamURL.absoluteString, forKey: .resolvedURL)
        try container.encodeIfPresent(homepage?.absoluteString, forKey: .homepage)
        try container.encodeIfPresent(faviconURL?.absoluteString, forKey: .favicon)
        try container.encode(tags, forKey: .tags)
        try container.encode(country, forKey: .country)
        try container.encode(countryCode, forKey: .countryCodeAlias)
        try container.encode(language, forKey: .language)
        try container.encode(codec, forKey: .codec)
        try container.encode(bitrate, forKey: .bitrate)
        try container.encode(hls, forKey: .hls)
        try container.encode(votes, forKey: .votes)
        try container.encode(clickCount, forKey: .clickCount)
        try container.encode(lastCheckOK, forKey: .lastCheckOK)
        try container.encodeIfPresent(lastCheckTime.map(RadioDates.string), forKey: .lastCheckTime)
    }

    /// Returns a usable http(s) URL or nil. Used both when decoding and before
    /// handing a station to the player.
    public static func supportedStreamURL(_ raw: String?) -> URL? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else { return nil }
        return url
    }

    /// Decodes a Radio Browser station list, dropping entries that cannot be
    /// played and removing duplicate ids while keeping the first occurrence.
    public static func decodeStations(from data: Data) throws -> [RadioStation] {
        let decoder = JSONDecoder()
        if let direct = try? decoder.decode([RadioStation].self, from: data) {
            return deduplicated(direct)
        }
        guard let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            throw RadioCatalogError.malformed
        }
        let elements: [Any]
        if let array = root as? [Any] {
            elements = array
        } else if let object = root as? [String: Any] {
            elements = [object]
        } else {
            throw RadioCatalogError.malformed
        }
        var stations: [RadioStation] = []
        stations.reserveCapacity(elements.count)
        for element in elements {
            guard JSONSerialization.isValidJSONObject(element),
                  let encoded = try? JSONSerialization.data(withJSONObject: element),
                  let station = try? decoder.decode(RadioStation.self, from: encoded) else { continue }
            stations.append(station)
        }
        return deduplicated(stations)
    }

    public static func deduplicated(_ stations: [RadioStation]) -> [RadioStation] {
        var seen = Set<String>()
        var result: [RadioStation] = []
        result.reserveCapacity(stations.count)
        for station in stations where !station.id.isEmpty && seen.insert(station.id).inserted {
            result.append(station)
        }
        return result
    }

    private static func firstNonEmpty(_ values: String?...) -> String? {
        for value in values {
            if let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return value
            }
        }
        return nil
    }
}

// MARK: - Facets

/// A tag/country/language entry with its station count.
public struct RadioFacet: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var count: Int

    public var id: String { name.lowercased() }

    public init(name: String, count: Int) {
        self.name = name
        self.count = max(0, count)
    }

    private enum CodingKeys: String, CodingKey {
        case name
        case stationcount
        case count
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.name = (container.radioString(.name) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.count = max(0, container.radioInt(.stationcount) ?? container.radioInt(.count) ?? 0)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(count, forKey: .stationcount)
    }

    /// Decodes a facet list, removing blank names and duplicate tags.
    public static func decodeFacets(from data: Data) throws -> [RadioFacet] {
        let decoder = JSONDecoder()
        if let direct = try? decoder.decode([RadioFacet].self, from: data) {
            return normalized(direct)
        }
        guard let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            throw RadioCatalogError.malformed
        }
        let elements: [Any]
        if let array = root as? [Any] {
            elements = array
        } else if let object = root as? [String: Any] {
            elements = [object]
        } else {
            throw RadioCatalogError.malformed
        }
        var facets: [RadioFacet] = []
        facets.reserveCapacity(elements.count)
        for element in elements {
            guard JSONSerialization.isValidJSONObject(element),
                  let encoded = try? JSONSerialization.data(withJSONObject: element),
                  let facet = try? decoder.decode(RadioFacet.self, from: encoded) else { continue }
            facets.append(facet)
        }
        return normalized(facets)
    }

    /// Filters blank/duplicate names and sorts by station count descending,
    /// keeping the input order for equal counts.
    public static func normalized(_ facets: [RadioFacet]) -> [RadioFacet] {
        var seen = Set<String>()
        var unique: [RadioFacet] = []
        unique.reserveCapacity(facets.count)
        for facet in facets {
            let key = facet.name.lowercased()
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            unique.append(facet)
        }
        return unique.enumerated()
            .sorted { lhs, rhs in
                lhs.element.count == rhs.element.count
                    ? lhs.offset < rhs.offset
                    : lhs.element.count > rhs.element.count
            }
            .map(\.element)
    }
}

// MARK: - Filter

/// Query parameters for a station search. All text fields are trimmed; empty
/// values are omitted from the request.
public struct RadioFilter: Sendable, Hashable {
    public var search: String?
    public var tag: String?
    public var country: String?
    public var language: String?
    public var limit: Int
    public var offset: Int

    public init(
        search: String? = nil,
        tag: String? = nil,
        country: String? = nil,
        language: String? = nil,
        limit: Int = 50,
        offset: Int = 0
    ) {
        self.search = search
        self.tag = tag
        self.country = country
        self.language = language
        self.limit = min(max(limit, 1), 500)
        self.offset = max(0, offset)
    }

    public var queryItems: [URLQueryItem] {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "hidebroken", value: "true"),
            URLQueryItem(name: "order", value: "clickcount"),
            URLQueryItem(name: "reverse", value: "true"),
        ]
        if let search = Self.trimmed(search) {
            items.append(URLQueryItem(name: "name", value: search))
        }
        if let tag = Self.trimmed(tag) {
            items.append(URLQueryItem(name: "tag", value: tag))
        }
        if let country = Self.trimmed(country) {
            items.append(URLQueryItem(name: "country", value: country))
        }
        if let language = Self.trimmed(language) {
            items.append(URLQueryItem(name: "language", value: language))
        }
        return items
    }

    public func merging(search text: String?) -> RadioFilter {
        var copy = self
        copy.search = text
        return copy
    }

    private static func trimmed(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }
}

// MARK: - Errors

public enum RadioCatalogError: LocalizedError, Sendable, Equatable {
    case offline
    case invalidResponse
    case server(Int)
    case malformed
    case noStations

    public var errorDescription: String? {
        switch self {
        case .offline:
            return "The radio directory is unreachable."
        case .invalidResponse:
            return "The radio directory returned an unexpected response."
        case let .server(status):
            return "The radio directory returned HTTP \(status)."
        case .malformed:
            return "The radio directory response could not be read."
        case .noStations:
            return "No radio stations were found."
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .offline:
            return "Check your internet connection and try again."
        case .server, .invalidResponse, .malformed:
            return "Try again in a moment."
        case .noStations:
            return "Try a different search term or filter."
        }
    }
}

// MARK: - Stream probe

public struct RadioStreamProbe: Codable, Hashable, Sendable {
    public var reachable: Bool
    public var contentType: String?
    public var error: String?

    public init(reachable: Bool, contentType: String? = nil, error: String? = nil) {
        self.reachable = reachable
        self.contentType = contentType
        self.error = error
    }

    public static func reachable(contentType: String?) -> RadioStreamProbe {
        RadioStreamProbe(reachable: true, contentType: contentType, error: nil)
    }

    public static func failed(_ message: String) -> RadioStreamProbe {
        RadioStreamProbe(reachable: false, contentType: nil, error: message)
    }
}

public enum RadioStreamContentType {
    /// Content types a player can actually open. Icecast/Shoutcast servers
    /// occasionally append a charset parameter, so matching is prefix based.
    public static let supported: [String] = [
        "audio/mpeg",
        "audio/aac",
        "audio/aacp",
        "audio/ogg",
        "audio/mp3",
        "application/vnd.apple.mpegurl",
        "application/x-mpegurl",
        "audio/x-mpegurl",
    ]

    public static func normalized(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let type = raw.split(separator: ";", maxSplits: 1).first.map(String.init) ?? raw
        let trimmed = type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func isValid(_ raw: String?) -> Bool {
        guard let type = normalized(raw) else { return false }
        return supported.contains(type)
    }
}

// MARK: - Date helpers

enum RadioDates {
    static func parse(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: raw) { return date }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: raw) { return date }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm:ss.SSS", "yyyy-MM-dd HH:mm"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: raw) { return date }
        }
        return nil
    }

    static func string(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}

// MARK: - Defensive decoding helpers

extension KeyedDecodingContainer {
    func radioString(_ key: Key) -> String? {
        if let value = try? decodeIfPresent(String.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Int.self, forKey: key) { return String(value) }
        if let value = try? decodeIfPresent(Double.self, forKey: key) { return String(value) }
        if let value = try? decodeIfPresent(Bool.self, forKey: key) { return value ? "true" : "false" }
        return nil
    }

    func radioInt(_ key: Key) -> Int? {
        if let value = try? decodeIfPresent(Int.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Double.self, forKey: key) { return Int(value) }
        if let value = try? decodeIfPresent(String.self, forKey: key),
           let parsed = Int(value.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return parsed
        }
        if let value = try? decodeIfPresent(Bool.self, forKey: key) { return value ? 1 : 0 }
        return nil
    }

    func radioBool(_ key: Key) -> Bool? {
        if let value = try? decodeIfPresent(Bool.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Int.self, forKey: key) { return value != 0 }
        if let value = try? decodeIfPresent(Double.self, forKey: key) { return value != 0 }
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            return ["1", "true", "yes"].contains(value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
        return nil
    }

    func radioTags(_ key: Key) -> [String] {
        var values: [String] = []
        if let array = try? decodeIfPresent([String].self, forKey: key) {
            values = array
        } else if let raw = radioString(key) {
            values = raw.split(separator: ",").map(String.init)
        }
        var seen = Set<String>()
        return values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    func radioDate(_ key: Key) -> Date? {
        if let raw = try? decodeIfPresent(String.self, forKey: key) {
            return RadioDates.parse(raw)
        }
        if let seconds = try? decodeIfPresent(Double.self, forKey: key) {
            return Date(timeIntervalSinceReferenceDate: seconds)
        }
        return nil
    }
}
