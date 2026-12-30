import OpenTuneCore
import SwiftUI

enum SearchITunesArtworkKind: String, Hashable, Sendable {
    case song
    case album
    case artist
}

/// One artwork lookup against the public iTunes Search API. Every Search view
/// uses this instead of the catalogue's own thumbnail URLs.
struct SearchITunesArtworkRequest: Hashable, Sendable {
    let kind: SearchITunesArtworkKind
    let title: String
    let artist: String
    let country: String

    init(kind: SearchITunesArtworkKind, title: String, artist: String, country: String? = nil) {
        self.kind = kind
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        self.country = (country ?? Locale.current.region?.identifier ?? "US").uppercased()
    }

    var cacheKey: String {
        [kind.rawValue, title.lowercased(), artist.lowercased(), country].joined(separator: "|")
    }
}

extension SearchEntity {
    /// The iTunes lookup for this entity, or nil for kinds iTunes does not
    /// publish (playlists, radio stations, metadata records).
    var itunesArtworkRequest: SearchITunesArtworkRequest? {
        switch kind {
        case .song:
            return SearchITunesArtworkRequest(kind: .song, title: title, artist: artistName)
        case .album:
            return SearchITunesArtworkRequest(kind: .album, title: albumName ?? title, artist: artistName)
        case .artist:
            return SearchITunesArtworkRequest(kind: .artist, title: title, artist: title)
        case .playlist, .radioStation, .musicMetadata:
            return nil
        }
    }
}

actor SearchITunesArtworkStore {
    static let shared = SearchITunesArtworkStore()

    private var cache: [String: String] = [:]
    private var missing: Set<String> = []
    private var inflight: [String: Task<String?, Never>] = [:]

    func cachedURL(for request: SearchITunesArtworkRequest) -> String? {
        cache[request.cacheKey]
    }

    func resolve(_ request: SearchITunesArtworkRequest) async -> String? {
        let key = request.cacheKey
        if let cached = cache[key] { return cached }
        if missing.contains(key) { return nil }
        if let task = inflight[key] { return await task.value }
        let task = Task { await Self.fetchURL(for: request) }
        inflight[key] = task
        let value = await task.value
        inflight[key] = nil
        if let value {
            cache[key] = value
        } else {
            missing.insert(key)
        }
        return value
    }

    private static func fetchURL(for request: SearchITunesArtworkRequest) async -> String? {
        guard !request.title.isEmpty else { return nil }
        if request.kind == .artist {
            if let url = await lookup(request, entity: "musicArtist", titleKey: nil) {
                return url
            }
            return await lookup(request, entity: "album", titleKey: "collectionName")
        }
        let entity = request.kind == .song ? "song" : "album"
        let titleKey = request.kind == .song ? "trackName" : "collectionName"
        return await lookup(request, entity: entity, titleKey: titleKey)
    }

    private static func lookup(
        _ request: SearchITunesArtworkRequest,
        entity: String,
        titleKey: String?
    ) async -> String? {
        let term = [request.title, request.artist]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: "5"),
            URLQueryItem(name: "country", value: request.country),
        ]
        guard let url = components?.url else { return nil }
        var urlRequest = URLRequest(url: url, timeoutInterval: 8)
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await OpenTuneNetwork.apiSession.data(for: urlRequest),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            return nil
        }

        let wantedTitle = normalized(request.title)
        let wantedArtist = normalized(request.artist)
        var best: (score: Int, url: String)?
        for result in results {
            guard let raw = result["artworkUrl100"] as? String,
                  let artwork = upgradedArtworkURL(raw) else { continue }
            var score = 0
            if let titleKey, let candidateTitle = (result[titleKey] as? String).map(normalized) {
                if !wantedTitle.isEmpty {
                    if candidateTitle == wantedTitle { score += 3 }
                    else if candidateTitle.contains(wantedTitle) || wantedTitle.contains(candidateTitle) { score += 1 }
                    else { continue }
                }
            }
            if !wantedArtist.isEmpty, let candidateArtist = (result["artistName"] as? String).map(normalized) {
                if candidateArtist == wantedArtist { score += 2 }
                else if candidateArtist.contains(wantedArtist) || wantedArtist.contains(candidateArtist) { score += 1 }
                else if request.kind != .artist { continue }
            }
            if best == nil || score > (best?.score ?? 0) {
                best = (score, artwork)
            }
        }
        return best?.url
    }

    private static func upgradedArtworkURL(_ raw: String) -> String? {
        let upgraded = raw.replacingOccurrences(of: "100x100bb", with: "600x600bb")
        guard let url = URL(string: upgraded), url.scheme?.lowercased() == "https" else { return nil }
        return upgraded
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }
}

/// Artwork resolved from the iTunes Search API. Shows a local placeholder until
/// the cover arrives; it never falls back to the catalogue thumbnail.
struct SearchITunesArtwork: View {
    let request: SearchITunesArtworkRequest
    var size: Int = Art.row
    var corner: CGFloat = AppRadius.sm
    var circle = false

    @State private var resolvedURL: String?

    var body: some View {
        Artwork(url: resolvedURL, size: size, corner: corner, circle: circle)
            .task(id: request.cacheKey) {
                if let cached = await SearchITunesArtworkStore.shared.cachedURL(for: request) {
                    resolvedURL = cached
                    return
                }
                let url = await SearchITunesArtworkStore.shared.resolve(request)
                guard !Task.isCancelled else { return }
                if let url { resolvedURL = url }
            }
    }
}
