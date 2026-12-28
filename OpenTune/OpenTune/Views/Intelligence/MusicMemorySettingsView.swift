import Charts
import FoundationModels
import OpenTuneCore
import RecommendationKit
import SwiftUI

struct MusicMemorySettingsView: View {
    @ObservedObject private var manager = MusicMemoryManager.shared
    @EnvironmentObject private var library: Library
    @State private var confirmingReset = false
    @State private var confirmingDelete = false
    @State private var derived = Derived()
    @State private var generatingTasteSummary = false
    @State private var tasteSummary: String?
    @State private var tasteSummaryError: String?
    @AppStorage("recommendations.taste.discovery") private var discoveryPreference = 0.5
    @AppStorage("recommendations.taste.variety") private var varietyPreference = 0.5
    @AppStorage("recommendations.taste.minimumConfidence") private var minimumConfidence = 0.0
    @AppStorage("recommendations.taste.avoidRecent") private var avoidRecentlyRecommended = true
    @AppStorage("recommendations.taste.allowExplicit") private var allowExplicit = true
    @State private var personalization: RecommendationKit.DeepPersonalizationEngine.Summary?
    @State private var confirmingPersonalizationReset = false
    @State private var relearningPersonalization = false

    private struct Derived {
        var artists: [(key: String, name: String, affinity: Double)] = []
        var genres: [(key: String, name: String, affinity: Double)] = []
        var completed: [TrackMemory] = []
        var skipped: [TrackMemory] = []
        var repeated: [TrackMemory] = []
        var rated: [TrackMemory] = []
        var playlists: [(id: String, name: String, plays: Int)] = []
    }

    private var memory: MusicMemorySnapshot { manager.snapshot }

    private var enabled: Binding<Bool> {
        Binding(get: { manager.snapshot.isEnabled }, set: { manager.setEnabled($0) })
    }

