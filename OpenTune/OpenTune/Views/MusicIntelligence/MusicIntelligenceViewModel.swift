import Foundation
import OpenTuneCore

/// Drives the unified "Ask for Music" experience: prompt understanding,
/// generation, conversational refinement, session track edits and feedback —
/// all through the MusicIntelligenceEngine.
@MainActor
final class MusicIntelligenceViewModel: ObservableObject {
    @Published var query = ""
    @Published var selectedPresetID: String?
    @Published var result: MIEGenerationResult?
    @Published var isGenerating = false
    @Published var stage: MIEStage?
    @Published var errorMessage: String?
    @Published var savedBanner: String?
    @Published var recentSessions: [MIEGenerationSession] = []
    @Published var canUndo = false
    @Published var showTunePanel = false

    // Tune filters — folded into the prompt and generation options.
    @Published var genres: [String] = []
    @Published var moods: [String] = []
    @Published var languages: [String] = []
    @Published var eras: [String] = []
    @Published var activity: String?
    @Published var scope: PlaylistGenerationRequest.Scope = .newMusic
    @Published var length: PlaylistGenerationRequest.Length = .automatic
    @Published var allowExplicit = true

    private(set) var store: LibraryStore?
    private var session: MIEGenerationSession?
    private var sessionID: String?
    private var generationID = 0
    private var kitSongs: [Song] = []

    var activeFilterCount: Int {
        genres.count + moods.count + languages.count + eras.count + (activity == nil ? 0 : 1)
            + (scope == .newMusic ? 0 : 1) + (length == .automatic ? 0 : 1) + (allowExplicit ? 0 : 1)
    }

