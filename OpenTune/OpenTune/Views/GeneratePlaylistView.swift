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
    @State private var title = ""
    @State private var errorMessage: String?

    @State private var customArtworkData: Data?
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var replacingIds: Set<String> = []
    @State private var replaceError: String?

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
    private static let suggestedPrompts = [
        "Rainy Sunday morning, soft vocals, a little jazz",
        "High-energy gym session",
        "Deep focus, no lyrics",
        "Road trip sing-alongs",
        "Dinner party background music",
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.lg) {
                    header
                    promptCard
                    suggestedPromptsRow
                    filtersCard
                    generateButton
                    if generating {
                        progressCard
                    }
                    if let result {
                        resultCard(result)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .padding(.horizontal, AppSpacing.md)
                .padding(.vertical, AppSpacing.md)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { GenerateBackdrop().ignoresSafeArea() }
            .navigationTitle("Generate Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                }
                if activeFilterCount > 0 || !prompt.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Reset") { reset() }
                    }
                }
            }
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
            .onDisappear { generationTask?.cancel() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            IntelligenceSymbol(size: 34)
            Text("What do you want to hear?")
                .font(.title2.weight(.bold))
                .foregroundStyle(AppTheme.primaryText)
                .accessibilityAddTraits(.isHeader)
            Text("Describe the playlist, narrow it with filters, and OpenTune builds it from real songs in the catalogue and your library.")
                .font(.subheadline)
                .foregroundStyle(AppTheme.subtle)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, AppSpacing.xs)
    }

    private var promptCard: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            TextField("Rainy Sunday morning, soft vocals, a little jazz…", text: $prompt, axis: .vertical)
                .lineLimit(3...6)
                .textFieldStyle(.plain)
                .focused($promptFocused)
                .accessibilityIdentifier("generate-playlist-prompt")
            if !prompt.isEmpty {
                HStack {
                    Spacer()
                    Button("Clear") { prompt = "" }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textAccent)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
        }
        .padding(AppSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .intelligenceCard()
    }

    private var suggestedPromptsRow: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("Try one")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.subtle)
                .padding(.horizontal, AppSpacing.xs)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AppSpacing.xs) {
                    ForEach(Self.suggestedPrompts, id: \.self) { suggestion in
                        FilterChip(title: suggestion, isSelected: false) {
                            promptFocused = false
                            prompt = suggestion
                        }
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    private var filtersCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Filters")
                    .font(.headline)
                    .foregroundStyle(AppTheme.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if activeFilterCount > 0 {
                    Text("\(activeFilterCount) active")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textAccent)
                }
            }
            .padding(.bottom, AppSpacing.xs)

            multiPicker("Genre", systemImage: "guitars", options: Self.genreOptions, selection: $genres)
            rowDivider
            multiPicker("Mood", systemImage: "face.smiling", options: Self.moodOptions, selection: $moods)
            rowDivider
            multiPicker("Language", systemImage: "globe", options: Self.languageOptions, selection: $languages)
            rowDivider
            multiPicker("Era", systemImage: "calendar", options: Self.eraOptions, selection: $eras)
            rowDivider
            filterRow("Activity", systemImage: "figure.run", value: activity ?? String(localized: "Any")) {
                Picker("Activity", selection: $activity) {
                    Text("Any").tag(String?.none)
                    ForEach(Self.activityOptions, id: \.self) { option in
                        Text(LocalizedStringKey(option)).tag(String?.some(option))
                    }
                }
            }
            rowDivider
            filterRow("Songs From", systemImage: "square.stack", value: scopeName(scope)) {
                Picker("Songs From", selection: $scope) {
                    ForEach(PlaylistGenerationRequest.Scope.allCases, id: \.self) { option in
                        Text(scopeName(option)).tag(option)
                    }
                }
            }
            rowDivider
            filterRow("Playlist Length", systemImage: "list.number", value: lengthName(length)) {
                Picker("Playlist Length", selection: $length) {
                    ForEach(PlaylistGenerationRequest.Length.allCases, id: \.self) { option in
                        Text(lengthName(option)).tag(option)
                    }
                }
            }
            rowDivider
            filterRow("Song Length", systemImage: "timer", value: trackLengthName(trackLength)) {
                Picker("Song Length", selection: $trackLength) {
                    ForEach(PlaylistGenerationRequest.TrackLength.allCases, id: \.self) { option in
                        Text(trackLengthName(option)).tag(option)
                    }
                }
            }
            rowDivider
            Toggle(isOn: $allowExplicit) {
                Label("Allow Explicit Songs", systemImage: "e.square")
                    .foregroundStyle(AppTheme.primaryText)
            }
            .tint(AppTheme.accent)
            .padding(.vertical, AppSpacing.xs)

            Text("Genre, mood and language steer the search. The catalogue doesn't label every song, so a few picks can fall outside them.")
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
                .padding(.top, AppSpacing.xs)
        }
        .padding(AppSpacing.md)
        .intelligenceCard()
    }

    private var rowDivider: some View {
        Divider().opacity(0.5)
    }

    private func multiPicker(_ title: LocalizedStringKey, systemImage: String, options: [String], selection: Binding<[String]>) -> some View {
        let chosen = selection.wrappedValue
        let value: String
        switch chosen.count {
        case 0: value = String(localized: "Any")
        case 1, 2: value = chosen.joined(separator: ", ")
        default: value = "\(chosen.prefix(2).joined(separator: ", ")) +\(chosen.count - 2)"
        }
        return filterRow(title, systemImage: systemImage, value: value, isActive: !chosen.isEmpty) {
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
            if !chosen.isEmpty {
                Divider()
                Button("Clear", role: .destructive) { selection.wrappedValue.removeAll() }
            }
        }
        .menuActionDismissBehavior(.disabled)
    }

    private func filterRow<MenuContent: View>(
        _ title: LocalizedStringKey, systemImage: String, value: String, isActive: Bool? = nil,
        @ViewBuilder content: () -> MenuContent
    ) -> some View {
        Menu {
            content()
        } label: {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: systemImage)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
                    .frame(width: 24)
                Text(title)
                    .foregroundStyle(AppTheme.primaryText)
                Spacer(minLength: AppSpacing.sm)
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(isActive ?? (value != String(localized: "Any")) ? AppTheme.textAccent : AppTheme.subtle)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.tertiaryText)
            }
            .padding(.vertical, AppSpacing.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var generateButton: some View {
        Button {
            generate()
        } label: {
            HStack(spacing: AppSpacing.xs) {
                if generating {
                    ProgressView()
                        .tint(.white)
                } else {
                    Image(systemName: "apple.intelligence")
                }
                Text(generating ? "Generating…" : (result == nil ? "Generate Playlist" : "Generate Again"))
            }
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(AppTheme.intelligenceGradient.opacity(request.hasContent ? 1 : 0.4), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!request.hasContent || generating)
        .accessibilityIdentifier("generate-playlist-run")
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.sm) {
                ProgressView(value: progressReporter.value)
                    .tint(AppTheme.textAccent)
                Button("Cancel") { cancelGeneration() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textAccent)
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cancel generation")
            }
            if !progressReporter.stage.isEmpty {
                Text(progressReporter.stage)
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .accessibilityLabel("Generation progress: \(progressReporter.stage)")
            }
        }
        .padding(AppSpacing.md)
        .intelligenceCard()
    }

    private func resultCard(_ result: GeneratedPlaylist) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            if result.songs.isEmpty {
                Label(result.note ?? String(localized: "No songs were found."), systemImage: "exclamationmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
            } else {
                resultHeader(result)
                if let note = result.note {
                    Label(note, systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                if let replaceError {
                    Label(replaceError, systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }

                HStack(spacing: AppSpacing.sm) {
                    Button {
                        save(result)
                    } label: {
                        Label(onUse == nil ? "Save Playlist" : "Use These Songs", systemImage: onUse == nil ? "plus" : "checkmark")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .liquidGlassButton(prominent: true, tint: AppTheme.accent)
                    .accessibilityIdentifier("generate-playlist-save")

                    Button {
                        Haptics.impact(.light)
                        player.play(result.songs)
                    } label: {
                        Label("Play", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .liquidGlassButton()

                    Button {
                        generate()
                    } label: {
                        Label("Regenerate", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .liquidGlassButton()
                    .disabled(generating)
                    .accessibilityLabel("Regenerate playlist")
                }

                LazyVStack(spacing: AppSpacing.sm) {
                    ForEach(result.songs.indexed) { entry in
                        songRow(entry.song)
                    }
                }
            }
        }
        .padding(AppSpacing.md)
        .intelligenceCard()
    }

    private func resultHeader(_ result: GeneratedPlaylist) -> some View {
        HStack(alignment: .top, spacing: AppSpacing.sm) {
            ZStack(alignment: .bottomTrailing) {
                coverPreview(for: result)
                    .frame(width: 96, height: 96)
                Button {
                    showPhotoPicker = true
                } label: {
                    Image(systemName: "camera.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryText)
                        .frame(width: 30, height: 30)
                        .liquidGlass(in: Circle(), interactive: true)
                        .padding(7)
                }
                .buttonStyle(.plain)
                .offset(x: 6, y: 6)
                .accessibilityLabel(customArtworkData == nil ? "Choose custom cover artwork" : "Change custom cover artwork")
            }
            VStack(alignment: .leading, spacing: 3) {
                TextField("Playlist name", text: $title)
                    .font(.headline)
                    .foregroundStyle(AppTheme.primaryText)
                if !result.summary.isEmpty {
                    Text(result.summary)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(3)
                }
                Text(countText(result.songs))
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(AppTheme.subtle)
                if result.usedFoundationModels {
                    Label("Apple Intelligence", systemImage: "apple.intelligence")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.intelligenceGradient)
                }
                if customArtworkData != nil {
                    Button("Use automatic cover", role: .destructive) {
                        customArtworkData = nil
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.plain)
                } else {
                    Text("Cover is a collage of the songs — tap the camera to use your own.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
        }
    }

    @ViewBuilder
    private func coverPreview(for result: GeneratedPlaylist) -> some View {
        if let customArtworkData, let image = UIImage(data: customArtworkData) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
        } else {
            MixCover(songs: result.songs, corner: AppRadius.md)
        }
    }

    private func songRow(_ song: Song) -> some View {
        // No track-number column: the row already carries artwork, title,
        // preview, replace, remove and the song menu, which left ~47pt for
        // the title on a 375pt phone. Order is still evident from position.
        HStack(spacing: AppSpacing.xs) {
            Artwork(url: song.thumbnailUrl)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                SubtitleLine(text: song.artist, explicit: song.isExplicit == true)
            }
            Spacer(minLength: 0)
            if replacingIds.contains(song.videoId) {
                ProgressView().controlSize(.small)
            } else {
                PreviewButton(song: song, previews: previews)
                Button {
                    Haptics.selection()
                    replace(song)
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.title3)
                        .foregroundStyle(AppTheme.subtle)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Replace \(song.title) with a similar song")
                Button {
                    Haptics.selection()
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { remove(song) }
                } label: {
                    Image(systemName: "minus.circle")
                        .font(.title3)
                        .foregroundStyle(AppTheme.subtle)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(song.title)")
            }
            SongMenu(song: song, inPlaylist: nil)
                .foregroundStyle(AppTheme.subtle)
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

    private func generate() {
        // One in-flight generation at a time: double-taps are ignored, and a stale
        // completion (after Cancel or a newer run) never overwrites the current result.
        guard request.hasContent, !generating else { return }
        promptFocused = false
        generationID += 1
        let id = generationID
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
            generating = false
            title = generated.title
            customArtworkData = nil
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { result = generated }
            Haptics.notification(generated.songs.isEmpty ? .warning : .success)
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
        guard let index = current.songs.firstIndex(where: { $0.videoId == song.videoId }) else { return }
        replacingIds.insert(song.videoId)
        replaceError = nil
        let excluded = Set(current.songs.map(\.videoId))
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
        guard var current = result else { return }
        current.songs.removeAll { $0.videoId == song.videoId }
        if current.songs.count < PlaylistGenerator.minimumSongs, !current.songs.isEmpty {
            current.note = String(localized: "Fewer than \(PlaylistGenerator.minimumSongs) songs left. Generate again for a fuller playlist.")
        }
        result = current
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
    }

    private func setArtwork(_ data: Data) {
        guard let normalized = normalizedCoverJPEG(data) else {
            errorMessage = String(localized: "The selected file isn't an image.")
            return
        }
        customArtworkData = normalized
    }

    private func save(_ generated: GeneratedPlaylist) {
        guard !generated.songs.isEmpty else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var final = generated
        final.title = trimmed.isEmpty ? (generated.title.isEmpty ? "Generated Playlist" : generated.title) : trimmed
        if let onUse {
            onUse(final)
            Haptics.notification(.success)
            dismiss()
            return
        }
        var name = final.title
        var suffix = 2
        while library.playlists.contains(where: { $0.name == name }) {
            name = "\(final.title) (\(suffix))"
            suffix += 1
        }
        let id = library.createPlaylist(name, description: final.summary.isEmpty ? nil : final.summary, songs: final.songs)
        // Generated-playlist save (slice D's single entry point): queue
        // lyric-translation preparation for the playlist's songs. Fire-and-forget
        // at the lowest priority — these are catalogue songs, not new library
        // additions — and the job no-ops for songs already prepared.
        Task(priority: .utility) {
            await LyricsTranslationManager.shared.enqueuePreparation(for: final.songs, priority: .other)
        }
        if let customArtworkData {
            do {
                try library.setPlaylistArtwork(id, imageData: customArtworkData)
            } catch {
                // The playlist itself is saved; only the custom cover failed.
                errorMessage = error.localizedDescription
            }
        }
        Haptics.notification(.success)
        dismiss()
        openRoute?(.playlist(id: id))
    }
}

private struct GenerateBackdrop: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @State private var drifting = false

    var body: some View {
        ZStack {
            AppTheme.background
            if !reduceTransparency {
                let colors = AppTheme.intelligenceColors
                let base = Color(.systemGroupedBackground)
                MeshGradient(
                    width: 3,
                    height: 3,
                    points: [
                        [0, 0], [0.5, 0], [1, 0],
                        [0, 0.5], [drifting ? 0.62 : 0.38, drifting ? 0.42 : 0.58], [1, 0.5],
                        [0, 1], [0.5, 1], [1, 1],
                    ],
                    colors: [
                        colors[0], colors[1], colors[2],
                        base, colors[2], colors[3],
                        base, base, colors[3],
                    ]
                )
                .opacity(colorScheme == .dark ? 0.22 : 0.16)
            }
        }
        .onAppear {
            guard !reduceMotion, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
            withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) { drifting = true }
        }
    }
}
