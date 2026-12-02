import Foundation

// MARK: - Discovery models

public struct RadioGenreSection: Codable, Hashable, Sendable, Identifiable {
    public var title: String
    public var stations: [RadioStation]

    public var id: String { title.lowercased() }

    public init(title: String, stations: [RadioStation]) {
        self.title = title
        self.stations = stations
    }
}

public struct RadioDiscoverySnapshot: Codable, Hashable, Sendable {
    public var generatedAt: Date
    public var genres: [RadioGenreSection]
    public var popular: [RadioStation]
    public var countries: [RadioFacet]

    public init(
        generatedAt: Date = Date(),
        genres: [RadioGenreSection] = [],
        popular: [RadioStation] = [],
        countries: [RadioFacet] = []
    ) {
        self.generatedAt = generatedAt
        self.genres = genres
        self.popular = popular
        self.countries = countries
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.generatedAt = try container.decodeIfPresent(Date.self, forKey: .generatedAt) ?? .distantPast
        self.genres = try container.decodeIfPresent([RadioGenreSection].self, forKey: .genres) ?? []
        self.popular = try container.decodeIfPresent([RadioStation].self, forKey: .popular) ?? []
        self.countries = try container.decodeIfPresent([RadioFacet].self, forKey: .countries) ?? []
    }
}

// MARK: - Cache policy

public enum RadioCachePolicy {
    public static let stationsTTL: TimeInterval = 15 * 60
    public static let discoveryTTL: TimeInterval = 15 * 60
    public static let facetsTTL: TimeInterval = 24 * 60 * 60

    public static func isFresh(storedAt: Date, ttl: TimeInterval, now: Date = Date()) -> Bool {
        guard ttl > 0 else { return false }
        return now.timeIntervalSince(storedAt) < ttl
    }
}

enum RadioCacheKey {
    static let discovery = "discovery"
    static let countries = "facets:countries"
    static let languages = "facets:languages"

    static func tags(limit: Int) -> String {
        "facets:tags:\(limit)"
    }

    static func tag(_ name: String, limit: Int) -> String {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "tag:\(key):\(limit)"
    }

    static func station(_ id: String) -> String {
        "station:\(id)"
    }

