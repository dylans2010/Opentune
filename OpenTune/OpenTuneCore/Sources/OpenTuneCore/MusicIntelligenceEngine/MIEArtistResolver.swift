import Foundation

/// A canonically resolved artist identity.
public struct MIEResolvedArtist: Hashable, Sendable {
    /// Display name (catalogue-preferred spelling when known).
    public var name: String
    /// YouTube Music artist browse id when the catalogue confirmed one.
    public var browseId: String?
    /// 0...1 — how confident the resolution is.
    public var confidence: Double
    /// Alternative same-named artists considered and rejected.
    public var rejectedAlternatives: [String]

    public init(name: String, browseId: String? = nil, confidence: Double = 0.5, rejectedAlternatives: [String] = []) {
        self.name = name
        self.browseId = browseId
        self.confidence = confidence
        self.rejectedAlternatives = rejectedAlternatives
    }
}

/// Resolves artist names to canonical identities. Resolution order:
/// 1. exact/normalised match against artists already present in the listener's
///    library and Music Memory (free, offline, authoritative for their catalog),
/// 2. catalogue search for "<name> artist" browse results (canonical browse id),
/// 3. fallback: the name itself with low confidence — usable for query
///    building but flagged so validation knows credits are name-based only.
public struct MIEArtistResolver: Sendable {
    public var source: RecommendationCatalogSource
    public var knownArtists: [String]

    public init(source: RecommendationCatalogSource = InnertubeRecommendationSource(), knownArtists: [String] = []) {
        self.source = source
        self.knownArtists = knownArtists
    }

    /// Resolves one artist name. Never throws; unresolvable names return a
    /// low-confidence result so callers can decide to drop or clarify.
    public func resolve(_ name: String) async -> MIEResolvedArtist {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return MIEResolvedArtist(name: name, confidence: 0) }

        // 1. Library/memory exact match.
        var bestLibrary: String?
        for candidate in knownArtists {
            if MIENameMatcher.namesMatch(candidate, trimmed) {
                bestLibrary = candidate
                break
            }
        }
        if let bestLibrary {
            return MIEResolvedArtist(name: bestLibrary, confidence: 0.9)
        }

        // 2. Catalogue artist browse result.
        do {
            let results = try await MusicCatalogSearch.shared.results("\(trimmed) artist")
            var artistHit: BrowseItem?
            var alternatives: [String] = []
            for result in results {
                guard case let .browse(item) = result, item.type == .artist else { continue }
                if MIENameMatcher.namesMatch(item.title, trimmed) || item.title.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil {
                    if artistHit == nil {
                        artistHit = item
                    } else {
                        alternatives.append(item.title)
                    }
                }
            }
            if let artistHit {
                return MIEResolvedArtist(
                    name: artistHit.title,
                    browseId: artistHit.browseId,
                    confidence: alternatives.isEmpty ? 0.95 : 0.8,
                    rejectedAlternatives: alternatives
                )
            }
        } catch {
            // Offline or provider failure: fall through to name-only.
        }

        // 3. Name-only fallback.
        return MIEResolvedArtist(name: trimmed, confidence: 0.4)
    }

    /// Resolves many names with bounded concurrency.
    public func resolveAll(_ names: [String]) async -> [String: MIEResolvedArtist] {
        var resolved: [String: MIEResolvedArtist] = [:]
        await withTaskGroup(of: (String, MIEResolvedArtist).self) { group in
            for name in names.prefix(12) {
                group.addTask { (name, await self.resolve(name)) }
            }
            for await (name, artist) in group {
                resolved[name] = artist
            }
        }
        return resolved
    }
}

/// Resolves albums, songs and other entities mentioned in a request.
public struct MIEEntityResolver: Sendable {
    public var source: RecommendationCatalogSource

    public init(source: RecommendationCatalogSource = InnertubeRecommendationSource()) {
        self.source = source
    }

    /// Finds catalogue songs matching an explicit song/album mention.
    /// Used for similarity seeds and required-album constraints.
    public func findSongs(matching mention: String, limit: Int = 20) async -> [Song] {
        let trimmed = mention.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let songs = (try? await source.searchSongCatalog(trimmed)) ?? []
        return Array(songs.prefix(limit))
    }

    /// Finds the best album-name match among catalogue results.
    public func findAlbum(named name: String) async -> String? {
        let results = (try? await MusicCatalogSearch.shared.results("\(name) album")) ?? []
        var best: String?
        var bestScore = Int.max
        for result in results {
            guard case let .browse(item) = result, item.type == .album else { continue }
            if let score = FuzzyMatcher.score(query: name, in: [item.title]) {
                if score < bestScore { bestScore = score; best = item.title }
            }
        }
        return best
    }
}
