import Foundation

/// The likely musical intent of a listening session. These are internal
/// recommendation concepts, not statements about the user's emotions.
public enum ListeningIntent: String, Codable, Hashable, Sendable, CaseIterable {
    case familiar
    case discovery
    case artistFocus
    case albumFocus
    case genreFocus
    case playlist
    case energetic
    case relaxed
    case nostalgic
    case repeatedFavorite
    case directed
}

/// An intent estimate with the evidence that produced it.
public struct ListeningIntentEstimate: Hashable, Sendable {
    public var intent: ListeningIntent
    public var confidence: Double
    public var evidence: String

    public init(intent: ListeningIntent, confidence: Double, evidence: String) {
        self.intent = intent
        self.confidence = confidence.isFinite ? AffinityMath.clamp(confidence, 0, 1) : 0
        self.evidence = evidence
    }
}

/// Infers intent from session behaviour alone. An explicit instruction
/// always wins over an inference; with too little evidence it reports
/// `.familiar` at low confidence rather than guessing.
public enum ListeningIntentEngine {
    public static func infer(
        events: [ListeningEvent],
        profile: UserMusicProfile,
        context: RecommendationContextSnapshot,
        instruction: RecommendationInstruction? = nil
    ) -> ListeningIntentEstimate {
        if let instruction, let objective = instruction.objective {
            switch objective {
            case .discovery: return estimate(.discovery, 1, "explicit instruction")
            case .rediscovery: return estimate(.nostalgic, 1, "explicit instruction")
            case .dj, .intelligentShuffle: return estimate(.directed, 1, "explicit instruction")
            case .search, .similar: return estimate(.genreFocus, 0.8, "explicit instruction")
            case .moodStation: return estimate(.relaxed, 0.7, "explicit instruction")
            default: break
            }
        }
        guard events.count >= 3 else {
            return estimate(.familiar, 0.2, "too little session evidence")
        }

        let window = events.suffix(30)
        let tracks = window.filter { $0.item.isTrack }
        guard !tracks.isEmpty else { return estimate(.familiar, 0.2, "no tracks in session") }
        let total = Double(tracks.count)
        var known = 0.0
        var completed = 0.0
        var skipped = 0.0
        var artists = Set<String>()
        var albums = Set<String>()
        var genres = Set<String>()
        var longestRunArtist = 0
        var currentArtist = ""
        var currentRun = 0

        for event in tracks {
            let id = event.item.id
            // A repeat is a *replay*: observed more than once. Mere
            // membership in the recent list is exposure, not repetition,
            // and counting it as a repeat made every fresh session look
            // like a repeated favourite and buried the discovery signal.
            if profile.playCounts[id, default: 0] > 1 { known += 1 }
            if event.kind == .playbackCompleted { completed += 1 }
            if event.kind == .skipped && event.origin == .user { skipped += 1 }
            if !event.item.artistKey.isEmpty { artists.insert(event.item.artistKey) }
            if !event.item.albumKey.isEmpty { albums.insert(event.item.albumKey) }
            if !event.item.genreKey.isEmpty { genres.insert(event.item.genreKey) }
            if event.item.artistKey == currentArtist {
                currentRun += 1
            } else {
                currentArtist = event.item.artistKey
                currentRun = 1
            }
            longestRunArtist = max(longestRunArtist, currentRun)
        }

        let discoveryShare = 1 - known / total
        let repeatShare = known / total
        let completionShare = completed / total
        let skipShare = skipped / total
        let artistBreadth = Double(artists.count) / total
        let genreBreadth = Double(genres.count) / total

        if longestRunArtist >= 4 && artistBreadth < 0.5 {
            return estimate(.artistFocus, 0.55 + 0.3 * (1 - artistBreadth), "a sustained artist run")
        }
        if repeatShare >= 0.4 && completionShare >= 0.6 {
            return estimate(.repeatedFavorite, 0.5 + repeatShare * 0.4, "repeated completed tracks")
        }
        if discoveryShare >= 0.6 && skipShare < 0.25 {
            return estimate(.discovery, 0.45 + discoveryShare * 0.4, "unfamiliar tracks completed")
        }
        if profile.discoveryTolerance >= 0.62 && skipShare < 0.3 {
            return estimate(.discovery, 0.4 + profile.discoveryTolerance * 0.3, "learned discovery tolerance")
        }
        if genreBreadth < 0.25 && genres.count > 0 {
            return estimate(.genreFocus, 0.45, "a narrow genre spread")
        }
        if albums.count == 1 && total >= 3 {
            return estimate(.albumFocus, 0.6, "one album in sequence")
        }
        if repeatShare >= 0.25 && completionShare >= 0.5 {
            return estimate(.familiar, 0.4 + repeatShare * 0.3, "familiar completed tracks")
        }
        return estimate(.familiar, 0.3, "mixed session behaviour")
    }

    private static func estimate(_ intent: ListeningIntent, _ confidence: Double, _ evidence: String) -> ListeningIntentEstimate {
        ListeningIntentEstimate(intent: intent, confidence: confidence, evidence: evidence)
    }

    /// The objective the intent implies, if any. Used by consumers that
    /// must adapt (a session that turns into discovery).
    public static func objective(for intent: ListeningIntent) -> RecommendationObjective? {
        switch intent {
        case .discovery: return .discovery
        case .nostalgic: return .rediscovery
        case .genreFocus: return .similar
        case .artistFocus, .albumFocus: return .forYou
        case .directed, .playlist: return .dj
        default: return nil
        }
    }
}
