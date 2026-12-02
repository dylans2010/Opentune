import Foundation
import Testing
@testable import OpenTuneCore

// MARK: - Helpers

private func radioMakeStation(_ id: String, name: String? = nil) throws -> RadioStation {
    let url = try #require(URL(string: "https://example.com/stream/\(id)"))
    return RadioStation(id: id, name: name ?? "Station \(id)", streamURL: url)
}

private func radioMakeTemporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("RadioTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

// MARK: - Decoding

@Test func radioStationsDecodeMixedTypesAndDropInvalidEntries() throws {
    let json = """
    [
      {
        "stationuuid": "a",
        "name": "Jazz FM",
        "url": "http://a.example.com",
        "url_resolved": "https://a.example.com/stream",
        "homepage": "https://a.example.com",
        "favicon": "https://a.example.com/icon.png",
        "tags": "jazz, smooth",
        "country": "Germany",
        "country_code": "de",
        "language": "german",
        "codec": "MP3",
        "bitrate": "128",
        "hls": 0,
        "votes": "12",
        "clickcount": 7,
        "lastcheckok": 1,
        "lastchecktime": "2024-01-02 03:04:05"
      },
      {
        "stationuuid": "b",
        "name": "Rock Radio",
        "url": "https://b.example.com/stream",
        "countrycode": "us",
        "tags": ["rock", " pop "],
        "bitrate": 64,
        "hls": 1,
        "lastcheckok": 0,
        "lastchecktime": ""
      },
      { "stationuuid": "", "name": "Missing id", "url": "https://x.example.com" },
      { "stationuuid": "c", "name": "   ", "url": "https://c.example.com" },
      { "stationuuid": "d", "name": "FTP", "url": "ftp://d.example.com" },
      { "stationuuid": "a", "name": "Duplicate", "url": "https://dup.example.com" }
    ]
    """
    let stations = try RadioStation.decodeStations(from: Data(json.utf8))

    #expect(stations.map(\.id) == ["a", "b"])
    #expect(stations[0].name == "Jazz FM")
    #expect(stations[0].streamURL.absoluteString == "https://a.example.com/stream")
    #expect(stations[0].tags == ["jazz", "smooth"])
    #expect(stations[0].countryCode == "DE")
    #expect(stations[0].bitrate == 128)
    #expect(stations[0].hls == false)
    #expect(stations[0].votes == 12)
    #expect(stations[0].clickCount == 7)
    #expect(stations[0].lastCheckOK == true)
    #expect(stations[0].lastCheckTime != nil)
    #expect(stations[1].countryCode == "US")
    #expect(stations[1].bitrate == 64)
    #expect(stations[1].hls == true)
    #expect(stations[1].lastCheckOK == false)
    #expect(stations[1].lastCheckTime == nil)
}

@Test func radioStationCodableRoundTrips() throws {
    let station = RadioStation(
        id: "round",
        name: "Round Trip",
        streamURL: try #require(URL(string: "https://example.com/round")),
        homepage: URL(string: "https://example.com"),
        faviconURL: URL(string: "https://example.com/i.png"),
        tags: ["jazz", "smooth"],
        country: "Germany",
        countryCode: "DE",
        language: "german",
        codec: "MP3",
        bitrate: 128,
        hls: false,
        votes: 4,
        clickCount: 9,
        lastCheckOK: true,
        lastCheckTime: Date(timeIntervalSince1970: 1_700_000_000)
    )
    let data = try JSONEncoder().encode(station)
    let decoded = try JSONDecoder().decode(RadioStation.self, from: data)
    #expect(decoded.id == station.id)
    #expect(decoded.name == station.name)
    #expect(decoded.streamURL == station.streamURL)
    #expect(decoded.tags == station.tags)
    #expect(decoded.lastCheckTime == station.lastCheckTime)
    #expect(decoded.bitrate == station.bitrate)
}

@Test func radioFacetsDecodeTolerantCountsAndSort() throws {
    let json = """
    [
      { "name": "rock", "stationcount": 90 },
      { "name": "jazz", "stationcount": "120" },
      { "name": "  ", "stationcount": 5 },
      { "name": "Rock", "stationcount": 200 }
    ]
    """
    let facets = try RadioFacet.decodeFacets(from: Data(json.utf8))
    #expect(facets.map(\.name) == ["jazz", "rock"])
    #expect(facets[0].count == 120)
    #expect(facets[1].count == 90)
}

// MARK: - Filter

@Test func radioFilterBuildsExpectedQueryItems() throws {
    let filter = RadioFilter(
        search: " Jazz FM ",
        tag: "jazz",
        country: "Germany",
        language: "german",
        limit: 20,
        offset: 10
    )
    let items = Dictionary(uniqueKeysWithValues: filter.queryItems.map { ($0.name, $0.value ?? "") })

    #expect(items["limit"] == "20")
    #expect(items["offset"] == "10")
    #expect(items["hidebroken"] == "true")
    #expect(items["order"] == "clickcount")
    #expect(items["reverse"] == "true")
    #expect(items["name"] == "Jazz FM")
    #expect(items["tag"] == "jazz")
    #expect(items["country"] == "Germany")
    #expect(items["language"] == "german")

    let blank = RadioFilter(search: "   ", tag: "")
    let blankNames = Set(blank.queryItems.map(\.name))
    #expect(!blankNames.contains("name"))
    #expect(!blankNames.contains("tag"))
    #expect(blank.limit == 50)
    #expect(blank.offset == 0)
}

@Test func radioCacheKeyNormalizesFilter() {
    let first = RadioFilter(search: " Jazz FM ", tag: "Jazz", country: nil, language: nil, limit: 20, offset: 10)
    let second = RadioFilter(search: "jazz fm", tag: "jazz", country: "", language: " ", limit: 20, offset: 10)
    #expect(RadioCacheKey.search(first) == RadioCacheKey.search(second))
    #expect(RadioCacheKey.search(first) != RadioCacheKey.search(RadioFilter(limit: 21, offset: 10)))
}

// MARK: - Stream probe validation

@Test func radioStreamContentTypeValidation() {
    #expect(RadioStreamContentType.isValid("audio/mpeg"))
    #expect(RadioStreamContentType.isValid("audio/aacp; charset=utf-8"))
    #expect(RadioStreamContentType.isValid("APPLICATION/VND.APPLE.MPEGURL"))
    #expect(RadioStreamContentType.isValid("application/x-mpegURL"))
    #expect(RadioStreamContentType.normalized("audio/ogg; codecs=opus") == "audio/ogg")

    #expect(!RadioStreamContentType.isValid("text/html"))
    #expect(!RadioStreamContentType.isValid("application/json"))
    #expect(!RadioStreamContentType.isValid(nil))
    #expect(!RadioStreamContentType.isValid(""))
}

// MARK: - Cache

@Test func radioCacheHonoursTTLAndPersists() async throws {
    let directory = try radioMakeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    let station = try radioMakeStation("cache")
    let cache = RadioCache(directory: directory)
    let now = Date()

    await cache.store([station], key: "fresh", ttl: 60, now: now)
    let fresh = await cache.load([RadioStation].self, key: "fresh", allowStale: false, now: now.addingTimeInterval(10))
    #expect(fresh?.map(\.id) == ["cache"])

    await cache.store([station], key: "stale", ttl: 60, now: now.addingTimeInterval(-120))
    let staleFreshOnly = await cache.load([RadioStation].self, key: "stale", allowStale: false, now: now)
    let staleAllowed = await cache.load([RadioStation].self, key: "stale", allowStale: true, now: now)
    #expect(staleFreshOnly == nil)
    #expect(staleAllowed?.map(\.id) == ["cache"])

    // A new instance reads the JSON written by the first one.
    let reloaded = RadioCache(directory: directory)
    let persisted = await reloaded.load([RadioStation].self, key: "fresh", allowStale: false, now: now.addingTimeInterval(10))
    #expect(persisted?.map(\.id) == ["cache"])
}

@Test func radioCachePolicyFreshness() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    #expect(RadioCachePolicy.isFresh(storedAt: now.addingTimeInterval(-60), ttl: 120, now: now))
    #expect(!RadioCachePolicy.isFresh(storedAt: now.addingTimeInterval(-120), ttl: 120, now: now))
    #expect(!RadioCachePolicy.isFresh(storedAt: now, ttl: 0, now: now))
    #expect(RadioCachePolicy.stationsTTL == 900)
    #expect(RadioCachePolicy.facetsTTL == 86_400)
}

