import OpenTuneCore
import SwiftUI

enum SearchITunesArtworkKind: String, Hashable, Sendable {
    case song
    case album
    case artist
    case playlist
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
        case .playlist:
            return SearchITunesArtworkRequest(kind: .playlist, title: title, artist: artistName)
        case .radioStation, .musicMetadata:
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
            // Only an iTunes artist portrait is allowed here. Never fall back to
            // an album cover, which would show the wrong kind of image.
            return await lookup(request, entity: "musicArtist", titleKey: nil)
        }
        let entity: String
        let titleKey: String
        switch request.kind {
        case .song, .playlist:
            entity = "song"
            titleKey = "trackName"
        case .album:
            entity = "album"
            titleKey = "collectionName"
        case .artist:
            entity = "musicArtist"
            titleKey = "artistName"
        }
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

/// Square cover made only from iTunes-resolved song artwork. Used for mixes,
/// playlists and saved collections in Search, where the source songs exist but
/// their provider thumbnails must not be shown.
struct SearchITunesMixCover: View {
    let songs: [Song]
    var corner: CGFloat = AppRadius.sm

    private var tiles: [SearchITunesArtworkRequest?] {
        let unique = songs.reduce(into: [Song]()) { result, song in
            guard !result.contains(where: { $0.videoId == song.videoId }) else { return }
            result.append(song)
        }
        return (0..<4).map { index in
            guard index < unique.count else { return nil }
            let song = unique[index]
            let title = song.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let artist = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            return SearchITunesArtworkRequest(kind: .song, title: title, artist: artist)
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let cell = side / 2
            let tiles = tiles
            ZStack {
                AppTheme.card
                VStack(spacing: 0) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(0..<2, id: \.self) { column in
                                tile(tiles[row * 2 + column], side: cell)
                            }
                        }
                    }
                }
                if tiles.allSatisfy({ $0 == nil }) {
                    Image(systemName: "music.note.list")
                        .font(.body)
                        .foregroundStyle(AppTheme.tertiaryText)
                }
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func tile(_ request: SearchITunesArtworkRequest?, side: CGFloat) -> some View {
        if let request {
            SearchITunesArtwork(request: request, size: Int(side), corner: 0)
                .frame(width: side, height: side)
        } else {
            ZStack {
                AppTheme.card
                Image(systemName: "music.note")
                    .font(.caption)
                    .foregroundStyle(AppTheme.tertiaryText)
            }
            .frame(width: side, height: side)
        }
    }
}

/// Plain placeholder shown while an iTunes cover resolves or when iTunes has
/// no match. Search never fills this with the catalogue's thumbnail.
struct SearchArtworkPlaceholder: View {
    var symbol: String = "music.note"
    var corner: CGFloat = AppRadius.sm
    var circle = false

    var body: some View {
        ZStack {
            AppTheme.card
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(AppTheme.tertiaryText)
        }
        .clipShape(circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: corner, style: .continuous)))
        .accessibilityHidden(true)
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