    static func search(_ filter: RadioFilter) -> String {
        let parts = [filter.search, filter.tag, filter.country, filter.language].map {
            ($0 ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        return "search:\(parts.joined(separator: "|")):\(filter.limit):\(filter.offset)"
    }
}

// MARK: - Service

/// Cached, offline-tolerant facade over RadioBrowserClient. The cache is
/// disposable data under Caches/OpenTune/Radio; user favourites and recents
/// live in RadioFavoritesStore instead.
public actor RadioService: FeatureCacheParticipant {
    public static let shared = RadioService()

    public nonisolated let cacheID = "radio"
    public nonisolated let cacheDisplayName = "Radio"

    private let client: RadioBrowserClient
    private let cache: RadioCache

    public init(client: RadioBrowserClient = RadioBrowserClient(), directory: URL? = nil) {
        self.client = client
        self.cache = RadioCache(directory: directory ?? FeatureCacheDirectory.url("Radio"))
    }

    public func cacheDirectory() async -> URL {
        cache.directory
    }

    // MARK: Discovery

    /// Returns whatever snapshot is on disk, fresh or not. Nil when nothing was
    /// ever cached.
    public func cachedSections() async -> RadioDiscoverySnapshot? {
        await cache.load(RadioDiscoverySnapshot.self, key: RadioCacheKey.discovery, allowStale: true)
    }

    public func sections(forceRefresh: Bool = false) async throws -> RadioDiscoverySnapshot {
        if !forceRefresh,
           let fresh = await cache.load(RadioDiscoverySnapshot.self, key: RadioCacheKey.discovery, allowStale: false) {
            return fresh
        }
        do {
            let snapshot = try await fetchSections()
            await cache.store(snapshot, key: RadioCacheKey.discovery, ttl: RadioCachePolicy.discoveryTTL)
            return snapshot
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if let stale = await cache.load(RadioDiscoverySnapshot.self, key: RadioCacheKey.discovery, allowStale: true) {
                return stale
            }
            throw Self.catalogError(error)
        }
    }

    private func fetchSections() async throws -> RadioDiscoverySnapshot {
        try Task.checkCancellation()
        let popular = try await client.topStations(limit: 40)
        guard !popular.isEmpty else { throw RadioCatalogError.noStations }
        try Task.checkCancellation()

        let tagFacets = (try? await tags(limit: 20)) ?? []
        let genres = await makeGenreSections(from: tagFacets, perGenreLimit: 8)
        try Task.checkCancellation()

        let countryFacets = (try? await countries()) ?? []
        let snapshot = RadioDiscoverySnapshot(
            generatedAt: Date(),
            genres: genres,
            popular: popular,
            countries: Array(countryFacets.prefix(12))
        )
        guard !snapshot.popular.isEmpty || !snapshot.genres.isEmpty else {
            throw RadioCatalogError.noStations
        }
        return snapshot
    }

    /// Fetches genre rows with at most four requests in flight and keeps the
    /// tag order stable. A failing genre is skipped, never faked.
    private func makeGenreSections(from facets: [RadioFacet], perGenreLimit: Int) async -> [RadioGenreSection] {
        guard !facets.isEmpty else { return [] }
        let maximumConcurrent = 4
        var collected: [(index: Int, section: RadioGenreSection)] = []

        await withTaskGroup(of: (Int, RadioGenreSection?).self) { group in
            var iterator = facets.enumerated().makeIterator()
            var inFlight = 0

            func addTask(index: Int, name: String) {
                group.addTask { [weak self] in
                    guard let self else { return (index, nil) }
                    return await self.genreSection(index: index, tag: name, limit: perGenreLimit)
                }
                inFlight += 1
            }

            while inFlight < maximumConcurrent, let next = iterator.next() {
                addTask(index: next.offset, name: next.element.name)
            }

            while let result = await group.next() {
                inFlight -= 1
                if let section = result.1 {
                    collected.append((result.0, section))
                }
                if Task.isCancelled {
                    group.cancelAll()
                    continue
                }
                if let next = iterator.next() {
                    addTask(index: next.offset, name: next.element.name)
                }
            }
        }

        return collected.sorted { $0.index < $1.index }.map(\.section)
    }

    private func genreSection(index: Int, tag: String, limit: Int) async -> (Int, RadioGenreSection?) {
        guard !Task.isCancelled else { return (index, nil) }
        let stations = (try? await stations(tag: tag, limit: limit)) ?? []
        guard !stations.isEmpty else { return (index, nil) }
        return (index, RadioGenreSection(title: Self.displayTitle(for: tag), stations: stations))
    }

    // MARK: Stations

    public func search(text: String? = nil, filter: RadioFilter = RadioFilter()) async throws -> [RadioStation] {
        let merged = filter.merging(search: text)
        let key = RadioCacheKey.search(merged)
        return try await stationList(key: key) {
            try await self.client.search(merged)
        }
    }

    public func stations(tag: String) async throws -> [RadioStation] {
        try await stations(tag: tag, limit: 24)
    }

    public func stations(tag: String, limit: Int) async throws -> [RadioStation] {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let key = RadioCacheKey.tag(trimmed, limit: limit)
        return try await stationList(key: key) {
            try await self.client.stations(byTag: trimmed, limit: limit)
        }
    }

    public func station(id: String) async throws -> RadioStation {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw RadioCatalogError.noStations }
        let key = RadioCacheKey.station(trimmed)
        if let cached = await cache.load(RadioStation.self, key: key, allowStale: false) {
            return cached
        }
        do {
            let station = try await client.station(id: trimmed)
            await cache.store(station, key: key, ttl: RadioCachePolicy.stationsTTL)
            return station
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if let stale = await cache.load(RadioStation.self, key: key, allowStale: true) {
                return stale
            }
            throw Self.catalogError(error)
        }
    }

    // MARK: Facets

    public func tags(limit: Int = 50) async throws -> [RadioFacet] {
        try await facets(RadioCacheKey.tags(limit: limit)) {
            try await self.client.tags(limit: limit)
        }
    }

    public func countries() async throws -> [RadioFacet] {
        try await facets(RadioCacheKey.countries) {
            try await self.client.countries()
        }
    }

    public func languages() async throws -> [RadioFacet] {
        try await facets(RadioCacheKey.languages) {
            try await self.client.languages()
        }
    }

    // MARK: FeatureCacheParticipant

    public func cacheMetrics() async -> FeatureCacheMetrics {
        let usage = FeatureCacheDirectory.usage(of: cache.directory)
        let memoryEntries = await cache.memoryCount
        return FeatureCacheMetrics(
            id: cacheID,
            displayName: cacheDisplayName,
            diskBytes: usage.bytes,
            diskEntries: usage.entries,
            memoryEntries: memoryEntries
        )
    }

    public func purgeCacheMemory() async {
        await cache.purgeMemory()
    }

    public func clearCache() async {
        await cache.clear()
    }

    public func pruneCache() async {
        await cache.pruneDisk()
    }

    // MARK: Helpers

    private func stationList(
        key: String,
        fetch: () async throws -> [RadioStation]
    ) async throws -> [RadioStation] {
        if let cached = await cache.load([RadioStation].self, key: key, allowStale: false) {
            return cached
        }
        do {
            let stations = try await fetch()
            if !stations.isEmpty {
                await cache.store(stations, key: key, ttl: RadioCachePolicy.stationsTTL)
            }
            return stations
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if let stale = await cache.load([RadioStation].self, key: key, allowStale: true) {
                return stale
            }
            throw Self.catalogError(error)
        }
    }

    private func facets(
        _ key: String,
        fetch: () async throws -> [RadioFacet]
    ) async throws -> [RadioFacet] {
        if let cached = await cache.load([RadioFacet].self, key: key, allowStale: false) {
            return cached
        }
        do {
            let facets = try await fetch()
            if !facets.isEmpty {
                await cache.store(facets, key: key, ttl: RadioCachePolicy.facetsTTL)
            }
            return facets
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if let stale = await cache.load([RadioFacet].self, key: key, allowStale: true) {
                return stale
            }
            throw Self.catalogError(error)
        }
    }

    private static func displayTitle(for tag: String) -> String {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return trimmed }
        return first.uppercased() + String(trimmed.dropFirst())
    }

    private static func catalogError(_ error: Error) -> RadioCatalogError {
        if let error = error as? RadioCatalogError { return error }
        if Task.isCancelled { return .offline }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain { return .offline }
        if error is URLError { return .offline }
        return .invalidResponse
    }
}
