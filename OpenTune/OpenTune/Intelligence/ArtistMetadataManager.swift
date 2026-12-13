import Foundation
import OpenTuneCore
import UIKit

// MARK: - Artist metadata manager
//
// Enriches the catalog's ArtistPage with cross-provider identity and media:
//
//   - Innertube (artist page): name, photography, monthly listeners, top songs.
//   - MusicBrainz: MBID, canonical name, disambiguation, official URL
//     relations (streaming / social / homepage) — resolved through the existing
//     `MusicBrainzEngine` entity resolver, never name-equality alone.
//   - Spotify's public oEmbed endpoint (official, no auth): hi-res artist
//     imagery and canonical title when MusicBrainz publishes a Spotify link.
//
// Spotify's public Web API does not expose monthly listener counts or
// per-track stream counts, and no client credentials exist in the app — those
// metrics are omitted rather than fabricated. Monthly listeners come from the
// artist page itself (real provider data).
//
// Persistence: `CacheStorage` (catalog policy, 24 h fresh / 7 d stale) under
// the shared catalog cache directory — offline access, request deduplication
// via an in-flight task map, and stale-while-revalidate semantics. Artwork is
// prefetched through the memory-pressure-aware `ArtworkCache`.

struct ArtistExternalLink: Codable, Hashable, Sendable {
    var title: String
    var url: String
    var systemImage: String
}

struct ArtistMetadata: Codable, Hashable, Sendable {
    var browseId: String
    var name: String?
    /// MusicBrainz/Spotify-verified display name when resolved.
    var canonicalName: String?
    /// Best available hi-res photography (Spotify oEmbed → catalog thumbnail).
    var imageURL: String?
    var musicBrainzID: String?
    var spotifyArtistID: String?
    var spotifyArtistURL: String?
    /// Spotify-published artist stats — monthly audience, follower count and
    /// chart rank. Omitted when Spotify's public endpoints don't expose them.
    var spotifyMonthlyListeners: Int64?
    var spotifyFollowers: Int64?
    var spotifyWorldRank: Int?
    /// Per-track stream counts on the artist's Spotify top tracks — matched
    /// to catalog songs by normalized title at display time.
    var topTrackPlaycounts: [SpotifyTrackPlay]
    /// e.g. MusicBrainz disambiguation for identically named artists.
    var disambiguation: String?
    /// MusicBrainz artist classification — "Person", "Group", "Orchestra"…
    var artistType: String?
    /// Where the artist is from — begin area preferred, then area/country.
    var origin: String?
    /// Life-span display — "2008–present" for groups, "Born 1990" for people.
    var activeYears: String?
    /// MusicBrainz gender when the artist is a person.
    var gender: String?
    /// Known aliases (max six, primary first).
    var aliases: [String]
    /// MusicBrainz genre tags ordered by community vote count.
    var genres: [String]
    var externalLinks: [ArtistExternalLink]
    var resolvedAt: Date

    enum CodingKeys: String, CodingKey {
        case browseId, name, canonicalName, imageURL, musicBrainzID
        case spotifyArtistID, spotifyArtistURL, spotifyMonthlyListeners
        case spotifyFollowers, spotifyWorldRank, topTrackPlaycounts
        case disambiguation, externalLinks, resolvedAt
        case artistType, origin, activeYears, gender, aliases, genres
    }

    init(browseId: String, name: String?, canonicalName: String? = nil, imageURL: String?,
         musicBrainzID: String? = nil, spotifyArtistID: String? = nil, spotifyArtistURL: String? = nil,
         spotifyMonthlyListeners: Int64? = nil, spotifyFollowers: Int64? = nil, spotifyWorldRank: Int? = nil,
         topTrackPlaycounts: [SpotifyTrackPlay] = [], disambiguation: String? = nil,
         artistType: String? = nil, origin: String? = nil, activeYears: String? = nil,
         gender: String? = nil, aliases: [String] = [], genres: [String] = [],
         externalLinks: [ArtistExternalLink], resolvedAt: Date) {
        self.browseId = browseId
        self.name = name
        self.canonicalName = canonicalName
        self.imageURL = imageURL
        self.musicBrainzID = musicBrainzID
        self.spotifyArtistID = spotifyArtistID
        self.spotifyArtistURL = spotifyArtistURL
        self.spotifyMonthlyListeners = spotifyMonthlyListeners
        self.spotifyFollowers = spotifyFollowers
        self.spotifyWorldRank = spotifyWorldRank
        self.topTrackPlaycounts = topTrackPlaycounts
        self.disambiguation = disambiguation
        self.artistType = artistType
        self.origin = origin
        self.activeYears = activeYears
        self.gender = gender
        self.aliases = aliases
        self.genres = genres
        self.externalLinks = externalLinks
        self.resolvedAt = resolvedAt
    }

