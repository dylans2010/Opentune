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
        case .requestFailed: return String(localized: "OpenTune couldn't reach the concert service. Try again in a moment.")
        case .malformedResponse: return String(localized: "The concert service sent a response OpenTune couldn't read.")
        }
    }
}

/// Concerts for one artist, sorted-ready and independent of the view.
struct ConcertListing: Sendable {
    var artistName: String
    var concerts: [Concert]
    var fetchedAt: Date
}

protocol ConcertProviding: Sendable {
    func upcomingConcerts(for artistName: String) async throws -> [Concert]
}

/// Bandsintown's public artist events API. It accepts any app id, so the
/// artist page needs no account or key; when the service is unavailable the
/// view reports the failure instead of inventing dates.
actor BandsintownConcertProvider: ConcertProviding {
    static let shared = BandsintownConcertProvider()

    private let session: URLSession
    private let appID: String
    private var cache: [String: ConcertListing] = [:]
    private var order: [String] = []
    private let cacheLifetime: TimeInterval = 30 * 60
    private let cacheCapacity = 32

    init(session: URLSession = .shared, appID: String = "opentune-ios") {
        self.session = session
        self.appID = appID
    }

    func upcomingConcerts(for artistName: String) async throws -> [Concert] {
        let artist = artistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !artist.isEmpty else { throw ConcertError.artistUnavailable }
        let key = artist.lowercased()
        if let cached = cache[key], Date().timeIntervalSince(cached.fetchedAt) < cacheLifetime {
            return cached.concerts
        }

        guard var components = URLComponents(string: "https://rest.bandsintown.com/artists/\(Self.escape(artist))/events") else {
            throw ConcertError.requestFailed
        }
        components.queryItems = [
            URLQueryItem(name: "app_id", value: appID),
            URLQueryItem(name: "date", value: "upcoming"),
        ]
        guard let url = components.url else { throw ConcertError.requestFailed }

        var request = URLRequest(url: url, timeoutInterval: 18)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("OpenTune/1.0 (iOS)", forHTTPHeaderField: "User-Agent")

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
        if http.statusCode == 404 { throw ConcertError.artistUnavailable }
        guard (200..<300).contains(http.statusCode) else { throw ConcertError.requestFailed }

        let events: [BandsintownEvent]
        do {
            events = try JSONDecoder().decode([BandsintownEvent].self, from: data)
        } catch {
            throw ConcertError.malformedResponse
        }

        let concerts = events.compactMap { $0.concert(artistName: artist) }
            .sorted { $0.startDate < $1.startDate }
        store(ConcertListing(artistName: artist, concerts: concerts, fetchedAt: Date()), for: key)
        return concerts
    }

    private func store(_ listing: ConcertListing, for key: String) {
        cache[key] = listing
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > cacheCapacity {
            cache.removeValue(forKey: order.removeFirst())
        }
    }

    private static func escape(_ artist: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        return artist.addingPercentEncoding(withAllowedCharacters: allowed) ?? artist
    }
}

private struct BandsintownEvent: Decodable {
    struct Venue: Decodable {
        var name: String?
        var city: String?
        var region: String?
        var country: String?
        var latitude: String?
        var longitude: String?
    }

    var id: String?
    var datetime: String?
    var url: String?
    var venue: Venue?
    var lineup: [String]?

    func concert(artistName: String) -> Concert? {
        guard let id, let startDate = Self.date(from: datetime) else { return nil }
        return Concert(
            id: id,
            artistName: artistName,
            startDate: startDate,
            venue: Concert.Venue(
                name: venue?.name,
                city: venue?.city,
                region: venue?.region,
                country: venue?.country,
                latitude: venue?.latitude.flatMap(Double.init),
                longitude: venue?.longitude.flatMap(Double.init)
            ),
            ticketURL: url.flatMap(URL.init(string:)),
            lineup: lineup ?? []
        )
    }

    private static func date(from text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        if let offset = ISO8601DateFormatter().date(from: text) { return offset }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.date(from: text)
    }
}
