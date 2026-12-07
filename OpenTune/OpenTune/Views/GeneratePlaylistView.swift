import OpenTuneCore
import PhotosUI
import SwiftUI

/// Reports real generation progress from the engine back to the view. The engine calls
/// `report` from its background lane, so the hop onto the main actor happens here, not in
/// the progress closure the engine holds.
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
}

struct GeneratePlaylistView: View {
    @EnvironmentObject private var library: Library
    @PlayerHandle private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openRoute) private var openRoute
    @StateObject private var previews = PreviewCoordinator()
    @StateObject private var progressReporter = GenerationProgressReporter()
    @FocusState private var promptFocused: Bool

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
    @State private var kitGeneratedSongIds: Set<String> = []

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

    private var request: PlaylistGenerationRequest {
        PlaylistGenerationRequest(
            prompt: prompt, genres: genres, moods: moods, languages: languages, eras: eras, activity: activity,
            scope: scope, length: length, trackLength: trackLength, allowExplicit: allowExplicit
        )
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

                        if generating {
                            progressCard
                                .padding(.top, AppSpacing.sm)
                        } else if !combinedSongs.isEmpty || result != nil {
                            resultsSection
                                .padding(.top, AppSpacing.xs)
                        } else {
                            emptyStateCopy
                                .padding(.top, 72)
                        }
                    }
                    .padding(.horizontal, AppSpacing.md)
                    .padding(.top, AppSpacing.sm)
                    .padding(.bottom, result == nil && !generating ? 360 : 130)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }

            bottomGlassPanel
        }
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
        .sheet(isPresented: $showAddSongsSheet) {
            AddSongsSheet(selected: $manualSongs)
        }
        .onDisappear { generationTask?.cancel() }
    }

    // MARK: - Top Bar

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

    // MARK: - Header & Empty State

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

    // MARK: - Progress & Results

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.sm) {
                ProgressView(value: progressReporter.value)
                    .tint(AppTheme.accent)
                Button("Cancel") { cancelGeneration() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cancel generation")
            }
            if !progressReporter.stage.isEmpty {
                Text(progressReporter.stage)
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.7))
                    .accessibilityLabel("Generation progress: \(progressReporter.stage)")
            }
        }
        .padding(AppSpacing.md)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
    }

    private var resultsSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            if let result, result.songs.isEmpty, manualSongs.isEmpty {
                Label(result.note ?? String(localized: "No songs were found."), systemImage: "exclamationmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.75))
                    .padding(AppSpacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
            } else {
                resultSummaryHeader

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

                HStack(spacing: AppSpacing.sm) {
                    Button {
                        Haptics.impact(.light)
                        player.play(combinedSongs, source: .named(String(localized: "Generated Playlist"), icon: "sparkles"))
                    } label: {
                        Label("Play", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(Color.white.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    if result != nil {
                        Button {
                            generate()
                        } label: {
                            Label("Regenerate", systemImage: "arrow.triangle.2.circlepath")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 42)
                                .background(Color.white.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(generating)
                    }
                }

                LazyVStack(spacing: AppSpacing.sm) {
                    ForEach(combinedSongs.indexed) { entry in
                        songRow(entry.song)
                    }
                }
            }
        }
        .padding(AppSpacing.md)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous))
    }

    private var resultSummaryHeader: some View {
        HStack(alignment: .center, spacing: AppSpacing.sm) {
            Button {
                showPhotoPicker = true
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    coverPreview
                        .frame(width: 72, height: 72)
                    Image(systemName: "camera.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(Color.black.opacity(0.65), in: Circle())
                        .offset(x: 4, y: 4)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Change cover art")

            VStack(alignment: .leading, spacing: 3) {
                if let summary = result?.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.75))
                        .lineLimit(2)
                }
                Text(countText(combinedSongs))
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.7))
                if result?.usedFoundationModels == true {
                    Label("Apple Intelligence", systemImage: "apple.intelligence")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.intelligenceGradient)
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var coverPreview: some View {
        if let customArtworkData, let image = UIImage(data: customArtworkData) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
        } else {
            MixCover(songs: combinedSongs, corner: AppRadius.md)
        }
    }

    private func songRow(_ song: Song) -> some View {
        let isGenerated = result?.songs.contains(where: { $0.videoId == song.videoId }) == true
        return HStack(spacing: AppSpacing.xs) {
            Artwork(url: song.thumbnailUrl)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                SubtitleLine(text: song.artist, explicit: song.isExplicit == true)
            }
            Spacer(minLength: 0)
            if replacingIds.contains(song.videoId) {
                ProgressView().controlSize(.small)
            } else {
                PreviewButton(song: song, previews: previews)
                if isGenerated {
                    Button {
                        Haptics.selection()
                        replace(song)
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.title3)
                            .foregroundStyle(Color.white.opacity(0.65))
                            .frame(width: 34, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Replace \(song.title) with a similar song")
                }
                Button(role: .destructive) {
                    Haptics.selection()
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { remove(song) }
                } label: {
                    Image(systemName: "minus.circle")
                        .font(.title3)
                        .foregroundStyle(AppTheme.destructive)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tint(AppTheme.destructive)
                .accessibilityLabel("Remove \(song.title)")
            }
            SongMenu(song: song, inPlaylist: nil)
                .foregroundStyle(Color.white.opacity(0.65))
        }
    }

    // MARK: - Bottom Translucent Glass Panel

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

            TextField("What do you want to hear?", text: $prompt)
                .font(.body)
                .foregroundStyle(.white)
                .tint(AppTheme.accent)
                .focused($promptFocused)
                .submitLabel(.go)
                .onSubmit { generate() }
                .accessibilityIdentifier("generate-playlist-prompt")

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
            } else {
                Button {
                    promptFocused = true
                } label: {
                    Image(systemName: "mic")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.white.opacity(0.8))
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .liquidGlass(in: Circle(), tint: Color.white.opacity(0.06), interactive: true)
                .accessibilityLabel("Dictate prompt")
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

    // MARK: - Filter Helpers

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

    // MARK: - Actions

    private func applyRecommendationKit(
        to generated: GeneratedPlaylist,
        request: PlaylistGenerationRequest
    ) async -> (playlist: GeneratedPlaylist, recommendationIds: Set<String>) {
        let librarySongs = library.allLibrarySongs
        let libraryIds = Set(librarySongs.map(\.videoId))
        var excluded = Set(generated.songs.map(\.videoId))
        if request.scope == .newMusic { excluded.formUnion(libraryIds) }
        let targetCount = request.length.targetCount ?? max(25, generated.songs.count)
        let remaining = max(0, targetCount - generated.songs.count)
        guard remaining > 0 else { return (generated, []) }

        let recommendations = await UserMusicRecommendationManager.shared.playlistGenerationRecommendations(
            seed: generated.songs.first,
            excluding: excluded,
            limit: min(50, max(remaining * 2, remaining))
        )
        var seen = Set(generated.songs.map(\.videoId))
        let eligible = recommendations.filter { recommendation in
            let song = recommendation.song
            guard !song.videoId.isEmpty, seen.insert(song.videoId).inserted else { return false }
            if request.scope == .library, !libraryIds.contains(song.videoId) { return false }
            if request.scope == .newMusic, libraryIds.contains(song.videoId) { return false }
            if !request.allowExplicit, song.isExplicit == true { return false }
            if let year = song.releaseYear {
                let ranges = request.eras.compactMap { era -> ClosedRange<Int>? in
                    let digits = era.filter(\.isNumber)
                    guard digits.count == 4, let start = Int(digits) else { return nil }
                    return start...(start + 9)
                }
                if !ranges.isEmpty, !ranges.contains(where: { $0.contains(year) }) { return false }
            }
            let duration = song.durationMs
            if duration > 0 {
                switch request.trackLength {
                case .any: break
                case .short where duration >= 180_000: return false
                case .standard where duration < 150_000 || duration > 300_000: return false
                case .long where duration <= 300_000: return false
                default: break
                }
            }
            return true
        }.prefix(remaining)

        guard !eligible.isEmpty else { return (generated, []) }
        var enhanced = generated
        enhanced.songs.append(contentsOf: eligible.map(\.song))
        if generated.songs.isEmpty { enhanced.note = nil }
        return (enhanced, Set(eligible.map { $0.song.videoId }))
    }

    private func generate() {
        guard request.hasContent, !generating else { return }
        promptFocused = false
        generationID += 1
        let id = generationID
        kitGeneratedSongIds.removeAll()
        generating = true
        replaceError = nil
        progressReporter.reset()
        let request = self.request
        let reporter = progressReporter
        generationTask?.cancel()
        generationTask = Task {
            let generated = await PlaylistGenerator.generate(
                request, in: library.intelligenceStore,
                progress: { value in reporter.report(value) }
            )
            guard !Task.isCancelled, id == generationID else {
                if id == generationID { generating = false }
                return
            }
            let enhanced = await applyRecommendationKit(to: generated, request: request)
            guard !Task.isCancelled, id == generationID else {
                if id == generationID { generating = false }
                return
            }
            kitGeneratedSongIds = enhanced.recommendationIds
            generating = false
            if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                title = enhanced.playlist.title
            }
            customArtworkData = nil
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { result = enhanced.playlist }
            Haptics.notification(enhanced.playlist.songs.isEmpty ? .warning : .success)
        }
    }

    private func cancelGeneration() {
        generationID += 1
        generationTask?.cancel()
        generationTask = nil
        generating = false
        progressReporter.reset()
    }

    private func replace(_ song: Song) {
        guard let current = result, !replacingIds.contains(song.videoId), !generating else { return }
        if kitGeneratedSongIds.remove(song.videoId) != nil {
            Task { await UserMusicRecommendationManager.shared.recordOutcome(for: song, outcome: .rejected) }
        }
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
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { result = latest }
            Haptics.selection()
        }
    }

    private func remove(_ song: Song) {
        if kitGeneratedSongIds.remove(song.videoId) != nil {
            Task { await UserMusicRecommendationManager.shared.recordOutcome(for: song, outcome: .rejected) }
        }
        manualSongs.removeAll { $0.videoId == song.videoId }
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
        kitGeneratedSongIds.removeAll()
        manualSongs = []
        title = ""
        customArtworkData = nil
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
        let selectedRecommendations = songs.filter { kitGeneratedSongIds.contains($0.videoId) }
        if !selectedRecommendations.isEmpty {
            Task {
                for song in selectedRecommendations {
                    await UserMusicRecommendationManager.shared.recordOutcome(for: song, outcome: .selected)
                }
            }
        }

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
                let found = (try? await MusicCatalogSearch.shared.songs(trimmed)) ?? []
                guard !Task.isCancelled else { return }
                results = found
            }
        }
    }
}
