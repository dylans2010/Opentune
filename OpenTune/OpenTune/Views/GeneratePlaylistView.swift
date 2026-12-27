import OpenTuneCore
import PhotosUI
import SwiftUI

@MainActor
private final class GenerationProgressReporter: ObservableObject, @unchecked Sendable {
    @Published var value: Double = 0
    @Published var stage: String = ""

    nonisolated func report(_ value: Double) {
        Task { @MainActor in
            self.value = value
            self.stage = Self.stageLabel(for: value)
        }
    }

    nonisolated func reset() {
        Task { @MainActor in
            self.value = 0
            self.stage = ""
        }
    }

    private static func stageLabel(for value: Double) -> String {
        switch value {
        case ..<0.25: return String(localized: "Planning the playlist…")
        case ..<0.4: return String(localized: "Searching your library…")
        case ..<0.75: return String(localized: "Searching the catalogue…")
        case ..<0.9: return String(localized: "Personalising the picks…")
        case ..<1: return String(localized: "Finishing up…")
        default: return ""
        }
    }

    nonisolated func report(stage: MIEStage) {
        Task { @MainActor in
            self.value = stage.progress
            self.stage = stage.title
        }
    }
}

struct GeneratePlaylistView: View {
    @EnvironmentObject private var library: Library
    @PlayerHandle private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openRoute) private var openRoute
    @StateObject private var previews = PreviewCoordinator()
    @StateObject private var progressReporter = GenerationProgressReporter()
    @StateObject private var dictation = PromptDictationController()
    @FocusState private var promptFocused: Bool
    @State private var submittedPrompt = ""
    @State private var revealTransition = false
    @State private var revealTask: Task<Void, Never>?
    @State private var immersiveSeedPool: [Song] = []

    var onUse: ((GeneratedPlaylist) -> Void)?

    @State private var prompt = ""
    @State private var genres: [String] = []
    @State private var moods: [String] = []
    @State private var languages: [String] = []
    @State private var eras: [String] = []
    @State private var activity: String?
    @State private var scope: PlaylistGenerationRequest.Scope = .newMusic
    @State private var length: PlaylistGenerationRequest.Length = .automatic
    @State private var trackLength: PlaylistGenerationRequest.TrackLength = .any
    @State private var allowExplicit = true

    @State private var generating = false
    @State private var previewSongs: [Song] = []
    @State private var generationTask: Task<Void, Never>?
    @State private var generationID = 0
    @State private var result: GeneratedPlaylist?
    @State private var manualSongs: [Song] = []
    @State private var title = ""
    @State private var errorMessage: String?

    @State private var customArtworkData: Data?
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var showAddSongsSheet = false
    @State private var replacingIds: Set<String> = []
    @State private var replaceError: String?

    // MusicIntelligenceEngine session state — powers refinements, locks,
    // undo and feedback on top of the generated result.
    @State private var mieSession: MIEGenerationSession?
    @State private var mieSessionID: String?
    @State private var mieIntent: MIEGenerationIntent?
    @State private var canUndo = false
    @State private var lockedIds: Set<String> = []
    @State private var kitSongs: [Song] = []
    @State private var showAddToPlaylist = false
    @State private var recentSessions: [MIEGenerationSession] = []

    init(onUse: ((GeneratedPlaylist) -> Void)? = nil) {
        self.onUse = onUse
    }

    private static let genreOptions = [
        "Pop", "Hip-Hop", "R&B", "Rock", "Indie", "Alternative", "Electronic", "Dance", "House", "Latin", "Reggaeton",
        "K-Pop", "Country", "Jazz", "Classical", "Metal", "Punk", "Folk", "Soul", "Funk", "Afrobeats", "Lo-fi",
        "Blues", "Reggae", "Soundtrack",
    ]
    private static let moodOptions = [
        "Chill", "Happy", "Sad", "Energetic", "Romantic", "Dreamy", "Dark", "Uplifting", "Nostalgic", "Peaceful", "Intense",
    ]
    private static let languageOptions = [
        "English", "Spanish", "Portuguese", "French", "German", "Italian", "Korean", "Japanese", "Mandarin",
        "Hindi", "Arabic", "Turkish", "Russian", "Instrumental",
    ]
    private static let eraOptions = ["1960s", "1970s", "1980s", "1990s", "2000s", "2010s", "2020s"]
    private static let activityOptions = [
        "Workout", "Running", "Focus", "Study", "Party", "Driving", "Commute", "Cooking", "Gaming", "Sleep",
    ]
    private static let playlistIdeas = [
        "Songs from the '90s everyone knows",
        "Weekend family getaway",
        "High-energy songs for a run",
        "Rainy Sunday morning, soft vocals, a little jazz",
        "Road trip sing-alongs",
        "Late-night wind down",
    ]
    private static let refineChips = [
        "Make it longer",
        "Fewer popular songs",
        "Calmer beginning",
        "More like the first one",
        "Only songs we haven't heard",
        "Add older music",
        "Undo",
    ]
    private static let feedbackKinds: [MIEFeedbackManager.Kind] = [
        .wrongArtist, .wrongGenre, .wrongMood, .wrongLanguage, .wrongFeaturedArtist,
        .doesNotMatchPrompt, .alreadyHeard, .notInterested,
    ]

    private var request: PlaylistGenerationRequest {
        PlaylistGenerationRequest(
            prompt: prompt, genres: genres, moods: moods, languages: languages, eras: eras, activity: activity,
            scope: scope, length: length, trackLength: trackLength, allowExplicit: allowExplicit
        )
    }

    private var mieScope: MIEMusicScope {
        switch scope {
        case .newMusic: return .catalogOnly
        case .library: return .libraryOnly
        case .both: return .catalogAndLibrary
        }
    }

    /// The structured filters are folded into the natural-language prompt so the
    /// MusicIntelligenceEngine sees one unified request.
    private var composedPrompt: String {
        var parts = [prompt]
        parts += genres
        parts += moods
        parts += languages
        parts += eras
        if let activity { parts.append(activity) }
        return parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    private var activeFilterCount: Int {
        genres.count + moods.count + languages.count + eras.count + (activity == nil ? 0 : 1)
            + (scope == .newMusic ? 0 : 1) + (length == .automatic ? 0 : 1) + (trackLength == .any ? 0 : 1) + (allowExplicit ? 0 : 1)
    }

    private var combinedSongs: [Song] {
        var seen = Set<String>()
        var all: [Song] = []
        for song in manualSongs where seen.insert(song.videoId).inserted {
            all.append(song)
        }
        if let result {
            for song in result.songs where seen.insert(song.videoId).inserted {
                all.append(song)
            }
        }
        return all
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            PlaygroundBackdrop()
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                    .padding(.horizontal, AppSpacing.md)
                    .padding(.top, AppSpacing.sm)
                    .padding(.bottom, AppSpacing.xs)

                ScrollView {
                    VStack(alignment: .leading, spacing: AppSpacing.md) {
                        titleField
                        addSongsRow

                        if !combinedSongs.isEmpty || result != nil {
                            resultsSection
                                .padding(.top, AppSpacing.xs)
                        } else {
                            emptyStateCopy
                                .padding(.top, 72)
                        }
                    }
                    .padding(.horizontal, AppSpacing.md)
                    .padding(.top, AppSpacing.sm)
                    .padding(.bottom, result == nil ? 360 : 40)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }

            if result == nil && !generating && !revealTransition {
                bottomGlassPanel
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if generating || revealTransition {
                MIEImmersiveGenerationView(
                    prompt: submittedPrompt.isEmpty ? composedPrompt : submittedPrompt,
                    stage: progressReporter.stage,
                    progress: progressReporter.value,
                    seedSongs: immersiveSeedPool,
                    previewSongs: previewSongs,
                    resultSongs: revealTransition ? (result?.songs ?? []) : [],
                    isRevealing: revealTransition,
                    sessionKey: generationID,
                    onCancel: { cancelGeneration() },
                    onDebugSimulateFailure: {
                        #if DEBUG
                        cancelGeneration()
                        errorMessage = "Simulated generation failure (debug)"
                        MIERendererDiagnostics.shared.generationLifecycle = "failed"
                        #endif
                    }
                )
                .transition(.opacity)
                .zIndex(2)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: revealTransition)
        .preferredColorScheme(.dark)
        .alert("Something Went Wrong", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                do {
                    if let data = try await item.loadTransferable(type: Data.self) {
                        setArtwork(data)
                    }
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
        .onChange(of: promptFocused) { _, focused in
            if focused {
                MIEKeyboardGlowController.shared.start()
            } else {
                MIEKeyboardGlowController.shared.stop()
            }
        }
        .sheet(isPresented: $showAddSongsSheet) {
            AddSongsSheet(selected: $manualSongs)
        }
        .sheet(isPresented: $showAddToPlaylist) {
            GeneratePlaylistAddToSheet(songs: combinedSongs)
        }
        .task { await prepareArtworkInfrastructure() }
        .onAppear { refreshRecents() }
        .onDisappear {
            MIEKeyboardGlowController.shared.stop()
            dictation.stop()
            generationTask?.cancel()
            revealTask?.cancel()
        }
    }

    private func prepareArtworkInfrastructure() async {
        let all = MIEArtworkDiscoveryService.discoverableSongs(library: library)
        if immersiveSeedPool.isEmpty {
            immersiveSeedPool = Array(all.prefix(240))
        }
        if !all.isEmpty {
            await MIEArtworkCacheManager.shared.register(songs: all)
        }
    }

    private var topBar: some View {
        LiquidGlassContainer(spacing: AppSpacing.sm) {
            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .liquidGlass(in: Circle(), interactive: true)
                .overlay(
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.32), Color.white.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.75
                        )
                        .allowsHitTesting(false)
                )
                .accessibilityLabel("Close")

                Spacer()

                if !combinedSongs.isEmpty {
                    Button {
                        saveCurrentPlaylist()
                    } label: {
                        Text(onUse == nil ? "Save" : "Use")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 40)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .liquidGlass(in: Capsule(), tint: AppTheme.accent, interactive: true)
                    .accessibilityIdentifier("generate-playlist-save")
                }

                optionsMenu
            }
        }
    }

    private var optionsMenu: some View {
        Menu {
            Menu {
                multiPicker("Genre", systemImage: "guitars", options: Self.genreOptions, selection: $genres)
                multiPicker("Mood", systemImage: "face.smiling", options: Self.moodOptions, selection: $moods)
                multiPicker("Language", systemImage: "globe", options: Self.languageOptions, selection: $languages)
                multiPicker("Era", systemImage: "calendar", options: Self.eraOptions, selection: $eras)

                Picker("Activity", selection: $activity) {
                    Text("Any").tag(String?.none)
                    ForEach(Self.activityOptions, id: \.self) { option in
                        Text(LocalizedStringKey(option)).tag(String?.some(option))
                    }
                }
                Picker("Songs From", selection: $scope) {
                    ForEach(PlaylistGenerationRequest.Scope.allCases, id: \.self) { option in
                        Text(scopeName(option)).tag(option)
                    }
                }
                Picker("Playlist Length", selection: $length) {
                    ForEach(PlaylistGenerationRequest.Length.allCases, id: \.self) { option in
                        Text(lengthName(option)).tag(option)
                    }
                }
                Picker("Song Length", selection: $trackLength) {
                    ForEach(PlaylistGenerationRequest.TrackLength.allCases, id: \.self) { option in
                        Text(trackLengthName(option)).tag(option)
                    }
                }
                Toggle("Allow Explicit Songs", isOn: $allowExplicit)
            } label: {
                Label(
                    activeFilterCount > 0 ? "Filters (\(activeFilterCount))" : "Filters",
                    systemImage: "slider.horizontal.3"
                )
            }

            Button {
                showAddSongsSheet = true
            } label: {
                Label("Add Songs", systemImage: "plus.circle")
            }

            Button {
                showPhotoPicker = true
            } label: {
                Label("Choose Cover Photo", systemImage: "photo.on.rectangle")
            }

            if customArtworkData != nil {
                Button(role: .destructive) {
                    customArtworkData = nil
                } label: {
                    Label("Use Automatic Cover", systemImage: "square.grid.2x2")
                }
            }

            if activeFilterCount > 0 || !prompt.isEmpty || result != nil || !manualSongs.isEmpty {
                Divider()
                Button(role: .destructive) {
                    reset()
                } label: {
                    Label("Reset", systemImage: "arrow.counterclockwise")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .contentShape(Circle())
                .liquidGlass(in: Circle(), interactive: true)
                .overlay(
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.32), Color.white.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.75
                        )
                        .allowsHitTesting(false)
                )
        }
        .menuActionDismissBehavior(.disabled)
        .accessibilityLabel("Options")
    }

    private var titleField: some View {
        TextField("Playlist Title", text: $title)
            .font(.largeTitle.weight(.bold))
            .foregroundStyle(.white)
            .tint(AppTheme.accent)
            .submitLabel(.done)
    }

    private var addSongsRow: some View {
        Button {
            Haptics.selection()
            showAddSongsSheet = true
        } label: {
            HStack(spacing: AppSpacing.sm) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.12))
                        .frame(width: 46, height: 46)
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "music.note")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(4)
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white, Color.black.opacity(0.8))
                            .offset(x: 4, y: -3)
                    }
                }

                Text("Add Songs")
                    .font(.body.weight(.medium))
                    .foregroundStyle(.white)

                if !manualSongs.isEmpty {
                    Text("\(manualSongs.count)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.14), in: Capsule())
                }

                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var emptyStateCopy: some View {
        Text("Start with an idea, use the prompts, or add songs and a title.")
            .font(.callout)
            .foregroundStyle(Color.white.opacity(0.65))
            .multilineTextAlignment(.center)
            .frame(maxWidth: 300)
            .frame(maxWidth: .infinity)
    }

    private var resultsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let result, result.songs.isEmpty, manualSongs.isEmpty {
                Label(result.note ?? String(localized: "No songs were found."), systemImage: "exclamationmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.75))
                    .padding(AppSpacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
            } else {
                resultHero

                HStack(spacing: 10) {
                    Button {
                        Haptics.impact(.light)
                        player.play(combinedSongs, source: .named(String(localized: "Generated Playlist"), icon: "sparkles"))
                    } label: {
                        Label("Play", systemImage: "play.fill")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .foregroundStyle(.white)
                            .background(
                                LinearGradient(
                                    colors: [AppTheme.accent, AppTheme.accent.opacity(0.72)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: Capsule()
                            )
                            .shadow(color: AppTheme.accent.opacity(0.45), radius: 14, y: 5)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("generate-playlist-play")

                    if result != nil {
                        Button {
                            generate()
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 48, height: 48)
                                .background(Color.white.opacity(0.10), in: Circle())
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                        .disabled(generating)
                        .accessibilityLabel("Regenerate")
                        .accessibilityIdentifier("generate-playlist-regenerate")
                    }

                    if result != nil {
                        Menu {
                            Button {
                                player.addToQueue(combinedSongs)
                                Haptics.selection()
                            } label: {
                                Label("Queue All", systemImage: "text.badge.plus")
                            }
                            Button {
                                showAddToPlaylist = true
                            } label: {
                                Label("Add to Playlist", systemImage: "music.note.list")
                            }
                            if canUndo {
                                Button {
                                    undoLastChange()
                                } label: {
                                    Label("Undo", systemImage: "arrow.uturn.backward")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.title3)
                                .foregroundStyle(Color.white.opacity(0.85))
                                .frame(width: 48, height: 48)
                                .background(Color.white.opacity(0.10), in: Circle())
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
                        }
                        .accessibilityLabel("Playlist actions")
                    }
                }

                if let note = result?.note {
                    Label(note, systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.7))
                }
                if let replaceError {
                    Label(replaceError, systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.7))
                }

                if result != nil {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Self.refineChips, id: \.self) { chip in
                                Button {
                                    Haptics.selection()
                                    if chip == "Undo" {
                                        undoLastChange()
                                    } else {
                                        prompt = chip
                                        generate()
                                    }
                                } label: {
                                    Text(chip)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.white.opacity(0.88))
                                        .padding(.horizontal, 13)
                                        .padding(.vertical, 8)
                                        .background(.ultraThinMaterial, in: Capsule())
                                        .background(Color.white.opacity(0.06), in: Capsule())
                                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6))
                                }
                                .buttonStyle(.plain)
                                .disabled(generating)
                            }
                        }
                    }
                    .scrollClipDisabled()
                }

                HStack {
                    Text("Songs")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("\(combinedSongs.count)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.7))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.10), in: Capsule())
                    Spacer()
                    if !manualSongs.isEmpty {
                        Text("\(manualSongs.count) added")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.white.opacity(0.55))
                    }
                }
                .padding(.horizontal, 4)
                .padding(.top, 2)

                LazyVStack(spacing: 0) {
                    ForEach(combinedSongs.indexed) { entry in
                        songRow(entry.song)
                        if entry.index < combinedSongs.count - 1 {
                            Rectangle()
                                .fill(Color.white.opacity(0.07))
                                .frame(height: 0.5)
                                .padding(.leading, 76)
                        }
                    }
                }
                .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75)
                        .allowsHitTesting(false)
                )
            }
        }
    }

    private var resultHero: some View {
        HStack(alignment: .center, spacing: 14) {
            Button {
                showPhotoPicker = true
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    coverPreview
                        .frame(width: 96, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                        )
                        .shadow(color: .black.opacity(0.42), radius: 16, y: 8)
                    Image(systemName: "camera.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5))
                        .offset(x: 5, y: 5)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Change cover art")

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    statChip(countText(combinedSongs), systemImage: "music.note.list")
                    if combinedSongs.contains(where: { $0.isExplicit == true }) {
                        statChip("Explicit", systemImage: "e.circle")
                    }
                }
                if let summary = result?.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.callout)
                        .foregroundStyle(Color.white.opacity(0.78))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if result?.usedFoundationModels == true {
                    AppleIntelligenceLabel("Apple Intelligence")
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func statChip(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.caption.weight(.medium))
            .foregroundStyle(Color.white.opacity(0.75))
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.10), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
    }

    @ViewBuilder
    private var coverPreview: some View {
        if let customArtworkData, let image = UIImage(data: customArtworkData) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            MixCover(songs: combinedSongs, corner: AppRadius.lg)
        }
    }

    private func songRow(_ song: Song) -> some View {
        let isGenerated = result?.songs.contains(where: { $0.videoId == song.videoId }) == true
        return HStack(spacing: 12) {
            Artwork(url: song.thumbnailUrl)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                SubtitleLine(text: song.artist, explicit: song.isExplicit == true)
                    .font(.caption)
            }
            if lockedIds.contains(song.videoId) {
                Image(systemName: "lock.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .accessibilityLabel("Locked track")
            }
            Spacer(minLength: 0)
            if replacingIds.contains(song.videoId) {
                ProgressView().controlSize(.small)
            } else {
                PreviewButton(song: song, previews: previews)
                Menu {
                    if isGenerated {
                        Button {
                            Haptics.selection()
                            replace(song)
                        } label: {
                            Label("Replace with Similar", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                    Button {
                        player.playNext(song)
                    } label: {
                        Label("Play Next", systemImage: "text.insert")
                    }
                    Button {
                        player.addToQueue(song)
                    } label: {
                        Label("Add to Queue", systemImage: "text.badge.plus")
                    }
                    Divider()
                    Button {
                        toggleLock(song)
                    } label: {
                        Label(
                            lockedIds.contains(song.videoId) ? "Unlock Track" : "Lock Track",
                            systemImage: lockedIds.contains(song.videoId) ? "lock.open" : "lock"
                        )
                    }
                    Menu("Report") {
                        ForEach(Self.feedbackKinds, id: \.self) { kind in
                            Button(Self.feedbackTitle(kind)) { recordTrackFeedback(kind, for: song) }
                        }
                    }
                    Divider()
                    Button(role: .destructive) {
                        Haptics.selection()
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { remove(song) }
                    } label: {
                        Label("Remove", systemImage: "minus.circle")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .frame(width: 32, height: 40)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Actions for \(song.title)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var bottomGlassPanel: some View {
        let panelShape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        let ideasShape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let tileShape = RoundedRectangle(cornerRadius: 11, style: .continuous)

        return VStack(alignment: .leading, spacing: AppSpacing.sm) {
            Capsule()
                .fill(Color.white.opacity(0.42))
                .frame(width: 38, height: 4.5)
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5)
                )
                .frame(maxWidth: .infinity)
                .padding(.top, 10)

            promptInputPill

            if result == nil && !generating && !recentSessions.isEmpty {
                recentSessionsRow
            }

            HStack(spacing: 6) {
                Text("BETA")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.black.opacity(0.85))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .liquidGlass(in: Capsule(), tint: Color.white.opacity(0.55))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5)
                            .allowsHitTesting(false)
                    )

                Text("Playlist Playground may create unexpected results.")
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.68))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 4)

            if result == nil && !generating {
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    Text("New Playlist Ideas")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .padding(.top, 4)
                        .padding(.horizontal, 4)

                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(Self.playlistIdeas.enumerated()), id: \.offset) { index, idea in
                                Button {
                                    Haptics.selection()
                                    prompt = idea
                                    generate()
                                } label: {
                                    HStack(spacing: AppSpacing.sm) {
                                        tileShape
                                            .fill(Color.white.opacity(0.08))
                                            .frame(width: 46, height: 46)
                                            .liquidGlass(in: tileShape, tint: Color.white.opacity(0.06))
                                            .overlay(
                                                tileShape
                                                    .strokeBorder(
                                                        LinearGradient(
                                                            colors: [Color.white.opacity(0.28), Color.white.opacity(0.07)],
                                                            startPoint: .topLeading,
                                                            endPoint: .bottomTrailing
                                                        ),
                                                        lineWidth: 0.6
                                                    )
                                                    .allowsHitTesting(false)
                                            )
                                            .overlay {
                                                Image(systemName: "music.note.list")
                                                    .font(.body.weight(.semibold))
                                                    .foregroundStyle(.white.opacity(0.88))
                                            }
                                        Text(idea)
                                            .font(.body)
                                            .foregroundStyle(.white)
                                            .multilineTextAlignment(.leading)
                                            .lineLimit(2)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, AppSpacing.sm)
                                    .padding(.vertical, 10)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if index < Self.playlistIdeas.count - 1 {
                                    Rectangle()
                                        .fill(Color.white.opacity(0.11))
                                        .frame(height: 0.5)
                                        .padding(.leading, 70)
                                        .padding(.trailing, AppSpacing.sm)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 205)
                    .liquidGlass(in: ideasShape, tint: Color.white.opacity(0.04))
                    .overlay(
                        ideasShape
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.22), Color.white.opacity(0.06)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.75
                            )
                            .allowsHitTesting(false)
                    )
                }
            }
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.bottom, AppSpacing.md)
        .liquidGlass(
            in: panelShape,
            tint: Color(red: 0.24, green: 0.16, blue: 0.36).opacity(0.22),
            interactive: true
        )
        .overlay(
            panelShape
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.35),
                            Color.white.opacity(0.16),
                            Color.white.opacity(0.08),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
        )
        .shadow(color: .black.opacity(0.45), radius: 24, y: 8)
        .padding(.horizontal, 6)
        .padding(.bottom, 2)
    }

    private var recentSessionsRow: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("Recent")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.6))
                .padding(.horizontal, 4)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AppSpacing.xs) {
                    ForEach(Array(recentSessions.enumerated()), id: \.offset) { _, session in
                        GeneratePlaylistRecentCard(session: session) {
                            loadSession(session)
                        }
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    private var promptInputPill: some View {
        HStack(spacing: AppSpacing.xs) {
            ZStack(alignment: .topLeading) {
                Image(systemName: "music.note")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.leading, 4)
                    .padding(.top, 2)
                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: -2, y: -2)
            }
            .frame(width: 26, height: 26)

            TextField("Describe Playlist…", text: $prompt)
                .font(.body)
                .foregroundStyle(.white)
                .tint(AppTheme.accent)
                .focused($promptFocused)
                .submitLabel(.go)
                .onSubmit { generate() }
                .accessibilityIdentifier("generate-playlist-prompt")

            Button {
                if dictation.isRecording {
                    dictation.stop()
                } else {
                    let base = prompt
                    Task {
                        await dictation.start(baseText: base) { text in
                            prompt = text
                        }
                    }
                }
            } label: {
                Image(systemName: dictation.isRecording ? "stop.fill" : "mic.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(dictation.isRecording ? Color.red : Color.white.opacity(0.8))
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .liquidGlass(in: Circle(), tint: dictation.isRecording ? Color.red.opacity(0.25) : Color.white.opacity(0.06), interactive: true)
            .disabled(generating)
            .accessibilityLabel(dictation.isRecording ? "Stop dictation" : "Dictate prompt")
            .accessibilityIdentifier("generate-playlist-dictate")

            if request.hasContent {
                Button {
                    generate()
                } label: {
                    Image(systemName: generating ? "hourglass" : "arrow.up")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .liquidGlass(in: Circle(), tint: AppTheme.accent, interactive: true)
                .disabled(generating)
                .accessibilityIdentifier("generate-playlist-run")
                .accessibilityLabel("Generate playlist")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .liquidGlass(in: Capsule(), tint: Color.white.opacity(0.05), interactive: true)
        .overlay(
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.28), Color.white.opacity(0.07)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
        )
    }

    private func multiPicker(_ title: LocalizedStringKey, systemImage: String, options: [String], selection: Binding<[String]>) -> some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Toggle(LocalizedStringKey(option), isOn: Binding(
                    get: { selection.wrappedValue.contains(option) },
                    set: { isOn in
                        if isOn {
                            if !selection.wrappedValue.contains(option) { selection.wrappedValue.append(option) }
                        } else {
                            selection.wrappedValue.removeAll { $0 == option }
                        }
                    }
                ))
            }
            if !selection.wrappedValue.isEmpty {
                Divider()
                Button("Clear", role: .destructive) { selection.wrappedValue.removeAll() }
            }
        } label: {
            Label(title, systemImage: systemImage)
        }
    }

    private func playlistActionButton(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(minHeight: 36)
                .background(Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private static func feedbackTitle(_ kind: MIEFeedbackManager.Kind) -> String {
        switch kind {
        case .wrongArtist: return String(localized: "Wrong artist")
        case .wrongGenre: return String(localized: "Wrong genre")
        case .wrongMood: return String(localized: "Wrong mood")
        case .wrongLanguage: return String(localized: "Wrong language")
        case .wrongFeaturedArtist: return String(localized: "Wrong featured artist")
        case .poorSequencing: return String(localized: "Poor sequencing")
        case .tooRepetitive: return String(localized: "Too repetitive")
        case .tooFamiliar: return String(localized: "Too familiar")
        case .tooObscure: return String(localized: "Too obscure")
        case .doesNotMatchPrompt: return String(localized: "Doesn't match the request")
        case .alreadyHeard: return String(localized: "Already heard")
        case .notInterested: return String(localized: "Not interested")
        }
    }

    private func countText(_ songs: [Song]) -> String {
        let totalMs = songs.reduce(Int64(0)) { $0 + $1.durationMs }
        let count = songCount(songs.count)
        return totalMs > 0 ? "\(count) · \(formatTime(Double(totalMs) / 1000))" : count
    }

    private func scopeName(_ scope: PlaylistGenerationRequest.Scope) -> String {
        switch scope {
        case .newMusic: return String(localized: "New Music")
        case .library: return String(localized: "My Library")
        case .both: return String(localized: "Both")
        }
    }

    private func lengthName(_ length: PlaylistGenerationRequest.Length) -> String {
        switch length {
        case .automatic: return String(localized: "Automatic")
        case .short: return String(localized: "About 15 songs")
        case .medium: return String(localized: "About 30 songs")
        case .long: return String(localized: "About 50 songs")
        case .extended: return String(localized: "About 100 songs")
        }
    }

    private func trackLengthName(_ length: PlaylistGenerationRequest.TrackLength) -> String {
        switch length {
        case .any: return String(localized: "Any")
        case .short: return String(localized: "Under 3 min")
        case .standard: return String(localized: "2:30 – 5 min")
        case .long: return String(localized: "Over 5 min")
        }
    }

    private func applyingTrackLength(_ songs: [Song]) -> [Song] {
        guard trackLength != .any else { return songs }
        return songs.filter { song in
            let duration = song.durationMs
            guard duration > 0 else { return true }
            switch trackLength {
            case .any: return true
            case .short: return duration < 180_000
            case .standard: return duration >= 150_000 && duration <= 300_000
            case .long: return duration > 300_000
            }
        }
    }

    /// RecommendationKit suggestions blended into unconstrained generations —
    /// skipped whenever the request carries artist/exclusion constraints the
    /// kit can't verify.
    private func kitSupplement(for generated: MIEGenerationResult) async -> [Song] {
        kitSongs = []
        guard generated.intent.artistRequirements.isEmpty,
              generated.intent.excludedArtistNames.isEmpty else { return [] }
        let existing = Set(generated.songs.map(\.videoId))
        let kit = await UserMusicRecommendationManager.shared.askForMusicRecommendations(
            seed: generated.songs.first,
            excluding: existing,
            limit: 12
        )
        var seen = existing
        let added = kit.map(\.song).filter { seen.insert($0.videoId).inserted }
        kitSongs = added
        return added
    }

    private func mergedSongs(engineSongs: [Song], kitSongs: [Song]) -> [Song] {
        var seen = Set<String>()
        return (engineSongs + kitSongs).filter { seen.insert($0.videoId).inserted }
    }

    private func generate() {
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard request.hasContent || !trimmedPrompt.isEmpty, !generating else { return }
        dictation.stop()
        promptFocused = false
        revealTask?.cancel()
        revealTransition = false
        generationID += 1
        let id = generationID
        generating = true
        replaceError = nil
        errorMessage = nil
        progressReporter.reset()
        previewSongs = []
        let text = trimmedPrompt.isEmpty ? composedPrompt : trimmedPrompt
        submittedPrompt = text
        if immersiveSeedPool.isEmpty {
            immersiveSeedPool = Array(MIEArtworkDiscoveryService.discoverableSongs(library: library).prefix(240))
        }
        MIERendererDiagnostics.shared.generationLifecycle = "generating"
        let options = MIEGenerateOptions(scope: mieScope, length: length, allowExplicit: allowExplicit)
        let reporter = progressReporter
        generationTask?.cancel()
        generationTask = Task {
            do {
                let service = MusicIntelligenceService(store: library.intelligenceStore)
                let progress: @Sendable (MIEStage) -> Void = { stage in reporter.report(stage: stage) }
                let preview: @Sendable ([Song]) -> Void = { songs in
                    Task { @MainActor in
                        guard id == self.generationID else { return }
                        var seen = Set<String>()
                        self.previewSongs = songs.filter { seen.insert($0.videoId).inserted }
                    }
                }

                // With a live session, recognised follow-ups refine it;
                // anything else starts a fresh generation.
                var playlist: GeneratedPlaylist
                var refined = false
                if let mieSession, let mieSessionID,
                   MIERefinementParser.parse(text, session: mieSession) != .unknown {
                    refined = true
                    let updated = try await service.refine(
                        sessionID: mieSessionID, command: text, progress: progress, onPreview: preview
                    )
                    self.mieSession = await MIESessionStore.shared.session(id: updated.sessionID)
                    self.mieIntent = updated.intent
                    playlist = updated.generatedPlaylist
                } else {
                    let generated = try await service.generate(text, options: options, progress: progress, onPreview: preview)
                    let kit = await kitSupplement(for: generated)
                    self.mieSessionID = generated.sessionID
                    self.mieSession = await MIESessionStore.shared.session(id: generated.sessionID)
                    self.mieIntent = generated.intent
                    var copy = generated.generatedPlaylist
                    copy.songs = mergedSongs(engineSongs: generated.songs, kitSongs: kit)
                    playlist = copy
                }
                guard !Task.isCancelled, id == generationID else {
                    if id == generationID { generating = false }
                    return
                }
                playlist.songs = applyingTrackLength(playlist.songs)
                if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    title = playlist.title
                }
                customArtworkData = nil
                prompt = refined ? "" : text
                await refreshSessionState()
                refreshRecents()
                // Generation is complete: keep the mosaic mounted while it
                // resolves toward the playlist artwork, then reveal results.
                result = playlist
                revealTransition = true
                generating = false
                MIERendererDiagnostics.shared.generationLifecycle = "revealingResult"
                Haptics.notification(playlist.songs.isEmpty ? .warning : .success)
                revealTask?.cancel()
                revealTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(reduceMotion ? 240 : 560))
                    guard !Task.isCancelled, id == generationID else { return }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.32)) {
                        revealTransition = false
                    }
                    MIERendererDiagnostics.shared.generationLifecycle = "completed"
                }
            } catch is CancellationError {
                if id == generationID {
                    generating = false
                    revealTransition = false
                    MIERendererDiagnostics.shared.generationLifecycle = "cancelled"
                }
            } catch {
                guard !Task.isCancelled, id == generationID else { return }
                generating = false
                revealTransition = false
                MIERendererDiagnostics.shared.generationLifecycle = "failed"
                errorMessage = error.localizedDescription
            }
        }
    }

    private func cancelGeneration() {
        generationID += 1
        generationTask?.cancel()
        generationTask = nil
        revealTask?.cancel()
        revealTask = nil
        revealTransition = false
        generating = false
        submittedPrompt = ""
        previewSongs = []
        progressReporter.reset()
        MIERendererDiagnostics.shared.generationLifecycle = "cancelled"
    }

    // MARK: - Engine session

    private func refreshSessionState() async {
        guard let mieSession else {
            canUndo = false
            lockedIds = []
            return
        }
        canUndo = await mieSession.canUndo
        lockedIds = Set(await mieSession.lockedTracks.map(\.song.videoId))
    }

    /// Rebuilds the displayed playlist from the session after undo/lock edits,
    /// re-applying the track-length filter and kit supplements.
    private func refreshResultFromSession() async {
        guard let mieSession, mieSessionID != nil else { return }
        let mieResult = await mieSession.result()
        var playlist = mieResult.generatedPlaylist
        playlist.songs = applyingTrackLength(mergedSongs(engineSongs: mieResult.songs, kitSongs: kitSongs))
        if playlist.songs.isEmpty {
            playlist.note = String(localized: "No songs were found. Try another mood, artist, or genre.")
        }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { result = playlist }
    }

    private func undoLastChange() {
        Task {
            guard let mieSession else { return }
            _ = await mieSession.undo()
            await refreshResultFromSession()
            await refreshSessionState()
            Haptics.selection()
        }
    }

    private func toggleLock(_ song: Song) {
        Task {
            guard let mieSession else { return }
            await mieSession.lockTrack(videoId: song.videoId, locked: !lockedIds.contains(song.videoId))
            await refreshSessionState()
            Haptics.selection()
        }
    }

    private func recordTrackFeedback(_ kind: MIEFeedbackManager.Kind, for song: Song) {
        Task { await MIEFeedbackManager.record(kind, for: song, in: mieSession) }
        Haptics.selection()
    }

    private func refreshRecents() {
        Task {
            let sessions = await MIESessionStore.shared.all()
            var stamped: [(session: MIEGenerationSession, updatedAt: Date)] = []
            for session in sessions {
                stamped.append((session, await session.updatedAt))
            }
            stamped.sort { $0.updatedAt > $1.updatedAt }
            recentSessions = Array(stamped.prefix(6).map(\.session))
        }
    }

    private func loadSession(_ target: MIEGenerationSession) {
        Task {
            let mieResult = await target.result()
            var playlist = mieResult.generatedPlaylist
            playlist.songs = applyingTrackLength(playlist.songs)
            mieSession = target
            mieSessionID = await target.id
            mieIntent = mieResult.intent
            kitSongs = []
            lockedIds = []
            canUndo = await target.canUndo
            if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                title = playlist.title
            }
            customArtworkData = nil
            prompt = ""
            errorMessage = nil
            replaceError = nil
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { result = playlist }
            Haptics.selection()
        }
    }

    private func replace(_ song: Song) {
        guard let current = result, !replacingIds.contains(song.videoId), !generating else { return }
        guard let index = current.songs.firstIndex(where: { $0.videoId == song.videoId }) else { return }
        replacingIds.insert(song.videoId)
        replaceError = nil
        let excluded = Set(combinedSongs.map(\.videoId))
        let libraryOnly = scope == .library
        let store = library.intelligenceStore
        Task {
            let replacement = await PlaylistGenerator.replacement(
                for: song, excluding: excluded, in: store, libraryOnly: libraryOnly
            )
            guard !Task.isCancelled else { return }
            replacingIds.remove(song.videoId)
            guard var latest = result, latest.songs.indices.contains(index),
                  latest.songs[index].videoId == song.videoId else { return }
            guard let replacement else {
                replaceError = String(localized: "Couldn't find a replacement for “\(song.title)”. Try again.")
                return
            }
            latest.songs[index] = replacement
            if let kitIndex = kitSongs.firstIndex(where: { $0.videoId == song.videoId }) {
                kitSongs[kitIndex] = replacement
            }
            Task { _ = await mieSession?.replaceTrack(videoId: song.videoId, with: replacement) }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { result = latest }
            Haptics.selection()
        }
    }

    private func remove(_ song: Song) {
        manualSongs.removeAll { $0.videoId == song.videoId }
        if let kitIndex = kitSongs.firstIndex(where: { $0.videoId == song.videoId }) {
            kitSongs.remove(at: kitIndex)
            Task { await UserMusicRecommendationManager.shared.recordOutcome(for: song, outcome: .rejected) }
        }
        Task { await mieSession?.removeTrack(videoId: song.videoId) }
        if var current = result {
            current.songs.removeAll { $0.videoId == song.videoId }
            if current.songs.count < PlaylistGenerator.minimumSongs, !current.songs.isEmpty {
                current.note = String(localized: "Fewer than \(PlaylistGenerator.minimumSongs) songs left. Generate again for a fuller playlist.")
            }
            result = current
        }
    }

    private func reset() {
        prompt = ""
        genres = []
        moods = []
        languages = []
        eras = []
        activity = nil
        scope = .newMusic
        length = .automatic
        trackLength = .any
        allowExplicit = true
        result = nil
        manualSongs = []
        title = ""
        customArtworkData = nil
        mieSession = nil
        mieSessionID = nil
        mieIntent = nil
        canUndo = false
        lockedIds = []
        kitSongs = []
        replaceError = nil
    }

    private func setArtwork(_ data: Data) {
        guard let normalized = normalizedCoverJPEG(data) else {
            errorMessage = String(localized: "The selected file isn't an image.")
            return
        }
        customArtworkData = normalized
    }

    private func saveCurrentPlaylist() {
        let songs = combinedSongs
        guard !songs.isEmpty else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = result?.title.isEmpty == false ? (result?.title ?? "Generated Playlist") : "Generated Playlist"
        let finalTitle = trimmed.isEmpty ? fallbackTitle : trimmed
        if let onUse {
            var final = result ?? GeneratedPlaylist(
                title: finalTitle,
                summary: "",
                songs: songs,
                usedFoundationModels: false
            )
            final.title = finalTitle
            final.songs = songs
            onUse(final)
            Haptics.notification(.success)
            dismiss()
            return
        }

        var name = finalTitle
        var suffix = 2
        while library.playlists.contains(where: { $0.name == name }) {
            name = "\(finalTitle) (\(suffix))"
            suffix += 1
        }
        let summary = result?.summary ?? ""
        let id = library.createPlaylist(name, description: summary.isEmpty ? nil : summary, songs: songs)
        Task(priority: .utility) {
            await LyricsTranslationManager.shared.enqueuePreparation(for: songs, priority: .other)
        }
        if let customArtworkData {
            do {
                try library.setPlaylistArtwork(id, imageData: customArtworkData)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        Haptics.notification(.success)
        dismiss()
        openRoute?(.playlist(id: id))
    }
}

private struct PlaygroundBackdrop: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            Color(red: 0.04, green: 0.04, blue: 0.05)

            RadialGradient(
                colors: [
                    Color(red: 0.52, green: 0.19, blue: 0.30).opacity(0.72),
                    Color(red: 0.32, green: 0.15, blue: 0.36).opacity(0.45),
                    Color.clear,
                ],
                center: UnitPoint(x: 0.45, y: 0.66),
                startRadius: 20,
                endRadius: 360
            )

            RadialGradient(
                colors: [
                    Color(red: 0.25, green: 0.20, blue: 0.54).opacity(0.60),
                    Color(red: 0.16, green: 0.14, blue: 0.34).opacity(0.32),
                    Color.clear,
                ],
                center: UnitPoint(x: 0.68, y: 0.88),
                startRadius: 24,
                endRadius: 320
            )
        }
    }
}