    /// Additive decode — records written by older builds stay loadable when
    /// new fields appear.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        browseId = try c.decode(String.self, forKey: .browseId)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        canonicalName = try c.decodeIfPresent(String.self, forKey: .canonicalName)
        imageURL = try c.decodeIfPresent(String.self, forKey: .imageURL)
        musicBrainzID = try c.decodeIfPresent(String.self, forKey: .musicBrainzID)
        spotifyArtistID = try c.decodeIfPresent(String.self, forKey: .spotifyArtistID)
        spotifyArtistURL = try c.decodeIfPresent(String.self, forKey: .spotifyArtistURL)
        spotifyMonthlyListeners = try c.decodeIfPresent(Int64.self, forKey: .spotifyMonthlyListeners)
        spotifyFollowers = try c.decodeIfPresent(Int64.self, forKey: .spotifyFollowers)
        spotifyWorldRank = try c.decodeIfPresent(Int.self, forKey: .spotifyWorldRank)
        topTrackPlaycounts = try c.decodeIfPresent([SpotifyTrackPlay].self, forKey: .topTrackPlaycounts) ?? []
        disambiguation = try c.decodeIfPresent(String.self, forKey: .disambiguation)
        artistType = try c.decodeIfPresent(String.self, forKey: .artistType)
        origin = try c.decodeIfPresent(String.self, forKey: .origin)
        activeYears = try c.decodeIfPresent(String.self, forKey: .activeYears)
        gender = try c.decodeIfPresent(String.self, forKey: .gender)
        aliases = try c.decodeIfPresent([String].self, forKey: .aliases) ?? []
        genres = try c.decodeIfPresent([String].self, forKey: .genres) ?? []
        externalLinks = try c.decodeIfPresent([ArtistExternalLink].self, forKey: .externalLinks) ?? []
        resolvedAt = try c.decodeIfPresent(Date.self, forKey: .resolvedAt) ?? .distantPast
    }

    /// Stream count for a catalog song, matched by normalized title.
    func playcount(for song: Song) -> Int64? {
        let normalized = MotionArtworkPolicy.normalize(TrackNameCleaner.clean(title: song.title, artist: song.artist).title)
        guard !normalized.isEmpty else { return nil }
        return topTrackPlaycounts.first { $0.normalizedTitle == normalized }?.playcount
    }

    /// Compact display form — 1.2B / 340M / 45K.
    static func formattedPlaycount(_ count: Int64) -> String {
        switch count {
        case 1_000_000_000...:
            return String(format: "%.1fB", Double(count) / 1_000_000_000)
        case 1_000_000...:
            return String(format: "%.1fM", Double(count) / 1_000_000)
        case 10_000...:
            return String(format: "%.0fK", Double(count) / 1_000)
        default:
            return formattedAudience(count)
        }
    }

    /// Full grouped display — 12,345,678.
    static func formattedAudience(_ count: Int64) -> String {
        audienceFormatter.string(from: NSNumber(value: count)) ?? "\(count)"
    }

    private static let audienceFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter
    }()
}

