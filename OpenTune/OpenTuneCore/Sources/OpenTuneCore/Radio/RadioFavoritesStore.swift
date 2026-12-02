import Foundation

/// A station the user listened to, with the time of the most recent play.
public struct RadioRecentStation: Codable, Hashable, Sendable, Identifiable {
    public var station: RadioStation
    public var playedAt: Date

    public var id: String { station.id }

    public init(station: RadioStation, playedAt: Date = Date()) {
        self.station = station
        self.playedAt = playedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.station = try container.decode(RadioStation.self, forKey: .station)
        self.playedAt = try container.decodeIfPresent(Date.self, forKey: .playedAt) ?? .distantPast
    }
}

/// Authoritative radio user data: favourites and recently played stations.
/// Lives in Application Support/OpenTune/Radio, never in the disposable cache.
public actor RadioFavoritesStore {
    public static let shared = RadioFavoritesStore()

    private struct FavoritesDocument: Codable, Sendable {
        var stations: [RadioStation]

        init(stations: [RadioStation] = []) {
            self.stations = stations
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.stations = try container.decodeIfPresent([RadioStation].self, forKey: .stations) ?? []
        }
    }

    private struct RecentsDocument: Codable, Sendable {
        var entries: [RadioRecentStation]

        init(entries: [RadioRecentStation] = []) {
            self.entries = entries
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.entries = try container.decodeIfPresent([RadioRecentStation].self, forKey: .entries) ?? []
        }
    }

    private let customDirectory: URL?
    private var favoriteStations: [RadioStation] = []
    private var favoriteIDs: Set<String> = []
    private var recents: [RadioRecentStation] = []
    private var loaded = false
    private let recentsLimit = 50

    public init(directory: URL? = nil) {
        self.customDirectory = directory
    }

    private var directory: URL {
        customDirectory ?? IntelligenceDocument.directory("Radio")
    }

    private var favoritesURL: URL {
        directory.appendingPathComponent("favorites.json")
    }

    private var recentsURL: URL {
        directory.appendingPathComponent("recents.json")
    }

    // MARK: Favourites

    public func favorites() -> [RadioStation] {
        ensureLoaded()
        return favoriteStations
    }

    public func isFavorite(id: String) -> Bool {
        ensureLoaded()
        return favoriteIDs.contains(id)
    }

    /// Adds the station when it is not a favourite and removes it otherwise.
    /// Returns the resulting state.
    @discardableResult
    public func toggleFavorite(_ station: RadioStation) -> Bool {
        ensureLoaded()
        guard !station.id.isEmpty else { return false }
        if favoriteIDs.contains(station.id) {
            favoriteStations.removeAll { $0.id == station.id }
            favoriteIDs.remove(station.id)
            saveFavorites()
            return false
        }
        favoriteStations.removeAll { $0.id == station.id }
        favoriteStations.insert(station, at: 0)
        favoriteIDs.insert(station.id)
        saveFavorites()
        return true
    }

    @discardableResult
    public func removeFavorite(id: String) -> Bool {
        ensureLoaded()
        guard favoriteIDs.remove(id) != nil else { return false }
        favoriteStations.removeAll { $0.id == id }
        saveFavorites()
        return true
    }

    public func clearFavorites() {
        ensureLoaded()
        guard !favoriteStations.isEmpty else { return }
        favoriteStations.removeAll()
        favoriteIDs.removeAll()
        saveFavorites()
    }

    // MARK: Recents

    /// Records a play, newest first, one entry per station, capped at 50.
    public func recordPlayed(_ station: RadioStation, at date: Date = Date()) {
        ensureLoaded()
        guard !station.id.isEmpty else { return }
        recents.removeAll { $0.station.id == station.id }
        recents.insert(RadioRecentStation(station: station, playedAt: date), at: 0)
        if recents.count > recentsLimit {
            recents.removeLast(recents.count - recentsLimit)
        }
        saveRecents()
    }

    public func recentlyPlayed() -> [RadioRecentStation] {
        ensureLoaded()
        return recents
    }

    public func clearRecents() {
        ensureLoaded()
        guard !recents.isEmpty else { return }
        recents.removeAll()
        saveRecents()
    }

    // MARK: Persistence

    private func ensureLoaded() {
        guard !loaded else { return }
        loaded = true
        if let document = IntelligenceDocument.load(FavoritesDocument.self, from: favoritesURL) {
            favoriteStations = Self.deduplicated(document.stations)
            favoriteIDs = Set(favoriteStations.map(\.id))
        }
        if let document = IntelligenceDocument.load(RecentsDocument.self, from: recentsURL) {
            recents = Self.deduplicatedRecents(document.entries)
        }
    }

    private func saveFavorites() {
        IntelligenceDocument.save(FavoritesDocument(stations: favoriteStations), to: favoritesURL)
    }

    private func saveRecents() {
        IntelligenceDocument.save(RecentsDocument(entries: recents), to: recentsURL)
    }

    private static func deduplicated(_ stations: [RadioStation]) -> [RadioStation] {
        var seen = Set<String>()
        var result: [RadioStation] = []
        for station in stations where !station.id.isEmpty && seen.insert(station.id).inserted {
            result.append(station)
        }
        return result
    }

    private static func deduplicatedRecents(_ entries: [RadioRecentStation]) -> [RadioRecentStation] {
        var seen = Set<String>()
        var result: [RadioRecentStation] = []
        for entry in entries where !entry.station.id.isEmpty && seen.insert(entry.station.id).inserted {
            result.append(entry)
            if result.count >= 50 { break }
        }
        return result
    }
}
