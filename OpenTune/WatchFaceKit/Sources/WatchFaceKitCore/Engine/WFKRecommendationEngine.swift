import Foundation

public struct WFKRecommendationArtist: Codable, Hashable, Sendable {
    public var id: String?
    public var name: String
    public var artworkID: String?
    public var score: Int

    public init(id: String? = nil, name: String, artworkID: String? = nil, score: Int = 1) {
        self.id = id
        self.name = name
        self.artworkID = artworkID
        self.score = score
    }
}

public struct WFKRecommendationAlbum: Codable, Hashable, Sendable {
    public var id: String?
    public var name: String
    public var artist: String
    public var artworkID: String?
    public var score: Int

    public init(id: String? = nil, name: String, artist: String = "", artworkID: String? = nil, score: Int = 1) {
        self.id = id
        self.name = name
        self.artist = artist
        self.artworkID = artworkID
        self.score = score
    }
}

public struct WFKRecommendationPlaylist: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var score: Int

    public init(id: String, name: String, score: Int = 1) {
        self.id = id
        self.name = name
        self.score = score
    }
}

public struct WFKSavedFaceSummary: Codable, Hashable, Sendable {
    public var templateID: String
    public var artworkID: String?
    public var templateCategory: WFKFaceCategory?

    public init(templateID: String, artworkID: String? = nil, templateCategory: WFKFaceCategory? = nil) {
        self.templateID = templateID
        self.artworkID = artworkID
        self.templateCategory = templateCategory
    }
}

/// Everything the recommendation engine may use. Built from existing Listenify
/// data (library, play counts, saved faces, settings) — never from a new
/// tracking store or an external service.
public struct WFKRecommendationInput: Codable, Hashable, Sendable {
    public var favoriteArtists: [WFKRecommendationArtist]
    public var frequentAlbums: [WFKRecommendationAlbum]
    public var favoritePlaylists: [WFKRecommendationPlaylist]
    public var preferredPalette: WFKColorPalette?
    public var preferredTypography: WFKTypographyPreset?
    public var savedFaces: [WFKSavedFaceSummary]
    public var listenedMinutes: Int
    public var listeningTopHour: Int?
    public var prefersReducedArtwork: Bool
    public var musicPreferences: [String]
    public var device: WFKDeviceProfile?

    public init(
        favoriteArtists: [WFKRecommendationArtist] = [],
        frequentAlbums: [WFKRecommendationAlbum] = [],
        favoritePlaylists: [WFKRecommendationPlaylist] = [],
        preferredPalette: WFKColorPalette? = nil,
        preferredTypography: WFKTypographyPreset? = nil,
        savedFaces: [WFKSavedFaceSummary] = [],
        listenedMinutes: Int = 0,
        listeningTopHour: Int? = nil,
        prefersReducedArtwork: Bool = false,
        musicPreferences: [String] = [],
        device: WFKDeviceProfile? = nil
    ) {
        self.favoriteArtists = favoriteArtists
        self.frequentAlbums = frequentAlbums
        self.favoritePlaylists = favoritePlaylists
        self.preferredPalette = preferredPalette
        self.preferredTypography = preferredTypography
        self.savedFaces = savedFaces
        self.listenedMinutes = listenedMinutes
        self.listeningTopHour = listeningTopHour
        self.prefersReducedArtwork = prefersReducedArtwork
        self.musicPreferences = musicPreferences
        self.device = device
    }

    public static let empty = WFKRecommendationInput()
}

public struct WFKRecommendation: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var templateID: String
    public var title: String
    public var subtitle: String
    public var reason: String
    public var suggestedStyle: WFKFaceStyle
    public var suggestedArtwork: WFKArtworkReference?
    public var category: WFKFaceCategory

    public init(
        id: String,
        templateID: String,
        title: String,
        subtitle: String,
        reason: String,
        suggestedStyle: WFKFaceStyle,
        suggestedArtwork: WFKArtworkReference?,
        category: WFKFaceCategory
    ) {
        self.id = id
        self.templateID = templateID
        self.title = title
        self.subtitle = subtitle
        self.reason = reason
        self.suggestedStyle = suggestedStyle
        self.suggestedArtwork = suggestedArtwork
        self.category = category
    }
}