@Test func radioServiceStartsWithEmptyCache() async throws {
    let directory = try radioMakeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    let service = RadioService(directory: directory)
    let snapshot = await service.cachedSections()
    #expect(snapshot == nil)

    let metrics = await service.cacheMetrics()
    #expect(metrics.id == "radio")
    #expect(metrics.displayName == "Radio")
    #expect(metrics.diskEntries == 0)
}

// MARK: - Favourites and recents

@Test func radioFavoritesToggleAndPersist() async throws {
    let directory = try radioMakeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    let store = RadioFavoritesStore(directory: directory)
    let a = try radioMakeStation("a")
    let b = try radioMakeStation("b")

    let initiallyFavorite = await store.isFavorite(id: a.id)
    #expect(initiallyFavorite == false)

    let addedA = await store.toggleFavorite(a)
    let addedB = await store.toggleFavorite(b)
    let removedA = await store.toggleFavorite(a)
    #expect(addedA == true)
    #expect(addedB == true)
    #expect(removedA == false)

    let favorites = await store.favorites()
    #expect(favorites.map(\.id) == ["b"])
    #expect(await store.isFavorite(id: b.id) == true)
    #expect(await store.isFavorite(id: a.id) == false)

    let reloaded = RadioFavoritesStore(directory: directory)
    let persisted = await reloaded.favorites()
    #expect(persisted.map(\.id) == ["b"])
}

@Test func radioRecentsDedupeAndCap() async throws {
    let directory = try radioMakeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    let store = RadioFavoritesStore(directory: directory)
    let a = try radioMakeStation("a")
    let b = try radioMakeStation("b")

    await store.recordPlayed(a, at: Date(timeIntervalSince1970: 1))
    await store.recordPlayed(b, at: Date(timeIntervalSince1970: 2))
    await store.recordPlayed(a, at: Date(timeIntervalSince1970: 3))

    let recents = await store.recentlyPlayed()
    #expect(recents.map(\.id) == ["a", "b"])
    #expect(recents.first?.playedAt == Date(timeIntervalSince1970: 3))

    for index in 0..<60 {
        await store.recordPlayed(try radioMakeStation("s\(index)"))
    }
    let capped = await store.recentlyPlayed()
    #expect(capped.count == 50)
    #expect(capped.first?.id == "s59")
    #expect(capped.last?.id == "s10")

    await store.clearRecents()
    let cleared = await store.recentlyPlayed()
    #expect(cleared.isEmpty)

    let reloaded = RadioFavoritesStore(directory: directory)
    let persisted = await reloaded.recentlyPlayed()
    #expect(persisted.isEmpty)
}