struct GeneratePlaylistRecentCard: View {
    let session: MIEGenerationSession
    let onTap: () -> Void
    @State private var title = ""
    @State private var count = 0

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title.isEmpty ? "Playlist" : title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(count) songs")
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.55))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(width: 140, alignment: .leading)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .task {
            title = await session.title
            count = await session.songs.count
        }
    }
}

private struct GeneratePlaylistAddToSheet: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    let songs: [Song]
    @State private var addedBanner: String?

    var body: some View {
        NavigationStack {
            List {
                if let addedBanner {
                    Label(addedBanner, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.success)
                }
                ForEach(library.playlists.orderedForAddingToPlaylist()) { playlist in
                    Button {
                        let added = library.add(songs, to: playlist.id)
                        addedBanner = "Added \(added) songs to \(playlist.name)"
                        Haptics.selection()
                    } label: {
                        HStack {
                            Text(playlist.name)
                                .foregroundStyle(AppTheme.primaryText)
                            Spacer()
                            Text("\(playlist.songs.count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                }
            }
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private struct AddSongsSheet: View {
    @Binding var selected: [Song]
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [Song] = []
    @State private var searching = false

    var body: some View {
        let selectedIds = Set(selected.map(\.videoId))
        return NavigationStack {
            List {
                if results.isEmpty && !searching && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("No songs found.")
                        .foregroundStyle(AppTheme.subtle)
                } else {
                    ForEach(results) { song in
                        let added = selectedIds.contains(song.videoId)
                        HStack(spacing: AppSpacing.sm) {
                            Artwork(url: song.thumbnailUrl)
                                .frame(width: 44, height: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title)
                                    .font(.body.weight(.medium))
                                    .lineLimit(1)
                                SubtitleLine(text: song.artist, explicit: song.isExplicit == true)
                            }
                            Spacer()
                            Button {
                                if added {
                                    selected.removeAll { $0.videoId == song.videoId }
                                } else {
                                    selected.append(song)
                                    Haptics.selection()
                                }
                            } label: {
                                Image(systemName: added ? "checkmark.circle.fill" : "plus.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(added ? AppTheme.subtle : AppTheme.accent)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "Search songs")
            .navigationTitle("Add Songs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: query) {
                let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    results = []
                    return
                }
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled else { return }
                searching = true
                defer { searching = false }
                let found = await SearchKit.shared.songs(matching: trimmed)
                guard !Task.isCancelled else { return }
                results = found
            }
        }
    }
}
