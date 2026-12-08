import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum ConcertError: Error, Equatable {
    case offline
    case artistUnavailable
    case requestFailed
    case malformedResponse

    var userMessage: String {
        switch self {
        case .offline: return String(localized: "You're offline. Reconnect to load upcoming concerts.")
        case .artistUnavailable: return String(localized: "This artist isn't in the concert catalogue yet.")
        case .requestFailed: return String(localized: "Listenify couldn't reach the concert service. Try again in a moment.")
        case .malformedResponse: return String(localized: "The concert service sent a response Listenify couldn't read.")
        }
    }
}

struct ConcertListing: Sendable {
    var artistName: String
    var concerts: [Concert]
    var fetchedAt: Date
}

protocol ConcertProviding: Sendable {
    func upcomingConcerts(for artistName: String) async throws -> [Concert]
}

actor MusicBrainzConcertProvider: ConcertProviding {
    static let shared = MusicBrainzConcertProvider()

    private let session: URLSession
    private var cache: [String: ConcertListing] = [:]
    private var order: [String] = []
    private var placeCache: [String: MusicBrainzPlace] = [:]
    private let cacheLifetime: TimeInterval = 30 * 60
    private let cacheCapacity = 32
    private let placeCacheCapacity = 256
    private let requests = RequestCoalescer<String, [Concert]>()
    private static let serviceID = "concerts.musicbrainz"
    private let userAgent = "Listenify/1.0 (https://github.com/dylans2010/Opentune)"

    init(session: URLSession = .shared) {
        self.session = session
    }

    func upcomingConcerts(for artistName: String) async throws -> [Concert] {
        let artist = artistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !artist.isEmpty else { throw ConcertError.artistUnavailable }
        let key = artist.lowercased()
        if let cached = cache[key], Date().timeIntervalSince(cached.fetchedAt) < cacheLifetime {
            return cached.concerts
        }

        let stability = await AppPerformanceSystem.shared.stability
        guard stability.allows(Self.serviceID) else { throw ConcertError.requestFailed }
        do {
            let concerts = try await requests.value(for: key) { [self] in
                try await loadConcerts(artist: artist, key: key)
            }
            stability.recordSuccess(Self.serviceID)
            return concerts
        } catch let error as ConcertError where error == .requestFailed || error == .malformedResponse {
            stability.recordFailure(Self.serviceID)
            throw error
        } catch {
            stability.recordInconclusive(Self.serviceID)
            throw error
        }
    }

    private func loadConcerts(artist: String, key: String) async throws -> [Concert] {
        let today = Self.dayString(from: Date())
        let escapedArtist = artist.replacingOccurrences(of: "\"", with: "\\\"")
        let query = "artist:\"\(escapedArtist)\" AND begin:[\(today) TO *]"

        guard var components = URLComponents(string: "https://musicbrainz.org/ws/2/event/") else {
            throw ConcertError.requestFailed
        }
        components.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "fmt", value: "json"),
            URLQueryItem(name: "limit", value: "25"),
        ]
        guard let url = components.url else { throw ConcertError.requestFailed }

        let data = try await fetchWithRetry(url: url)

        let payload: MusicBrainzEventSearchResponse
        do {
            payload = try JSONDecoder().decode(MusicBrainzEventSearchResponse.self, from: data)
        } catch {
            throw ConcertError.malformedResponse
        }

        let maxDate = Calendar.current.date(byAdding: .year, value: 5, to: Date()) ?? Date.distantFuture
        let now = Calendar.current.startOfDay(for: Date())

        var concerts: [Concert] = []
        var placesFetched = 0
        for event in payload.events {
            guard let startDate = event.startDate, startDate >= now, startDate <= maxDate else { continue }
            var venue = event.initialVenue
            if let placeId = event.placeId {
                if let cachedPlace = placeCache[placeId] {
                    venue = cachedPlace.venue(fallbackName: venue.name)
                } else if placesFetched < 5 {
                    if placesFetched > 0 {
                        try? await Task.sleep(nanoseconds: 1_050_000_000)
                    }
                    placesFetched += 1
                    if let place = await fetchPlace(id: placeId) {
                        if placeCache.count >= placeCacheCapacity { placeCache.removeAll(keepingCapacity: true) }
                        placeCache[placeId] = place
                        venue = place.venue(fallbackName: venue.name)
                    }
                }
            }
            if let concert = event.concert(artistName: artist, venue: venue) {
                concerts.append(concert)
            }
        }

        concerts.sort { $0.startDate < $1.startDate }
        store(ConcertListing(artistName: artist, concerts: concerts, fetchedAt: Date()), for: key)
        return concerts
    }

    private func fetchWithRetry(url: URL) async throws -> Data {
        for attempt in 0..<2 {
            var request = URLRequest(url: url, timeoutInterval: 18)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .notConnectedToInternet || error.code == .networkConnectionLost {
                throw ConcertError.offline
            } catch {
                throw ConcertError.requestFailed
            }

            guard let http = response as? HTTPURLResponse else { throw ConcertError.malformedResponse }
            if http.statusCode == 503, attempt == 0 {
                try await Task.sleep(nanoseconds: 1_100_000_000)
                continue
            }
            if http.statusCode == 404 { throw ConcertError.artistUnavailable }
            guard (200..<300).contains(http.statusCode) else { throw ConcertError.requestFailed }
            return data
        }
        throw ConcertError.requestFailed
    }

    private func fetchPlace(id: String) async -> MusicBrainzPlace? {
        guard let url = URL(string: "https://musicbrainz.org/ws/2/place/\(id)?fmt=json") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }
        return try? JSONDecoder().decode(MusicBrainzPlace.self, from: data)
    }

    private func store(_ listing: ConcertListing, for key: String) {
        cache[key] = listing
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > cacheCapacity {
            cache.removeValue(forKey: order.removeFirst())
        }
    }

    private static func dayString(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

private struct MusicBrainzEventSearchResponse: Decodable {
    var events: [MusicBrainzEvent]
}

private struct MusicBrainzEvent: Decodable {
    struct LifeSpan: Decodable {
        var begin: String?
    }

    struct Relation: Decodable {
        struct Artist: Decodable {
            var name: String?
        }
        struct Place: Decodable {
            var id: String?
            var name: String?
        }
        struct Area: Decodable {
            var name: String?
        }
        var type: String?
        var artist: Artist?
        var place: Place?
        var area: Area?
    }

    var id: String
    var name: String?
    var time: String?
    var lifeSpan: LifeSpan?
    var relations: [Relation]?

    enum CodingKeys: String, CodingKey {
        case id, name, time, relations
        case lifeSpan = "life-span"
    }

    var startDate: Date? {
        Self.date(begin: lifeSpan?.begin, time: time)
    }

    var placeId: String? {
        relations?.first(where: { $0.type == "held at" })?.place?.id
    }

    var initialVenue: Concert.Venue {
        let heldAt = relations?.first(where: { $0.type == "held at" })?.place?.name
        let heldIn = relations?.first(where: { $0.type == "held in" })?.area?.name
        return Concert.Venue(
            name: heldAt ?? name,
            city: heldIn,
            region: nil,
            country: nil,
            latitude: nil,
            longitude: nil
        )
    }

    func concert(artistName: String, venue: Concert.Venue) -> Concert? {
        guard let startDate else { return nil }
        let lineup = (relations ?? [])
            .compactMap { $0.artist?.name }
        let ticketURL = URL(string: "https://musicbrainz.org/event/\(id)")
        return Concert(
            id: id,
            artistName: artistName,
            startDate: startDate,
            venue: venue,
            ticketURL: ticketURL,
            lineup: lineup
        )
    }

    private static func date(begin: String?, time: String?) -> Date? {
        guard let begin, !begin.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if let time, !time.isEmpty {
            let combined = "\(begin) \(time)"
            for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"] {
                formatter.dateFormat = format
                if let parsed = formatter.date(from: combined) { return parsed }
            }
        }
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: begin)
    }
}

private struct MusicBrainzPlace: Decodable {
    struct Coordinates: Decodable {
        var latitude: Double?
        var longitude: Double?
    }
    struct Area: Decodable {
        var name: String?
    }

    var name: String?
    var address: String?
    var area: Area?
    var coordinates: Coordinates?

    func venue(fallbackName: String?) -> Concert.Venue {
        Concert.Venue(
            name: name ?? fallbackName,
            city: area?.name,
            region: nil,
            country: nil,
            latitude: coordinates?.latitude,
            longitude: coordinates?.longitude
        )
    }
}
