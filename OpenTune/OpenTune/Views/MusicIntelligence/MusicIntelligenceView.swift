import OpenTuneCore
import SwiftUI

/// The unified "Ask for Music" experience: one conversational surface for
/// natural-language playlist generation and song suggestions, powered by the
/// MusicIntelligenceEngine.
struct MusicIntelligenceView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.renderingPolicy) private var renderingPolicy
    @StateObject private var viewModel = MusicIntelligenceViewModel()

    @FocusState private var promptFocused: Bool
    @State private var editableTitle = ""
    @State private var selectedTrackSet: TrackCollectionSelection?
    @State private var showPlaylistPicker = false
    @State private var lockedIds: Set<String> = []

    var body: some View {
        NavigationStack {
            ZStack {
                ambientGlow
                ScrollView {
                    content
                        .padding(.vertical, AppSpacing.md)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(AppTheme.background)
            .navigationTitle("Ask for Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .liquidGlassButton()
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(.ultraThinMaterial)
        .sheet(item: $selectedTrackSet) { selection in
            NavigationStack {
                TrackCollectionDetailView(
                    title: selection.title,
                    subtitle: selection.subtitle,
                    songs: selection.songs
                )
            }
        }
        .sheet(isPresented: $showPlaylistPicker) {
            MIEAddToPlaylistSheet(songs: viewModel.result?.songs ?? [])
        }
        .onAppear {
            viewModel.configure(store: library.intelligenceStore)
        }
        .onChange(of: viewModel.result?.sessionID) { _, _ in
            editableTitle = viewModel.result?.title ?? ""
            lockedIds = []
        }
        .alert("Something Went Wrong", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    // MARK: - Layout

    private var content: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            header
            promptField
            tuneRow
            if viewModel.showTunePanel {
                tunePanel
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if viewModel.isGenerating {
                MIEGenerationProgressView(stage: viewModel.stage)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }

            if let result = viewModel.result {
                playlistPreview(result)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else if !viewModel.isGenerating {
                historySection
            }

            if let banner = viewModel.savedBanner {
                Label(banner, systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.success)
                    .padding(.horizontal, AppSpacing.md)
                    .padding(.vertical, AppSpacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlass(in: Capsule(), tint: AppTheme.success.opacity(0.18))
            }
        }
        .padding(.horizontal)
        .animation(.easeInOut(duration: 0.25), value: viewModel.isGenerating)
        .animation(.easeInOut(duration: 0.25), value: viewModel.result?.sessionID)
    }

    private var ambientGlow: some View {
        ZStack {
            Circle()
                .fill(AppTheme.intelligenceGradient)
                .frame(width: 300, height: 300)
                .blur(radius: 100)
                .opacity(viewModel.isGenerating ? 0.26 : 0.15)
                .offset(x: -100, y: -160)
            Circle()
                .fill(AppTheme.accent.opacity(0.35))
                .frame(width: 260, height: 260)
                .blur(radius: 90)
                .opacity(viewModel.isGenerating ? 0.24 : 0.12)
                .offset(x: 120, y: 140)
        }
        .animation(.easeInOut(duration: 0.5), value: viewModel.isGenerating)
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(spacing: AppSpacing.sm) {
            ZStack {
                Circle()
                    .fill(AppTheme.intelligenceGradient.opacity(0.16))
                    .frame(width: 44, height: 44)
                    .scaleEffect(viewModel.isGenerating && !reduceMotion ? 1.14 : 1.0)
                    .opacity(viewModel.isGenerating && !reduceMotion ? 0.4 : 0.9)
                    .animation(
                        viewModel.isGenerating && !reduceMotion && renderingPolicy.animatesDecorations
                            ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true)
                            : .default,
                        value: viewModel.isGenerating
                    )
                MusicSparklesSymbol(size: 22)
            }
            .liquidGlass(in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text("Ask for Music")
                    .font(.headline)
                    .foregroundStyle(AppTheme.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Text(viewModel.result == nil
                     ? "Describe a mood, artist, or moment — or tap a suggestion"
                     : "Refine it, swap tracks, or ask for something new")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, AppSpacing.xs)
    }

    private var promptField: some View {
        HStack(spacing: AppSpacing.xs) {
            TextField(
                viewModel.result == nil
                    ? "Try “Drake featuring PartyNextDoor” or “’90s workout mix”"
                    : "Refine: “make it longer”, “remove Drake”, “more acoustic”…",
                text: $viewModel.query,
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .lineLimit(1...3)
            .focused($promptFocused)
            .onSubmit { Task { await viewModel.submit() } }
            .onChange(of: viewModel.query) { _, newValue in
                if let id = viewModel.selectedPresetID,
                   let preset = MusicIntelligenceViewModel.presets.first(where: { $0.id == id }),
                   preset.title != newValue {
                    viewModel.selectedPresetID = nil
                }
            }

            if viewModel.isGenerating {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button {
                    Task { await viewModel.submit() }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(AppTheme.textAccent)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && viewModel.activeFilterCount == 0)
                .accessibilityLabel("Generate")
            }
        }
        .padding(.horizontal, AppSpacing.md)
        .frame(minHeight: 48)
        .liquidGlass(in: Capsule(), tint: promptFocused ? AppTheme.accent.opacity(0.14) : nil, interactive: true)
    }

    private var tuneRow: some View {
        Button {
            Haptics.selection()
            withAnimation(.easeInOut(duration: 0.2)) { viewModel.showTunePanel.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                    .font(.caption.weight(.semibold))
                Text("Tune")
                    .font(.subheadline.weight(.semibold))
                if viewModel.activeFilterCount > 0 {
                    Text("\(viewModel.activeFilterCount)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(AppTheme.onAccentGlyph)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AppTheme.accent, in: Capsule())
                }
                Spacer(minLength: 0)
                Image(systemName: viewModel.showTunePanel ? "chevron.up" : "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(AppTheme.subtle)
            }
            .foregroundStyle(AppTheme.primaryText)
            .padding(.horizontal, AppSpacing.md)
            .padding(.vertical, 10)
            .frame(minHeight: 40)
            .liquidGlass(in: Capsule(), interactive: true)
        }
        .buttonStyle(.plain)
    }

    private var tunePanel: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            tuneChipGroup("Genre", options: MusicIntelligenceViewModel.genreOptions, selection: $viewModel.genres)
            tuneChipGroup("Mood", options: MusicIntelligenceViewModel.moodOptions, selection: $viewModel.moods)
            tuneChipGroup("Language", options: MusicIntelligenceViewModel.languageOptions, selection: $viewModel.languages)
            tuneChipGroup("Era", options: MusicIntelligenceViewModel.eraOptions, selection: $viewModel.eras)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AppSpacing.xs) {
                    ForEach(MusicIntelligenceViewModel.activityOptions, id: \.self) { option in
                        tuneChip(option, isOn: viewModel.activity == option) {
                            viewModel.activity = viewModel.activity == option ? nil : option
                        }
                    }
                }
            }
            .scrollClipDisabled()

            HStack(spacing: AppSpacing.xs) {
                tunePicker("Songs From", options: PlaylistGenerationRequest.Scope.allCases, selection: $viewModel.scope) {
                    MusicIntelligenceViewModel.scopeName($0)
                }
                tunePicker("Length", options: PlaylistGenerationRequest.Length.allCases, selection: $viewModel.length) {
                    MusicIntelligenceViewModel.lengthName($0)
                }
                Button {
                    Haptics.selection()
                    viewModel.allowExplicit.toggle()
                } label: {
                    Label("Explicit", systemImage: viewModel.allowExplicit ? "checkmark.circle.fill" : "circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(viewModel.allowExplicit ? AppTheme.textAccent : AppTheme.subtle)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(minHeight: 34)
                        .liquidGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(AppSpacing.md)
        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
    }

    private func tuneChipGroup(_ title: String, options: [String], selection: Binding<[String]>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.subtle)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AppSpacing.xs) {
                    ForEach(options, id: \.self) { option in
                        tuneChip(option, isOn: selection.wrappedValue.contains(option)) {
                            Haptics.selection()
                            if let index = selection.wrappedValue.firstIndex(of: option) {
                                selection.wrappedValue.remove(at: index)
                            } else {
                                selection.wrappedValue.append(option)
                            }
                        }
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    private func tuneChip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(LocalizedStringKey(title))
                .font(.caption.weight(.semibold))
                .foregroundStyle(isOn ? AppTheme.textAccent : AppTheme.primaryText)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(minHeight: 32)
                .liquidGlass(in: Capsule(), tint: isOn ? AppTheme.accent.opacity(0.28) : nil, interactive: true)
        }
        .buttonStyle(.plain)
    }

    private func tunePicker<Option: Hashable>(
        _ title: LocalizedStringKey,
        options: [Option],
        selection: Binding<Option>,
        name: @escaping (Option) -> String
    ) -> some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button(name(option)) { selection.wrappedValue = option }
            }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                Text(name(selection.wrappedValue))
                    .fontWeight(.semibold)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.bold))
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(AppTheme.primaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 34)
            .liquidGlass(in: Capsule(), interactive: true)
        }
    }

    // MARK: - Presets & history

    @ViewBuilder
    private var presetSection: some View {
        if viewModel.result == nil {
            ScrollView(.horizontal, showsIndicators: false) {
                LiquidGlassContainer(spacing: AppSpacing.xs) {
                    HStack(spacing: AppSpacing.xs) {
                        ForEach(MusicIntelligenceViewModel.presets) { preset in
                            let isSelected = viewModel.selectedPresetID == preset.id
                            Button {
                                Haptics.selection()
                                viewModel.selectedPresetID = preset.id
                                viewModel.query = preset.title
                                Task { await viewModel.submit() }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: preset.icon)
                                        .font(.caption.weight(.semibold))
                                    Text(preset.title)
                                        .font(.subheadline.weight(.semibold))
                                }
                                .foregroundStyle(isSelected ? AppTheme.textAccent : AppTheme.primaryText)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .frame(minHeight: 40)
                                .liquidGlass(
                                    in: Capsule(),
                                    tint: isSelected ? AppTheme.accent.opacity(0.28) : nil,
                                    interactive: true
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    @ViewBuilder
    private var historySection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            presetSection

            if !viewModel.recentSessions.isEmpty {
                Text("Recent")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.subtle)
                    .padding(.top, AppSpacing.xs)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: AppSpacing.xs) {
                        ForEach(Array(viewModel.recentSessions.enumerated()), id: \.offset) { _, session in
                            MIEHistoryCard(session: session) {
                                Task { await viewModel.loadSession(session) }
                            }
                        }
                    }
                }
                .scrollClipDisabled()
            }
        }
    }

    // MARK: - Playlist preview

    private func playlistPreview(_ result: MIEGenerationResult) -> some View {
        let songs = result.songs
        let title = editableTitle.isEmpty ? (result.title.isEmpty ? "Playlist" : result.title) : editableTitle
        let explanation = result.explanation.isEmpty ? result.summary : result.explanation
        let totalMs = songs.reduce(Int64(0)) { $0 + $1.durationMs }
        let durationText = totalMs > 0 ? formatTime(Double(totalMs) / 1000) : ""

        return VStack(alignment: .leading, spacing: AppSpacing.md) {
            HStack(alignment: .top, spacing: AppSpacing.md) {
                MixCover(songs: songs, corner: AppRadius.md)
                    .frame(width: 84, height: 84)

                VStack(alignment: .leading, spacing: 4) {
                    TextField("Playlist title", text: $editableTitle)
                        .font(.headline)
                        .foregroundStyle(AppTheme.primaryText)
                        .onSubmit { savePlaylist(result, title: title) }

                    if !explanation.isEmpty {
                        Text(explanation)
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                            .lineLimit(3)
                    }
                    if !result.clarifications.isEmpty {
                        ForEach(result.clarifications.prefix(2), id: \.self) { note in
                            Label(note, systemImage: "questionmark.circle")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.subtle)
                                .lineLimit(2)
                        }
                    }
                    if let note = result.note, !note.isEmpty {
                        Text(note)
                            .font(.caption2)
                            .foregroundStyle(AppTheme.subtle)
                            .lineLimit(2)
                    }

                    HStack(spacing: AppSpacing.xs) {
                        Text("\(songs.count) songs")
                        if !durationText.isEmpty {
                            Text("·")
                            Text(durationText)
                        }
                        if result.usedFoundationModels {
                            AppleIntelligenceLabel("Apple Intelligence")
                        }
                    }
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(AppTheme.subtle)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AppSpacing.xs) {
                    actionChip("Play", systemImage: "play.fill", prominent: true) {
                        Haptics.impact(.light)
                        viewModel.recordKitSelections(songs)
                        player.play(songs, source: .named(String(localized: "Ask for Music"), icon: InternalSymbol.musicSparkles.name))
                    }
                    actionChip("Queue", systemImage: "text.badge.plus") {
                        player.addToQueue(songs)
                        viewModel.savedBanner = String(localized: "Added \(songs.count) songs to your queue")
                        Haptics.selection()
                    }
                    actionChip("Save", systemImage: "plus") {
                        savePlaylist(result, title: title)
                    }
                    actionChip("Add to Playlist", systemImage: "music.note.list") {
                        showPlaylistPicker = true
                    }
                    if viewModel.canUndo {
                        actionChip("Undo", systemImage: "arrow.uturn.backward") {
                            Task { await viewModel.undo() }
                        }
                    }
                }
            }
            .scrollClipDisabled()

            if !songs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: AppSpacing.xs) {
                        ForEach(MusicIntelligenceViewModel.refineChips, id: \.self) { chip in
                            Button {
                                Haptics.selection()
                                Task { await viewModel.applyRefineChip(chip) }
                            } label: {
                                Text(chip)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.primaryText)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .frame(minHeight: 32)
                                    .liquidGlass(in: Capsule(), interactive: true)
                            }
                            .buttonStyle(.plain)
                            .disabled(viewModel.isGenerating)
                        }
                    }
                }
                .scrollClipDisabled()
            }

            if songs.isEmpty {
                Text(result.note ?? String(localized: "No songs were found. Try another mood, artist, or genre."))
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            } else {
                LazyVStack(spacing: AppSpacing.xs) {
                    ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                        MIETrackRow(
                            song: song,
                            index: index,
                            isLocked: lockedIds.contains(song.videoId),
                            onPlay: {
                                player.play(songs, from: index, source: .named(title, icon: InternalSymbol.musicSparkles.name))
                            },
                            onToggleLock: {
                                Task {
                                    await viewModel.toggleLock(song)
                                    lockedIds = await lockedIdSet()
                                }
                            },
                            onRemove: { Task { await viewModel.remove(song) } },
                            onReplace: { Task { await viewModel.replace(song) } },
                            onFeedback: { kind in
                                Task { await viewModel.recordFeedback(kind, for: song) }
                            },
                            onPlayNext: { player.playNext(song) },
                            onAddToQueue: { player.addToQueue(song) }
                        )
                    }
                }

                if songs.count > 8 {
                    Button {
                        selectedTrackSet = TrackCollectionSelection(
                            title: title,
                            subtitle: explanation,
                            songs: songs
                        )
                    } label: {
                        HStack {
                            Text("See all \(songs.count) tracks")
                            Spacer()
                            Image(systemName: "chevron.forward")
                                .font(.caption.weight(.semibold))
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textAccent)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(AppSpacing.md)
        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous))
    }

    private func actionChip(_ title: LocalizedStringKey, systemImage: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(prominent ? AppTheme.onAccentGlyph : AppTheme.primaryText)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(minHeight: 34)
                .liquidGlass(in: Capsule(), tint: prominent ? AppTheme.accent : nil, interactive: true)
        }
        .buttonStyle(.plain)
    }

    private func savePlaylist(_ result: MIEGenerationResult, title: String) {
        let songs = result.songs
        guard !songs.isEmpty else { return }
        viewModel.recordKitSelections(songs)
        let name = title.isEmpty ? (result.title.isEmpty ? "Playlist" : result.title) : title
        library.createPlaylist(name, description: result.summary, songs: songs)
        Haptics.notification(.success)
        viewModel.savedBanner = "Saved “\(name)” with \(songs.count) songs"
    }

    private func lockedIdSet() async -> Set<String> {
        guard let session = await viewModelSession() else { return [] }
        let locked = await session.lockedTracks.map(\.song.videoId)
        return Set(locked)
    }

    private func viewModelSession() async -> MIEGenerationSession? {
        guard let sessionID = viewModel.result?.sessionID else { return nil }
        return await MIESessionStore.shared.session(id: sessionID)
    }
}