    var body: some View {
        Form {
            Section {
                Toggle("Music Memory", isOn: enabled)
            } footer: {
                Text("Listenify remembers what you play, finish, skip and like so DJ, Smart Shuffle, Mood Stations, Rediscover and Intelligent Downloads fit your taste. Music Memory stays on this device: Listenify has no account and nothing is synced or uploaded.")
            }

            if !memory.isEnabled {
                Section {
                    Label("Music Memory is off. Nothing new is remembered, and recommendations are not personalized.", systemImage: "pause.circle")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                }
            } else if !manager.isLoaded {
                Section {
                    ProgressView()
                        .accessibilityLabel("Loading Music Memory")
                        .frame(maxWidth: .infinity)
                }
            } else if memory.isEmpty {
                Section {
                    Label("Nothing remembered yet. Play some music and it will appear here.", systemImage: "music.note")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                }
            } else {
                overviewSection
                hourlySection
                artistsSection
                genresSection
                tracksSection(title: "Most Completed", tracks: derived.completed) { track in
                    "Played through \(track.completions) \(track.completions == 1 ? "time" : "times")"
                }
                tracksSection(title: "Most Skipped", tracks: derived.skipped) { track in
                    "Skipped \(track.skips) \(track.skips == 1 ? "time" : "times")"
                }
                tracksSection(title: "Played on Repeat", tracks: derived.repeated) { track in
                    "Replayed within a day and a half \(track.repeats) \(track.repeats == 1 ? "time" : "times")"
                }
                feedbackSection
                playlistsSection
            }

            if manager.isLoaded { myMusicTasteSection }
            if manager.isLoaded { personalizationSection }

            Section {
                Button("Reset Learned Taste", role: .destructive) { confirmingReset = true }
                    .tint(AppTheme.destructive)
                Button("Delete Music Memory", role: .destructive) { confirmingDelete = true }
            } footer: {
                Text("Reset clears Music Memory and RecommendationKit learning while keeping Music Memory on. Delete also turns Music Memory off. Downloads, recent searches, and listening history are preserved.")
            }
        }
        .navigationTitle("Music Memory")
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(manager.$snapshot) { derive(from: $0) }
        .onChange(of: library.playlists.count) { derived.playlists = playlistPlays(in: memory) }
        .confirmationDialog("Reset Learned Taste?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { resetLearnedTaste(disablingMemory: false) }
        } message: {
            Text("This erases Music Memory and RecommendationKit learning. Downloads, recent searches, and listening history are not changed.")
        }
        .confirmationDialog("Delete Music Memory?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete and Turn Off", role: .destructive) { resetLearnedTaste(disablingMemory: true) }
        } message: {
            Text("This erases taste learning and turns Music Memory off. Downloads, recent searches, and listening history are not changed.")
        }
        .confirmationDialog("Reset Recommendation Data?", isPresented: $confirmingPersonalizationReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) {
                Task {
                    await UserMusicRecommendationManager.shared.resetLearning()
                    await refreshPersonalizationSummary()
                }
            }
        } message: {
            Text("This erases everything the recommendation engine has learned about you — taste profile, playlist links and search interest. Downloads, searches and listening history are not changed.")
        }
        .task { await refreshPersonalizationSummary() }
    }

    private var personalizationSection: some View {
        Section {
            if let personalization {
                LabeledContent("Signals observed", value: personalization.observations.formatted())
                LabeledContent("Learned affinities", value: personalization.affinities.formatted())
                LabeledContent("Playlist song links", value: personalization.playlistLinks.formatted())
                if personalization.libraryItemsIngested > 0 {
                    LabeledContent("Library songs analyzed", value: personalization.libraryItemsIngested.formatted())
                }
                if personalization.searchTermsIngested > 0 {
                    LabeledContent("Search terms learned", value: personalization.searchTermsIngested.formatted())
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Loading recommendation data")
            }
            Button {
                guard !relearningPersonalization else { return }
                relearningPersonalization = true
                Task {
                    await UserMusicRecommendationManager.shared.refreshPersonalizationData()
                    await refreshPersonalizationSummary()
                    relearningPersonalization = false
                }
            } label: {
                Label(
                    relearningPersonalization ? "Relearning…" : "Relearn from Library & Playlists",
                    systemImage: "arrow.triangle.2.circlepath"
                )
            }
            .disabled(relearningPersonalization)
            Button("Reset Recommendation Data", role: .destructive) { confirmingPersonalizationReset = true }
                .tint(AppTheme.destructive)
        } header: {
            Text("Recommendation Engine")
        } footer: {
            Text("RecommendationKit learns a private taste profile on this device from your library, playlists, searches and listening. It powers For You, Quick Picks, DJ and automatic queue recommendations.")
        }
    }

    private func refreshPersonalizationSummary() async {
        personalization = await UserMusicRecommendationManager.shared.personalizationSummary()
    }

    private var myMusicTasteSection: some View {
        Section {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                if let tasteSummary {
                    Text(tasteSummary)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.primaryText)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                } else if memory.isEmpty || !memory.isEnabled {
                    Text("Play some music with Music Memory enabled to create a personal summary.")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                }

                if let tasteSummaryError {
                    Text(tasteSummaryError)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }

                Button {
                    Task { await generateTasteSummary() }
                } label: {
                    if generatingTasteSummary {
                        ProgressView("Writing your summary…")
                    } else {
                        Label {
                            Text(tasteSummary == nil ? "Create Five-Paragraph Summary" : "Refresh Summary")
                        } icon: {
                            IntelligenceSymbol(size: 16)
                        }
                    }
                }
                .disabled(generatingTasteSummary || !canGenerateTasteSummary)

                if !foundationModelsAvailable {
                    Text("Apple Intelligence is unavailable on this device.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
            }

            LabeledContent("Discovery", value: discoveryPreference < 0.35 ? "More familiar" : discoveryPreference > 0.65 ? "More exploratory" : "Balanced")
            Slider(value: $discoveryPreference, in: 0...1, step: 0.05)
                .tint(AppTheme.accent)
                .accessibilityLabel("Discovery preference")
            HStack {
                Text("Familiar")
                Spacer()
                Text("New discoveries")
            }
            .font(.caption)
            .foregroundStyle(AppTheme.subtle)

            LabeledContent("Variety", value: varietyPreference < 0.35 ? "More similar" : varietyPreference > 0.65 ? "More varied" : "Balanced")
            Slider(value: $varietyPreference, in: 0...1, step: 0.05)
                .tint(AppTheme.accent)
                .accessibilityLabel("Recommendation variety")
            HStack {
                Text("Similar sounds")
                Spacer()
                Text("Broader mix")
            }
            .font(.caption)
            .foregroundStyle(AppTheme.subtle)

            LabeledContent("Minimum match", value: "\(Int(minimumConfidence * 100))%")
            Slider(value: $minimumConfidence, in: 0...0.8, step: 0.05)
                .tint(AppTheme.accent)
                .accessibilityLabel("Minimum recommendation match")

            Toggle("Avoid recently suggested songs", isOn: $avoidRecentlyRecommended)
            Toggle("Include explicit music", isOn: $allowExplicit)
        } header: {
            Text("My Music Taste")
        } footer: {
            Text("The summary uses your on-device listening memory and Apple’s on-device language model. Discovery, variety, match strength, repeats and explicit content tune RecommendationKit across its recommendation surfaces.")
        }
    }

    private var foundationModelsAvailable: Bool {
        guard #available(iOS 26.0, *) else { return false }
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    private var canGenerateTasteSummary: Bool {
        memory.isEnabled && !memory.isEmpty && foundationModelsAvailable
    }

    private func generateTasteSummary() async {
        guard canGenerateTasteSummary else { return }
        guard #available(iOS 26.0, *) else {
            tasteSummaryError = "Apple Intelligence is unavailable on this device."
            return
        }
        generatingTasteSummary = true
        tasteSummaryError = nil
        defer { generatingTasteSummary = false }

        let artists = memory.rankedArtists(limit: 5).map(\.name).joined(separator: ", ")
        let genres = memory.rankedGenres(limit: 5).map(\.name).joined(separator: ", ")
        let completed = memory.mostCompleted(limit: 3).map { $0.song.title }.joined(separator: ", ")
        let skipped = memory.mostSkipped(limit: 3).map { $0.song.title }.joined(separator: ", ")
        let peakHour = memory.peakHour.map(Self.hourLabel) ?? "not enough data yet"
        let prompt = """
        Write a personal music-taste summary using only the listening snapshot below. Do not infer identity, demographics, or facts that are not present. Explain preferences as observations, not certainty. Produce exactly five concise paragraphs separated by blank lines, with no heading, list, or numbering.

        Listening snapshot:
        Total plays: \(memory.totalPlays)
        Completions: \(memory.totalCompletions)
        Skips: \(memory.totalSkips)
        Top artists: \(artists.isEmpty ? "not enough data" : artists)
        Top genres: \(genres.isEmpty ? "not enough data" : genres)
        Most completed songs: \(completed.isEmpty ? "not enough data" : completed)
        Most skipped songs: \(skipped.isEmpty ? "not enough data" : skipped)
        Most active listening hour: \(peakHour)
        Discovery rate: \(memory.discoveryRate.formatted(.percent.precision(.fractionLength(0))))
        """

        do {
            let session = LanguageModelSession(instructions: "You are a careful music-listening analyst. Keep the writing warm, specific, and grounded in the provided facts.")
            let response = try await session.respond(to: prompt)
            var paragraphs: [String] = []
            var currentLines: [String] = []
            for line in response.content.components(separatedBy: CharacterSet.newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    if !currentLines.isEmpty {
                        paragraphs.append(currentLines.joined(separator: " "))
                        currentLines.removeAll()
                    }
                } else {
                    currentLines.append(trimmed)
                }
            }
            if !currentLines.isEmpty { paragraphs.append(currentLines.joined(separator: " ")) }
            guard paragraphs.count == 5 else {
                tasteSummaryError = "The model didn't return exactly five paragraphs. Try again."
                return
            }
            tasteSummary = paragraphs.joined(separator: "\n\n")
        } catch {
            tasteSummaryError = "Couldn't create the summary. Try again when Apple Intelligence is available."
        }
    }

    private func resetLearnedTaste(disablingMemory: Bool) {
        Task {
            if disablingMemory {
                manager.deleteAll()
            } else {
                manager.reset()
            }
            await UserMusicRecommendationManager.shared.deleteAllLearning()
            discoveryPreference = 0.5
            varietyPreference = 0.5
            minimumConfidence = 0
            avoidRecentlyRecommended = true
            allowExplicit = true
            tasteSummary = nil
            tasteSummaryError = nil
        }
    }

    private var overviewSection: some View {
        Section("Overview") {
            LabeledContent("Songs remembered", value: memory.tracks.count.formatted())
            LabeledContent("Plays", value: memory.totalPlays.formatted())
            LabeledContent("Played through", value: memory.totalCompletions.formatted())
            LabeledContent("Skips", value: memory.totalSkips.formatted())
            if memory.livePlays > 0 {
                LabeledContent("New songs among recent plays", value: memory.discoveryRate.formatted(.percent.precision(.fractionLength(0))))
                LabeledContent("Played shuffled", value: (Double(memory.shuffledPlays) / Double(memory.livePlays)).formatted(.percent.precision(.fractionLength(0))))
            }
            if memory.seededRecords > 0 {
                LabeledContent("Imported from existing history", value: memory.seededRecords.formatted())
            }
            if memory.updatedAt > .distantPast {
                LabeledContent("Last updated", value: memory.updatedAt.formatted(date: .abbreviated, time: .shortened))
            }
        }
    }

    @ViewBuilder
    private var hourlySection: some View {
        if memory.hourlyPlays.contains(where: { $0 > 0 }) {
            Section {
                Chart(Array(memory.hourlyPlays.enumerated()), id: \.offset) { hour, plays in
                    BarMark(x: .value("Hour", hour), y: .value("Plays", plays), width: .ratio(0.7))
                        .foregroundStyle(AppTheme.accent)
                        .cornerRadius(2)
                }
                .chartXAxis {
                    AxisMarks(values: [0, 6, 12, 18]) { value in
                        AxisValueLabel {
                            if let hour = value.as(Int.self) { Text(Self.hourLabel(hour)) }
                        }
                    }
                }
                .chartYAxis(.hidden)
                .frame(height: 110)
                .padding(.vertical, AppSpacing.xxs)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Listening by hour")
                .accessibilityValue(memory.peakHour.map { "Most plays around \(Self.hourLabel($0))" } ?? "")
            } header: {
                Text("Listening by Hour")
            } footer: {
                if let peak = memory.peakHour {
                    Text("You listen most around \(Self.hourLabel(peak)).")
                }
            }
        }
    }

    @ViewBuilder
    private var artistsSection: some View {
        let artists = derived.artists
        if !artists.isEmpty {
            Section("Preferred Artists") {
                ForEach(artists, id: \.key) { artist in
                    AffinityRow(name: artist.name, affinity: artist.affinity) { manager.forgetArtist(artist.key) }
                }
            }
        }
    }

    @ViewBuilder
    private var genresSection: some View {
        let genres = derived.genres
        if !genres.isEmpty {
            Section("Preferred Genres") {
                ForEach(genres, id: \.key) { genre in
                    AffinityRow(name: genre.name, affinity: genre.affinity) { manager.forgetGenre(genre.key) }
                }
            }
        }
    }

    @ViewBuilder
    private func tracksSection(title: LocalizedStringKey, tracks: [TrackMemory], detail: @escaping (TrackMemory) -> String) -> some View {
        if !tracks.isEmpty {
            Section(title) {
                ForEach(tracks, id: \.song.videoId) { track in
                    MemoryTrackRow(song: track.song, detail: detail(track)) { manager.forgetTrack(track.song.videoId) }
                }
            }
        }
    }

    @ViewBuilder
    private var feedbackSection: some View {
        let rated = derived.rated
        if !rated.isEmpty {
            Section("Your Feedback") {
                ForEach(rated, id: \.song.videoId) { track in
                    MemoryTrackRow(song: track.song, detail: track.feedback > 0 ? "More like this" : "Less like this") {
                        manager.setFeedback(0, for: track.song)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var playlistsSection: some View {
        let ranked = derived.playlists
        if !ranked.isEmpty {
            Section("Playlists You Play Most") {
                ForEach(ranked, id: \.id) { entry in
                    LabeledContent(entry.name, value: "\(entry.plays.formatted()) plays")
                }
            }
        }
    }

    private func derive(from memory: MusicMemorySnapshot) {
        derived = Derived(
            artists: memory.rankedArtists(limit: 8),
            genres: memory.rankedGenres(limit: 6),
            completed: memory.mostCompleted(limit: 5),
            skipped: memory.mostSkipped(limit: 5),
            repeated: Array(memory.mostRepeated.prefix(5)),
            rated: Array(memory.tracks.values.filter { $0.feedback != 0 }.sorted { $0.song.title < $1.song.title }.prefix(20)),
            playlists: playlistPlays(in: memory)
        )
    }

    private func playlistPlays(in memory: MusicMemorySnapshot) -> [(id: String, name: String, plays: Int)] {
        let tracks = memory.tracks
        return library.playlists
            .map { playlist in
                (id: playlist.id, name: playlist.name, plays: playlist.songs.reduce(0) { $0 + (tracks[$1.videoId]?.plays ?? 0) })
            }
            .filter { $0.plays > 0 }
            .sorted { $0.plays > $1.plays }
            .prefix(3)
            .map { $0 }
    }

    private static func hourLabel(_ hour: Int) -> String {
        var components = DateComponents()
        components.hour = hour
        guard let date = Calendar.current.date(from: components) else { return "\(hour)" }
        return date.formatted(.dateTime.hour())
    }
}

private struct AffinityRow: View {
    let name: String
    let affinity: Double
    var onForget: () -> Void

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            Text(name)
                .foregroundStyle(AppTheme.primaryText)
                .lineLimit(1)
            Spacer(minLength: AppSpacing.sm)
            ProgressView(value: min(1, max(0, affinity)))
                .frame(width: 72)
                .tint(AppTheme.accent)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(affinity.formatted(.percent.precision(.fractionLength(0))))
        .swipeActions(edge: .trailing) {
            Button("Forget", role: .destructive, action: onForget)
        }
        .contextMenu {
            Button("Forget", systemImage: "trash", role: .destructive, action: onForget)
        }
    }
}

private struct MemoryTrackRow: View {
    let song: Song
    let detail: String
    var onForget: () -> Void

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            Artwork(url: song.thumbnailUrl)
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                Text("\(song.artist) • \(detail)")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
        .swipeActions(edge: .trailing) {
            Button("Forget", role: .destructive, action: onForget)
        }
        .contextMenu {
            Button {
                SongActionCoordinator.shared.presentAddToPlaylist(song)
            } label: {
                Label("Add to Playlist", systemImage: "text.badge.plus")
            }
            .tint(AppTheme.accent)
            Button("Forget", systemImage: "trash", role: .destructive, action: onForget)
        }
    }
}