actor ArtistMetadataManager {
    static let shared = ArtistMetadataManager()

    private let storage: CacheStorage
    private var inFlight: [String: Task<ArtistMetadata?, Never>] = [:]

    init(storage: CacheStorage? = nil) {
        self.storage = storage ?? CacheStorage(
            policy: CachePolicy(
                category: .catalog,
                ttl: 86_400,
                staleTTL: 7 * 86_400,
                maxMemoryEntries: 128,
                maxMemoryBytes: 2 * 1024 * 1024,
                maxDiskEntries: 400,
                maxDiskBytes: 4 * 1024 * 1024,
                defaultMode: .staleWhileRevalidate
            ),
            directory: OpenTuneCacheLocations.directory(for: .catalog)
                .appendingPathComponent("ArtistMetadata", isDirectory: true)
        )
    }

    /// Last-known cached metadata — no network. For immediate display while a
    /// fresh `metadata(for:)` call resolves.
    func cached(for browseId: String) async -> ArtistMetadata? {
        await storage.load(ArtistMetadata.self, forKey: browseId, allowStale: true)?.value
    }

    /// Fresh metadata with stale-while-revalidate semantics: a fresh cache hit
    /// returns immediately; otherwise providers resolve concurrently and the
    /// result is persisted. Failures fall back to the stale cache.
    func metadata(for browseId: String, name: String?, thumbnailUrl: String?) async -> ArtistMetadata? {
        // Flag off: no resolution, no provider requests — ArtistView uses the
        // catalog page alone. Cached entries stay readable so the flag can be
        // toggled without data loss.
        guard FeatureFlags.isEnabled(FeatureFlags.artistMetadata) else { return nil }
        if let cached = await storage.load(ArtistMetadata.self, forKey: browseId, allowStale: false) {
            return cached.value
        }
        if let running = inFlight[browseId] {
            return await running.value
        }
        let task = Task<ArtistMetadata?, Never> { [self] in
            await self.resolve(browseId: browseId, name: name, thumbnailUrl: thumbnailUrl)
        }
        inFlight[browseId] = task
        let resolved = await task.value
        inFlight.removeValue(forKey: browseId)
        if let resolved {
            await storage.store(resolved, forKey: browseId)
            return resolved
        }
        return await storage.load(ArtistMetadata.self, forKey: browseId, allowStale: true)?.value
    }

    func invalidate(_ browseId: String) async {
        await storage.remove(forKey: browseId)
    }

    // MARK: - Resolution

    private func resolve(browseId: String, name: String?, thumbnailUrl: String?) async -> ArtistMetadata? {
        var metadata = ArtistMetadata(
            browseId: browseId,
            name: name,
            imageURL: thumbnailUrl,
            externalLinks: [],
            resolvedAt: Date()
        )
        var enriched = false

        // MusicBrainz: identity resolution via the entity resolver (link store
        // persists verified browseId↔MBID pairs for 30 days — no name guessing).
        let artistName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !artistName.isEmpty,
           let engine = await MusicBrainzRuntime.shared.engine,
           let resolution = try? await engine.resolver.resolveArtist(
               name: artistName, localID: browseId, priority: .visibleContent
           ),
           !resolution.ambiguous {
            metadata.musicBrainzID = resolution.artist.id
            metadata.canonicalName = resolution.artist.name
            metadata.disambiguation = resolution.artist.disambiguation
            enriched = true
            if let full = try? await engine.client.lookupArtist(resolution.artist.id, priority: .visibleContent) {
                metadata.externalLinks = Self.externalLinks(from: full)
                metadata.artistType = full.type
                metadata.origin = full.beginArea?.name ?? full.area?.name ?? full.country
                metadata.activeYears = Self.activeYears(from: full)
                metadata.gender = full.gender
                metadata.aliases = Array((full.aliases ?? []).compactMap { $0.name?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(6))
                metadata.genres = Array((full.tags ?? [])
                    .sorted { ($0.count ?? 0) > ($1.count ?? 0) }
                    .map(\.name)
                    .prefix(8))
                if let spotify = Self.spotifyArtistURL(from: full) {
                    metadata.spotifyArtistURL = spotify
                    metadata.spotifyArtistID = Self.spotifyArtistID(from: spotify)
                }
            }
        }

        // Spotify artist stats: monthly audience, followers, world rank and
        // per-track play counts — Spotify's public endpoints only, never
        // fabricated. Gated by the dedicated flag, degrades to omission.
        if let spotifyID = metadata.spotifyArtistID,
           let stats = await SpotifyArtistStatsProvider.shared.stats(forArtistID: spotifyID) {
            metadata.spotifyMonthlyListeners = stats.monthlyListeners
            metadata.spotifyFollowers = stats.followers
            metadata.spotifyWorldRank = stats.worldRank
            metadata.topTrackPlaycounts = stats.topTracks
            // The artist page's avatar payload is the real press photo —
            // prefer it over the catalog thumbnail and the oEmbed preview.
            if let image = stats.imageURL, !image.isEmpty {
                metadata.imageURL = image
            }
            enriched = true
        }

        // Spotify oEmbed: documented public endpoint — canonical title and a
        // hi-res press image for artists MusicBrainz links to Spotify.
        if let spotifyURL = metadata.spotifyArtistURL,
           let embed = await Self.spotifyOEmbed(artistURL: spotifyURL) {
            if let image = embed.thumbnailURL, !image.isEmpty {
                metadata.imageURL = image
            }
            if metadata.canonicalName == nil, let title = embed.title, !title.isEmpty {
                metadata.canonicalName = title
            }
            enriched = true
        }

        // Prefetch the chosen hero image so the header paints without a fetch.
        if let imageURL = metadata.imageURL {
            await ArtworkCache.shared.prefetch(urlStrings: [imageURL], pixelSize: Art.player)
        }

        guard enriched || metadata.name != nil else { return nil }
        return metadata
    }

    // MARK: - MusicBrainz link extraction

    private static func spotifyArtistURL(from artist: MusicBrainzArtist) -> String? {
        artist.relations?.lazy
            .compactMap { $0.url?.resource }
            .first { $0.contains("open.spotify.com/artist/") }
    }

    private static func spotifyArtistID(from url: String) -> String? {
        guard let range = url.range(of: "open.spotify.com/artist/") else { return nil }
        var id = String(url[range.upperBound...])
        if let query = id.firstIndex(of: "?") { id = String(id[..<query]) }
        if let slash = id.firstIndex(of: "/") { id = String(id[..<slash]) }
        return id.isEmpty ? nil : id
    }

    private static func externalLinks(from artist: MusicBrainzArtist) -> [ArtistExternalLink] {
        let resources = artist.relations?.compactMap { $0.url?.resource } ?? []
        var seen = Set<String>()
        var links: [ArtistExternalLink] = []
        for resource in resources {
            guard seen.insert(resource).inserted,
                  let (title, icon) = linkPresentation(for: resource) else { continue }
            links.append(ArtistExternalLink(title: title, url: resource, systemImage: icon))
        }
        return links
    }

    /// "2008–present" for groups, "Born 1990" for people — from the
    /// MusicBrainz life-span. Nothing is invented; missing ends read as
    /// "present" for groups only.
    private static func activeYears(from artist: MusicBrainzArtist) -> String? {
        let begin = artist.lifeSpan?.begin?.rawValue
        let end = artist.lifeSpan?.ended == true ? artist.lifeSpan?.end?.rawValue : nil
        guard let begin, !begin.isEmpty else { return nil }
        let beginYear = String(begin.prefix(4))
        if artist.type == "Person" {
            guard let end, !end.isEmpty else { return "Born \(beginYear)" }
            return "\(beginYear)–\(String(end.prefix(4)))"
        }
        guard let end, !end.isEmpty else { return "\(beginYear)–present" }
        return "\(beginYear)–\(String(end.prefix(4)))"
    }

    /// Human-facing label + SF Symbol for a relation URL, by provider domain.
    private static func linkPresentation(for urlString: String) -> (String, String)? {
        guard let host = URL(string: urlString)?.host?.lowercased() else { return nil }
        let table: [(match: String, title: String, icon: String)] = [
            ("open.spotify.com", "Spotify", "dot.radiowaves.left.and.right"),
            ("music.apple.com", "Apple Music", "applelogo"),
            ("soundcloud.com", "SoundCloud", "cloud.fill"),
            ("bandcamp.com", "Bandcamp", "bag.fill"),
            ("youtube.com", "YouTube", "play.rectangle.fill"),
            ("youtu.be", "YouTube", "play.rectangle.fill"),
            ("instagram.com", "Instagram", "camera.fill"),
            ("facebook.com", "Facebook", "person.2.fill"),
            ("twitter.com", "X", "at"),
            ("x.com", "X", "at"),
            ("tiktok.com", "TikTok", "music.note"),
            ("wikipedia.org", "Wikipedia", "book.fill"),
            ("wikidata.org", "Wikidata", "link"),
            ("discogs.com", "Discogs", "opticaldisc"),
            ("last.fm", "Last.fm", "dot.radiowaves.right"),
            ("deezer.com", "Deezer", "waveform"),
            ("tidal.com", "TIDAL", "waveform"),
        ]
        for entry in table where host == entry.match || host.hasSuffix(".\(entry.match)") {
            return (entry.title, entry.icon)
        }
        if urlString.hasPrefix("http") {
            return ("Website", "link")
        }
        return nil
    }

    // MARK: - Spotify oEmbed (public, unauthenticated)

    private struct SpotifyOEmbedResponse: Decodable {
        var title: String?
        var thumbnail_url: String?
    }

    /// `open.spotify.com/oembed` — Spotify's officially supported public
    /// endpoint for provider metadata; one bounded retry honors `Retry-After`.
    private static func spotifyOEmbed(artistURL: String) async -> (title: String?, thumbnailURL: String?)? {
        var components = URLComponents(string: "https://open.spotify.com/oembed")
        components?.queryItems = [URLQueryItem(name: "url", value: artistURL)]
        guard let url = components?.url else { return nil }

        var delayNs: UInt64 = 500_000_000
        for _ in 0..<3 {
            if Task.isCancelled { return nil }
            do {
                var request = URLRequest(url: url, timeoutInterval: 12)
                request.setValue("Listenify iOS", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await OpenTuneNetwork.apiSession.data(for: request)
                guard let http = response as? HTTPURLResponse else { return nil }
                switch http.statusCode {
                case 200..<300:
                    guard let decoded = try? JSONDecoder().decode(SpotifyOEmbedResponse.self, from: data) else {
                        return nil
                    }
                    return (decoded.title, decoded.thumbnail_url)
                case 429:
                    let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
                    let wait = retryAfter.map { UInt64(min($0, 8) * 1_000_000_000) } ?? delayNs
                    try? await Task.sleep(nanoseconds: wait)
                    delayNs *= 3
                case 500..<600:
                    try? await Task.sleep(nanoseconds: delayNs)
                    delayNs *= 3
                default:
                    return nil
                }
            } catch {
                if Task.isCancelled { return nil }
                try? await Task.sleep(nanoseconds: delayNs)
                delayNs *= 3
            }
        }
        return nil
    }
}