// MARK: - Progress

/// Stage-accurate generation progress: the bar tracks real pipeline stages,
/// not a timer.
private struct MIEGenerationProgressView: View {
    let stage: MIEStage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            MusicSparklesSymbol(size: 18)
                .symbolEffect(.pulse, isActive: !reduceMotion)
            VStack(alignment: .leading, spacing: 6) {
                Text(stage?.title ?? String(localized: "Getting started…"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
                ProgressView(value: stage?.progress ?? 0.02)
                    .tint(AppTheme.accent)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, AppSpacing.sm)
        .liquidGlass(in: Capsule(), tint: AppTheme.accent.opacity(0.14))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Generating playlist")
        .accessibilityValue(stage?.title ?? "")
    }
}

// MARK: - Track row

private struct MIETrackRow: View {
    let song: Song
    let index: Int
    let isLocked: Bool
    let onPlay: () -> Void
    let onToggleLock: () -> Void
    let onRemove: () -> Void
    let onReplace: () -> Void
    let onFeedback: (MIEFeedbackManager.Kind) -> Void
    let onPlayNext: () -> Void
    let onAddToQueue: () -> Void

    var body: some View {
        HStack(spacing: AppSpacing.xs) {
            SongRow(song: song, number: index + 1, onTap: onPlay)

            Menu {
                Button(action: onPlayNext) { Label("Play Next", systemImage: "text.insert") }
                Button(action: onAddToQueue) { Label("Add to Queue", systemImage: "text.badge.plus") }
                Divider()
                Button(action: onToggleLock) {
                    Label(isLocked ? "Unlock Track" : "Lock Track", systemImage: isLocked ? "lock.open" : "lock")
                }
                Button(action: onReplace) { Label("Replace with Similar", systemImage: "arrow.triangle.2.circlepath") }
                Divider()
                Button(role: .destructive, action: onRemove) {
                    Label("Remove from Playlist", systemImage: "minus.circle")
                }
                Menu("Report") {
                    ForEach(MIETrackRow.feedbackKinds, id: \.self) { kind in
                        Button(kind.title) { onFeedback(kind) }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(AppTheme.subtle)
                    .frame(width: 34, height: 44)
                    .contentShape(Rectangle())
            }
        }
        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
    }

    private static let feedbackKinds: [MIEFeedbackManager.Kind] = [
        .wrongArtist, .wrongGenre, .wrongMood, .wrongLanguage, .wrongFeaturedArtist,
        .doesNotMatchPrompt, .alreadyHeard, .notInterested,
    ]
}

private extension MIEFeedbackManager.Kind {
    var title: String {
        switch self {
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
}

// MARK: - History card

private struct MIEHistoryCard: View {
    let session: MIEGenerationSession
    let onTap: () -> Void
    @State private var title = ""
    @State private var count = 0

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title.isEmpty ? "Playlist" : title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                Text("\(count) songs")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.subtle)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(width: 150, alignment: .leading)
            .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous), interactive: true)
        }
        .buttonStyle(.plain)
        .task {
            title = await session.title
            count = await session.songs.count
        }
    }
}

// MARK: - Add to playlist sheet

private struct MIEAddToPlaylistSheet: View {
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
                ForEach(library.playlists) { playlist in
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