/// On-device, deterministic recommendations. No external AI service is used,
/// no personal data leaves the device, and the engine never returns the same
/// template/artwork pair twice.
public enum WFKRecommendationEngine {
    public static let templateSlugs = [
        "artist": "com.listenify.face.artist",
        "artwork": "com.listenify.face.artwork",
        "spectrum": "com.listenify.face.spectrum",
        "vinyl": "com.listenify.face.vinyl",
        "album": "com.listenify.face.album",
        "playlist": "com.listenify.face.playlist",
        "favorites": "com.listenify.face.favorites",
        "rewind": "com.listenify.face.rewind",
        "modular": "com.listenify.face.modular",
        "midnight": "com.listenify.face.midnight",
        "focus": "com.listenify.face.focus",
        "gradient": "com.listenify.face.gradient",
        "signature": "com.listenify.face.signature",
        "ambient": "com.listenify.face.ambient",
    ]

    private struct Candidate {
        var recommendation: WFKRecommendation
        var score: Int
    }

    public static func recommendations(
        input: WFKRecommendationInput,
        templates: [WFKFaceTemplate],
        limit: Int = 8,
        now: Date = Date()
    ) -> [WFKRecommendation] {
        let engine = WFKTemplateEngine(nativeTemplates: [], presets: templates)
        let available = WFKCompatibilityEngine.availableTemplates(engine.templates, for: input.device)
        var byID: [String: WFKFaceTemplate] = [:]
        for template in available { byID[template.id] = template }
        var candidates: [Candidate] = []

        func style(for template: WFKFaceTemplate, artwork: WFKArtworkReference?, source: WFKArtworkSource?) -> WFKFaceStyle {
            var style = template.preview.style
            if let palette = input.preferredPalette {
                style.palette = palette
            }
            if let typography = input.preferredTypography, template.supports(option: .typographyPresets) {
                style.typography = typography
            }
            if let source, template.supports(sourceKind: source.kind) {
                style.artwork.source = source
            }
            if let artwork, template.artworkCapabilities.supportsArtwork {
                style.artwork.reference = artwork
                if style.artwork.overlay == .none { style.artwork.overlay = .bottomScrim }
            }
            return style
        }

        func add(templateSlug: String, key: String, reason: String, artwork: WFKArtworkReference?, source: WFKArtworkSource?, baseScore: Int) {
            guard let template = byID[templateSlugs[templateSlug] ?? templateSlug] else { return }
            let id = "rec.\(templateSlug).\(key)"
            let style = style(for: template, artwork: artwork, source: source)
            let nativeBonus = template.nativeCapability.isValidated ? 25 : 0
            let titleSuffix: String
            if let title = artwork?.title, !title.isEmpty {
                titleSuffix = " · \(title)"
            } else {
                titleSuffix = ""
            }
            let recommendation = WFKRecommendation(
                id: id,
                templateID: template.id,
                title: "\(template.displayName)\(titleSuffix)",
                subtitle: template.summary,
                reason: reason,
                suggestedStyle: style,
                suggestedArtwork: artwork,
                category: template.category
            )
            var score = baseScore + nativeBonus
            // Prefer look-alike templates the user already saves.
            if input.savedFaces.contains(where: { $0.templateID == template.id }) { score += 5 }
            candidates.append(Candidate(recommendation: recommendation, score: score))
        }

        // 1. Frequently played artists, paired with artwork-led templates.
        let artists = input.favoriteArtists
            .filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { lhs, rhs in lhs.score != rhs.score ? lhs.score > rhs.score : lhs.name > rhs.name }
        let artistTemplates = ["artist", "artwork", "spectrum", "vinyl"]
        for (index, artist) in artists.prefix(2).enumerated() {
            let slug = artistTemplates[index % artistTemplates.count]
            let name = artist.name
            let ref = WFKArtworkReference(
                id: artist.artworkID ?? "artist.\(name.lowercased())",
                title: name,
                subtitle: "Artist",
                rights: .thirdPartyArtwork,
                sourceDescription: "Artist artwork"
            )
            let source: WFKArtworkSource = .artist(id: artist.id ?? "", name: name)
            add(
                templateSlug: slug,
                key: "artist.\(name.lowercased())",
                reason: "Because you listen to \(name).",
                artwork: ref,
                source: source,
                baseScore: 80 - index * 4
            )
        }

        // 2. Frequently played albums.
        let albums = input.frequentAlbums
            .filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { lhs, rhs in lhs.score != rhs.score ? lhs.score > rhs.score : lhs.name > rhs.name }
        for (index, album) in albums.prefix(2).enumerated() {
            let slug = index == 0 ? "album" : "artwork"
            let ref = WFKArtworkReference(
                id: album.artworkID ?? "album.\(album.name.lowercased())",
                title: album.name,
                subtitle: album.artist,
                rights: .thirdPartyArtwork,
                sourceDescription: "Album artwork"
            )
            let source: WFKArtworkSource = .album(id: album.id ?? "", name: album.name, artist: album.artist)
            add(
                templateSlug: slug,
                key: "album.\(album.name.lowercased())",
                reason: "From an album you play often.",
                artwork: ref,
                source: source,
                baseScore: 74 - index * 4
            )
        }

        // 3. Favorite playlist.
        if let playlist = input.favoritePlaylists
            .filter({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            .sorted(by: { lhs, rhs in lhs.score != rhs.score ? lhs.score > rhs.score : lhs.name > rhs.name })
            .first {
            add(
                templateSlug: "playlist",
                key: "playlist.\(playlist.name.lowercased())",
                reason: "Built around \(playlist.name), one of your playlists.",
                artwork: nil,
                source: .playlist(id: playlist.id),
                baseScore: 70
            )
        }

        // 4. Listening habits and statistics.
        if input.listenedMinutes > 0 {
            let hour = input.listeningTopHour
            let evening = hour.map { $0 >= 20 || $0 < 5 } ?? false
            add(
                templateSlug: "rewind",
                key: "stats",
                reason: "Your listening time and top songs, ready for your wrist.",
                artwork: nil,
                source: .rewind,
                baseScore: 66
            )
            if evening {
                add(
                    templateSlug: "midnight",
                    key: "night",
                    reason: "You often listen late, so this dark design suits your evenings.",
                    artwork: nil,
                    source: nil,
                    baseScore: 60
                )
            }
            add(
                templateSlug: "modular",
                key: "stats",
                reason: "Shows listening statistics and quick music shortcuts together.",
                artwork: nil,
                source: nil,
                baseScore: 58
            )
        }

        // 5. Preferred appearance from saved faces and settings.
        if let palette = input.preferredPalette {
            add(
                templateSlug: "gradient",
                key: "palette",
                reason: "Uses the colors you chose for your saved faces.",
                artwork: nil,
                source: nil,
                baseScore: input.savedFaces.isEmpty ? 40 : 64
            )
        }
        if input.prefersReducedArtwork {
            add(
                templateSlug: "focus",
                key: "calm",
                reason: "A quiet face with no artwork, matching your preview preferences.",
                artwork: nil,
                source: nil,
                baseScore: 62
            )
        }
        if !input.savedFaces.isEmpty {
            add(
                templateSlug: "signature",
                key: "saved",
                reason: "A Listenify signature face alongside the ones you saved.",
                artwork: nil,
                source: nil,
                baseScore: 52
            )
        }

        // 6. Explicit music preferences that match a preset's keywords.
        let preferences = input.musicPreferences.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty }
        for preference in preferences {
            let matching = available.filter { template in
                template.keywords.contains { $0.lowercased().contains(preference) || preference.contains($0.lowercased()) }
            }
            if let template = matching.first {
                add(
                    templateSlug: template.id,
                    key: "pref.\(preference)",
                    reason: "Matches your preference: \(preference).",
                    artwork: nil,
                    source: nil,
                    baseScore: 56
                )
            }
        }

        // Fallback recommendations so the shelf is never empty, even offline
        // with no listening data.
        add(templateSlug: "artwork", key: "start", reason: "A great starting point: your album artwork, front and center.", artwork: nil, source: nil, baseScore: 20)
        add(templateSlug: "modular", key: "start", reason: "Music information and shortcuts at a glance.", artwork: nil, source: nil, baseScore: 18)

        // Deduplicate by template + artwork and by template id, then sort
        // deterministically.
        var usedKeys = Set<String>()
        var usedTemplates = Set<String>()
        let savedKeys = Set(input.savedFaces.map { "\($0.templateID)|\($0.artworkID ?? "")" })
        let sorted = candidates.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.recommendation.id < rhs.recommendation.id
        }
        var result: [WFKRecommendation] = []
        for candidate in sorted {
            let rec = candidate.recommendation
            let pairKey = "\(rec.templateID)|\(rec.suggestedArtwork?.id ?? "")"
            guard usedKeys.insert(pairKey).inserted else { continue }
            guard usedTemplates.insert(rec.templateID).inserted else { continue }
            if savedKeys.contains(pairKey), rec.suggestedArtwork != nil { continue }
            result.append(rec)
            if result.count >= max(0, limit) { break }
        }
        return result
    }

    /// Template ids a user can pin to favorites; kept here so the UI and tests
    /// share one list of valid preset ids.
    public static var recommendedTemplateIDs: [String] {
        templateSlugs.values.sorted()
    }

}