    var hasContent: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || activeFilterCount > 0
            || result != nil
    }

    func configure(store: LibraryStore) {
        guard self.store == nil else { return }
        self.store = store
        refreshRecents()
    }

    // MARK: - Generation

    /// Routes the text through the engine. With an active session, recognised
    /// follow-ups refine it; anything else starts a fresh generation.
    func submit(prompt override: String? = nil) async {
        let presetPrompt = selectedPresetID.flatMap { id in
            Self.presets.first(where: { $0.id == id })?.detailedPrompt
        }
        let raw = override ?? presetPrompt ?? query
        let prompt = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty || activeFilterCount > 0, !isGenerating, let store else { return }
        generationID += 1
        let id = generationID
        isGenerating = true
        stage = nil
        errorMessage = nil
        savedBanner = nil
        defer {
            if id == generationID { isGenerating = false; stage = nil }
        }

        let service = MusicIntelligenceService(store: store)
        let progress: @Sendable (MIEStage) -> Void = { [weak self] stage in
            Task { @MainActor [weak self] in self?.stage = stage }
        }
        do {
            var refined = false
            if let sessionID,
               let existing = await service.session(id: sessionID),
               MIERefinementParser.parse(prompt, session: existing) != .unknown {
                refined = true
                kitSongs = []
                let updated = try await service.refine(sessionID: sessionID, command: prompt, progress: progress)
                await adopt(updated, store: store)
            } else {
                var generated = try await service.generate(
                    composedPrompt(fallback: prompt),
                    options: generationOptions(),
                    progress: progress
                )
                generated = await supplementingKitRecommendations(generated)
                await adopt(generated, store: store)
            }
            guard id == generationID else { return }
            if !refined {
                query = prompt
                selectedPresetID = nil
            } else {
                query = ""
            }
            Haptics.notification(result?.songs.isEmpty == false ? .success : .warning)
        } catch is CancellationError {
            // Superseded or dismissed.
        } catch {
            guard id == generationID else { return }
            errorMessage = error.localizedDescription
        }
    }

    func applyRefineChip(_ command: String) async {
        await submit(prompt: command)
    }

    /// Blends in RecommendationKit suggestions for unconstrained requests —
    /// the same discovery signal the old Ask for Music used. Skipped whenever
    /// the prompt carries artist/exclusion constraints the kit can't verify.
    private func supplementingKitRecommendations(_ generated: MIEGenerationResult) async -> MIEGenerationResult {
        kitSongs = []
        guard generated.intent.artistRequirements.isEmpty,
              generated.intent.excludedArtistNames.isEmpty else { return generated }
        let existing = Set(generated.songs.map(\.videoId))
        let kit = await UserMusicRecommendationManager.shared.askForMusicRecommendations(
            seed: generated.songs.first,
            excluding: existing,
            limit: 12
        )
        guard !kit.isEmpty else { return generated }
        var songs = generated.songs
        var seen = existing
        var added: [Song] = []
        for recommendation in kit where seen.insert(recommendation.song.videoId).inserted {
            songs.append(recommendation.song)
            added.append(recommendation.song)
        }
        guard !added.isEmpty else { return generated }
        kitSongs = added
        var copy = generated
        copy.songs = songs
        return copy
    }

    /// Records kit feedback when generated songs are saved.
    func recordKitSelections(_ songs: [Song]) {
        let selected = songs.filter { song in kitSongs.contains { $0.videoId == song.videoId } }
        guard !selected.isEmpty else { return }
        Task {
            for song in selected {
                await UserMusicRecommendationManager.shared.recordOutcome(for: song, outcome: .selected)
            }
        }
    }

    private func adopt(_ generated: MIEGenerationResult, store: LibraryStore) async {
        result = generated
        sessionID = generated.sessionID
        session = await MIESessionStore.shared.session(id: generated.sessionID)
        canUndo = await session?.canUndo ?? false
        refreshRecents()
    }

    // MARK: - Session edits

    func undo() async {
        guard let session else { return }
        _ = await session.undo()
        await refreshFromSession()
        Haptics.selection()
    }

    func toggleLock(_ song: Song) async {
        guard let session else { return }
        let locked = await session.lockedTracks.contains { $0.song.videoId == song.videoId }
        await session.lockTrack(videoId: song.videoId, locked: !locked)
        await refreshFromSession()
        Haptics.selection()
    }

    func isLocked(_ song: Song) async -> Bool {
        guard let session else { return false }
        return await session.lockedTracks.contains { $0.song.videoId == song.videoId }
    }

    func remove(_ song: Song) async {
        if kitSongs.contains(where: { $0.videoId == song.videoId }) {
            kitSongs.removeAll { $0.videoId == song.videoId }
            Task { await UserMusicRecommendationManager.shared.recordOutcome(for: song, outcome: .rejected) }
        }
        guard let session else { return }
        await session.removeTrack(videoId: song.videoId)
        await refreshFromSession()
        Haptics.selection()
    }

    func replace(_ song: Song) async {
        guard let session, let store, !isGenerating else { return }
        let excluded = Set(result?.songs.map(\.videoId) ?? [])
        let replacement = await PlaylistGenerator.replacement(
            for: song, excluding: excluded, in: store, libraryOnly: scope == .library
        )
        guard let replacement else {
            errorMessage = String(localized: "Couldn't find a replacement for “\(song.title)”. Try again.")
            return
        }
        _ = await session.replaceTrack(videoId: song.videoId, with: replacement)
        await refreshFromSession()
        Haptics.selection()
    }

    func recordFeedback(_ kind: MIEFeedbackManager.Kind, for song: Song) async {
        await MIEFeedbackManager.record(kind, for: song, in: session)
        Haptics.selection()
    }

    private func refreshFromSession() async {
        guard let session else { return }
        var refreshed = await session.result()
        // Kit-supplemented tracks live outside the session; re-append them.
        if !kitSongs.isEmpty {
            var seen = Set(refreshed.songs.map(\.videoId))
            let extra = kitSongs.filter { seen.insert($0.videoId).inserted }
            if !extra.isEmpty {
                refreshed.songs.append(contentsOf: extra)
            }
        }
        result = refreshed
        canUndo = await session.canUndo
    }

    // MARK: - History

    func refreshRecents() {
        Task { [weak self] in
            let sessions = await MIESessionStore.shared.all()
            var stamped: [(session: MIEGenerationSession, updatedAt: Date)] = []
            for session in sessions {
                stamped.append((session, await session.updatedAt))
            }
            stamped.sort { $0.updatedAt > $1.updatedAt }
            await MainActor.run {
                self?.recentSessions = stamped.prefix(8).map(\.session)
            }
        }
    }

    func loadSession(_ target: MIEGenerationSession) async {
        let loaded = await target.result()
        result = loaded
        session = target
        sessionID = await target.id
        kitSongs = []
        canUndo = await target.canUndo
        query = ""
        selectedPresetID = nil
        Haptics.selection()
    }

    // MARK: - Prompt composition

    func composedPrompt(fallback: String) -> String {
        var parts = [fallback]
        parts += genres + moods + languages + eras
        if let activity { parts.append(activity) }
        return parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    func generationOptions() -> MIEGenerateOptions {
        let mieScope: MIEMusicScope
        switch scope {
        case .newMusic: mieScope = .catalogOnly
        case .library: mieScope = .libraryOnly
        case .both: mieScope = .catalogAndLibrary
        }
        return MIEGenerateOptions(scope: mieScope, length: length, allowExplicit: allowExplicit)
    }

    // MARK: - Presets & options

    struct PromptPreset: Identifiable, Hashable {
        let id: String
        let title: String
        let icon: String
        let detailedPrompt: String
    }

    static let presets: [PromptPreset] = [
        .init(id: "late-night-drive", title: "Late Night Drive", icon: "moon.stars.fill",
              detailedPrompt: "Moody, atmospheric late-night synthwave, dark R&B, and nocturnal indie electronic with warm analog basslines, lush reverb, mid-tempo 95-110 BPM groove, and introspective vocals for a midnight highway drive"),
        .init(id: "deep-focus", title: "Deep Focus", icon: "brain.head.profile",
              detailedPrompt: "Minimalist instrumental ambient, neo-classical piano, warm lo-fi downtempo beats, and subtle modular textures with steady 70-90 BPM pacing, zero jarring vocals, and spacious acoustics for deep concentration"),
        .init(id: "golden-hour", title: "Golden Hour", icon: "sun.horizon.fill",
              detailedPrompt: "Warm, sun-drenched indie pop, soulful funk, and breezy yacht-rock grooves with crisp acoustic guitars, Rhodes electric piano, uplifting 100-115 BPM rhythm, and nostalgic late-afternoon summer energy"),
        .init(id: "workout-surge", title: "Workout Surge", icon: "flame.fill",
              detailedPrompt: "High-octane hip-hop, driving electronic dance, and punchy alt-rock anthems with heavy sub-bass, crisp percussion, relentless 125-145 BPM tempo, and adrenaline-fueled momentum"),
        .init(id: "rainy-acoustic", title: "Rainy Day Acoustic", icon: "cloud.rain.fill",
              detailedPrompt: "Intimate acoustic folk, tender singer-songwriter ballads, and stripped-back chamber indie with fingerpicked guitar, soft cello, hushed vocals, and reflective, cozy melancholic warmth"),
        .init(id: "sunday-morning", title: "Sunday Morning", icon: "cup.and.saucer.fill",
              detailedPrompt: "Easygoing neo-soul, classic Motown warmth, mellow jazz-hop, and laid-back acoustic grooves with velvety horns, gentle shuffle drums, and relaxed weekend-morning optimism"),
        .init(id: "indie-discovery", title: "Indie Discovery", icon: "sparkles",
              detailedPrompt: "Fresh, eclectic alternative indie, dream pop, and bedroom electronic cuts with shimmering chorus guitars, creative synth hooks, and understated, forward-looking production"),
        .init(id: "after-hours-jazz", title: "After Hours Jazz", icon: "music.quarternote.3",
              detailedPrompt: "Smoky late-night jazz, cool hard bop, and modern nu-jazz with upright bass, brushed snare, expressive saxophone, and warm Rhodes chords for an intimate lounge atmosphere"),
        .init(id: "new-for-me", title: "New For Me", icon: "wand.and.stars",
              detailedPrompt: "Fresh discovery tracks tailored to my taste profile, blending unfamiliar artists with familiar sonic textures, modern production, and standout melodies I haven't played yet"),
        .init(id: "forgotten-favorites", title: "Forgotten Favorites", icon: "clock.arrow.trianglehead.counterclockwise.rotate.90",
              detailedPrompt: "Deep cuts and beloved tracks from my listening history that I haven't played recently, bringing back nostalgic favorites and overlooked gems"),
    ]

    static let refineChips = [
        "Make it longer",
        "Fewer popular songs",
        "Calmer beginning",
        "More like the first one",
        "Only songs we haven't heard",
        "Add older music",
        "Undo",
    ]

    static let genreOptions = [
        "Pop", "Hip-Hop", "R&B", "Rock", "Indie", "Alternative", "Electronic", "Dance", "House", "Latin", "Reggaeton",
        "K-Pop", "Country", "Jazz", "Classical", "Metal", "Punk", "Folk", "Soul", "Funk", "Afrobeats", "Lo-fi",
        "Blues", "Reggae", "Soundtrack",
    ]
    static let moodOptions = [
        "Chill", "Happy", "Sad", "Energetic", "Romantic", "Dreamy", "Dark", "Uplifting", "Nostalgic", "Peaceful", "Intense",
    ]
    static let languageOptions = [
        "English", "Spanish", "Portuguese", "French", "German", "Italian", "Korean", "Japanese", "Mandarin",
        "Hindi", "Arabic", "Turkish", "Russian", "Instrumental",
    ]
    static let eraOptions = ["1960s", "1970s", "1980s", "1990s", "2000s", "2010s", "2020s"]
    static let activityOptions = [
        "Workout", "Running", "Focus", "Study", "Party", "Driving", "Commute", "Cooking", "Gaming", "Sleep",
    ]

    static func scopeName(_ scope: PlaylistGenerationRequest.Scope) -> String {
        switch scope {
        case .newMusic: return String(localized: "New Music")
        case .library: return String(localized: "My Library")
        case .both: return String(localized: "Both")
        }
    }

    static func lengthName(_ length: PlaylistGenerationRequest.Length) -> String {
        switch length {
        case .automatic: return String(localized: "Automatic")
        case .short: return String(localized: "About 15 songs")
        case .medium: return String(localized: "About 30 songs")
        case .long: return String(localized: "About 50 songs")
        case .extended: return String(localized: "About 100 songs")
        }
    }
}
