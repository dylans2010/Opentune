import Foundation

/// A playlist link the user kept to transfer later.
public struct OpenShareSavedLink: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var url: URL
    public var title: String?
    public var provider: OpenShareProviderID?
    public var note: String?
    public var savedAt: Date
    public var lastTransferredAt: Date?

    public init(
        id: String = UUID().uuidString, url: URL, title: String? = nil, provider: OpenShareProviderID? = nil,
        note: String? = nil, savedAt: Date = Date(), lastTransferredAt: Date? = nil
    ) {
        self.id = id
        self.url = url
        self.title = title
        self.provider = provider
        self.note = note
        self.savedAt = savedAt
        self.lastTransferredAt = lastTransferredAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        url = try c.decode(URL.self, forKey: .url)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        provider = try c.decodeIfPresent(OpenShareProviderID.self, forKey: .provider)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        savedAt = try c.decodeIfPresent(Date.self, forKey: .savedAt) ?? Date()
        lastTransferredAt = try c.decodeIfPresent(Date.self, forKey: .lastTransferredAt)
    }
}

/// Saved links, persisted as one JSON file in the SDK's storage. Additive only: unknown fields
/// are ignored and missing ones default, so older files keep loading.
public actor OpenShareSavedLinkStore {
    public static let maxLinks = 500
    private let fileURL: URL
    private var cache: [OpenShareSavedLink]?

    public init(storage: OpenShareStorage) {
        fileURL = storage.rootDirectory.appendingPathComponent("SavedLinks.json")
    }

    public func all() -> [OpenShareSavedLink] {
        if let cache { return cache }
        let loaded = (try? Data(contentsOf: fileURL)).flatMap { try? Self.decoder.decode([OpenShareSavedLink].self, from: $0) } ?? []
        cache = loaded
        return loaded
    }

    @discardableResult
    public func save(_ link: OpenShareSavedLink) throws -> [OpenShareSavedLink] {
        var links = all()
        let cleaned = OpenSharePlaylistResolver.strippingTracking(link.url)
        if let index = links.firstIndex(where: { $0.id == link.id || $0.url == cleaned }) {
            var updated = link
            updated.id = links[index].id
            updated.url = cleaned
            links[index] = updated
        } else {
            guard links.count < Self.maxLinks else { throw OpenShareError.storage("You can keep up to \(Self.maxLinks) saved links.") }
            var added = link
            added.url = cleaned
            links.insert(added, at: 0)
        }
        try write(links)
        return links
    }

    @discardableResult
    public func remove(ids: Set<String>) throws -> [OpenShareSavedLink] {
        let links = all().filter { !ids.contains($0.id) }
        try write(links)
        return links
    }

    @discardableResult
    public func markTransferred(url: URL, at date: Date = Date()) throws -> [OpenShareSavedLink] {
        let cleaned = OpenSharePlaylistResolver.strippingTracking(url)
        var links = all()
        guard let index = links.firstIndex(where: { $0.url == cleaned }) else { return links }
        links[index].lastTransferredAt = date
        try write(links)
        return links
    }

    private func write(_ links: [OpenShareSavedLink]) throws {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.encoder.encode(links).write(to: fileURL, options: .atomic)
            cache = links
        } catch {
            throw OpenShareError.storage("Saved links couldn't be written.")
        }
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
