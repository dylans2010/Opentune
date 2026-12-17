import OpenTuneCore
import SwiftUI

private struct AskPromptPreset: Identifiable, Hashable {
    let id: String
    let title: String
    let icon: String
    let detailedPrompt: String
}

struct AskForMusicSheet: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.renderingPolicy) private var renderingPolicy

    @State private var intelligenceQuery = ""
    @State private var selectedPresetID: String?
    @State private var mieResult: MIEGenerationResult?
    @State private var mieSessionID: String?
    @State private var runningIntelligence = false
    @State private var stageTitle = ""
    @State private var savedPlaylistBanner: String?
    @State private var pulseIntelligence = false
    @State private var selectedTrackSet: TrackCollectionSelection?
    @FocusState private var promptFocused: Bool

    private let askPresets: [AskPromptPreset] = [
        AskPromptPreset(
            id: "late-night-drive",
            title: "Late Night Drive",
            icon: "moon.stars.fill",
            detailedPrompt: "Moody, atmospheric late-night synthwave, dark R&B, and nocturnal indie electronic with warm analog basslines, lush reverb, mid-tempo 95-110 BPM groove, and introspective vocals for a midnight highway drive"
        ),
        AskPromptPreset(
            id: "deep-focus",
            title: "Deep Focus",
            icon: "brain.head.profile",
            detailedPrompt: "Minimalist instrumental ambient, neo-classical piano, warm lo-fi downtempo beats, and subtle modular textures with steady 70-90 BPM pacing, zero jarring vocals, and spacious acoustics for deep concentration"
        ),
        AskPromptPreset(
            id: "golden-hour",
            title: "Golden Hour",
            icon: "sun.horizon.fill",
            detailedPrompt: "Warm, sun-drenched indie pop, soulful funk, and breezy yacht-rock grooves with crisp acoustic guitars, Rhodes electric piano, uplifting 100-115 BPM rhythm, and nostalgic late-afternoon summer energy"
        ),
        AskPromptPreset(
            id: "workout-surge",
            title: "Workout Surge",
            icon: "flame.fill",
            detailedPrompt: "High-octane hip-hop, driving electronic dance, and punchy alt-rock anthems with heavy sub-bass, crisp percussion, relentless 125-145 BPM tempo, and adrenaline-fueled momentum"
        ),
        AskPromptPreset(
            id: "rainy-acoustic",
            title: "Rainy Day Acoustic",
            icon: "cloud.rain.fill",
            detailedPrompt: "Intimate acoustic folk, tender singer-songwriter ballads, and stripped-back chamber indie with fingerpicked guitar, soft cello, hushed vocals, and reflective, cozy melancholic warmth"
        ),
        AskPromptPreset(
            id: "sunday-morning",
            title: "Sunday Morning",
            icon: "cup.and.saucer.fill",
            detailedPrompt: "Easygoing neo-soul, classic Motown warmth, mellow jazz-hop, and laid-back acoustic grooves with velvety horns, gentle shuffle drums, and relaxed weekend-morning optimism"
        ),
        AskPromptPreset(
            id: "indie-discovery",
            title: "Indie Discovery",
            icon: "sparkles",
            detailedPrompt: "Fresh, eclectic alternative indie, dream pop, and bedroom electronic cuts with shimmering chorus guitars, creative synth hooks, and understated, forward-looking production"
        ),
        AskPromptPreset(
            id: "after-hours-jazz",
            title: "After Hours Jazz",
            icon: "music.quarternote.3",
            detailedPrompt: "Smoky late-night jazz, cool hard bop, and modern nu-jazz with upright bass, brushed snare, expressive saxophone, and warm Rhodes chords for an intimate lounge atmosphere"
        ),
        AskPromptPreset(
            id: "new-for-me",
            title: "New For Me",
            icon: "wand.and.stars",
            detailedPrompt: "Fresh discovery tracks tailored to my taste profile, blending unfamiliar artists with familiar sonic textures, modern production, and standout melodies I haven't played yet"
        ),
        AskPromptPreset(
            id: "forgotten-favorites",
            title: "Forgotten Favorites",
            icon: "clock.arrow.trianglehead.counterclockwise.rotate.90",
            detailedPrompt: "Deep cuts and beloved tracks from my listening history that I haven't played recently, bringing back nostalgic favorites and overlooked gems"
        )
    ]

    private static let refineChips = [
        "Make it longer",
        "Fewer popular songs",
        "Calmer beginning",
        "More like the first one",
        "Undo",
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                askSheetAmbientGlow
                ScrollView {
                    askSection
                        .padding(.vertical, AppSpacing.md)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(AppTheme.background)
            .navigationTitle("Ask for Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .liquidGlassButton()
                }
            }
        }
        .presentationDetents([.medium, .large])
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
    }

    private var askSheetAmbientGlow: some View {
        ZStack {
            Circle()
                .fill(AppTheme.intelligenceGradient)
                .frame(width: 280, height: 280)
                .blur(radius: 90)
                .opacity(runningIntelligence ? 0.24 : 0.14)
                .offset(x: -90, y: -150)

            Circle()
                .fill(AppTheme.accent.opacity(0.35))
                .frame(width: 240, height: 240)
                .blur(radius: 85)
                .opacity(runningIntelligence ? 0.22 : 0.12)
                .offset(x: 110, y: 120)
        }
        .animation(.easeInOut(duration: 0.45), value: runningIntelligence)
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    private var askSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            HStack(spacing: AppSpacing.sm) {
                ZStack {
                    Circle()
                        .fill(AppTheme.intelligenceGradient.opacity(0.16))
                        .frame(width: 40, height: 40)
                        .scaleEffect(runningIntelligence && !reduceMotion && pulseIntelligence ? 1.16 : 1.0)
                        .opacity(runningIntelligence && !reduceMotion && pulseIntelligence ? 0.45 : 0.9)
                    MusicSparklesSymbol(size: 20)
                        .scaleEffect(runningIntelligence && !reduceMotion && pulseIntelligence ? 1.08 : 1.0)
                }
                .liquidGlass(in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask for Music")
                        .font(.headline)
                        .foregroundStyle(AppTheme.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    Text(mieResult == nil
                         ? "Describe a mood, artist, tempo, era, or activity"
                         : "Refine the playlist or ask for something new")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                Spacer(minLength: 0)
            }

            promptField

            if mieResult == nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    LiquidGlassContainer(spacing: AppSpacing.xs) {
                        HStack(spacing: AppSpacing.xs) {
                            ForEach(askPresets) { preset in
                                let isSelected = selectedPresetID == preset.id
                                Button {
                                    Haptics.selection()
                                    selectedPresetID = preset.id
                                    intelligenceQuery = preset.title
                                    Task { await runIntelligence(prompt: preset.detailedPrompt) }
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

            if runningIntelligence {
                askSearchingStatusView
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }

            if let result = mieResult {
                intelligenceResult(result)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            if let savedPlaylistBanner {
                Label(savedPlaylistBanner, systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.success)
                    .padding(.horizontal, AppSpacing.md)
                    .padding(.vertical, AppSpacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlass(in: Capsule(), tint: AppTheme.success.opacity(0.18))
            }
        }
        .padding(AppSpacing.md)
        .clipShape(RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous))
        .intelligenceCard()
        .padding(.horizontal)
        .onChange(of: runningIntelligence) { _, active in
            if active && !reduceMotion && renderingPolicy.animatesDecorations {
                withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                    pulseIntelligence = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.2)) {
                    pulseIntelligence = false
                }
            }
        }
    }

    private var askSearchingStatusView: some View {
        TimelineView(.periodic(from: .now, by: 0.45)) { context in
            let tick = Int(context.date.timeIntervalSinceReferenceDate / 0.45) % 4
            let dots = String(repeating: ".", count: tick)
            HStack(spacing: AppSpacing.sm) {
                MusicSparklesSymbol(size: 16)
                    .opacity(reduceMotion ? 1.0 : (tick.isMultiple(of: 2) ? 1.0 : 0.55))
                    .animation(.easeInOut(duration: 0.4), value: tick)
                Text("\(stageTitle.isEmpty ? String(localized: "Curating your music") : stageTitle)\(dots)")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
                    .monospacedDigit()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, AppSpacing.md)
            .padding(.vertical, 10)
            .liquidGlass(in: Capsule(), tint: AppTheme.accent.opacity(0.14))
        }
    }

    private var promptField: some View {
        HStack(spacing: AppSpacing.xs) {
            TextField(
                mieResult == nil
                    ? "Try “midnight synthwave drive” or “warm acoustic”"
                    : "Refine this playlist, or ask for something new",
                text: $intelligenceQuery
            )
                .textFieldStyle(.plain)
                .submitLabel(.search)
                .focused($promptFocused)
                .onChange(of: intelligenceQuery) { _, newValue in
                    if let selectedPresetID,
                       let preset = askPresets.first(where: { $0.id == selectedPresetID }),
                       preset.title != newValue {
                        self.selectedPresetID = nil
                    }
                }
                .onSubmit {
                    Task { await runIntelligence(prompt: nil) }
                }

            if runningIntelligence {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, 4)
            } else if !intelligenceQuery.isEmpty {
                Button {
                    intelligenceQuery = ""
                    selectedPresetID = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AppTheme.subtle)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear prompt")

                Button {
                    Task { await runIntelligence(prompt: nil) }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(AppTheme.textAccent)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .disabled(intelligenceQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Ask for music")
            }
        }
        .padding(.horizontal, AppSpacing.md)
        .frame(minHeight: 48)
        .liquidGlass(in: Capsule(), tint: promptFocused ? AppTheme.accent.opacity(0.14) : nil, interactive: true)
    }

    private func intelligenceResult(_ result: MIEGenerationResult) -> some View {
        let songs = result.songs
        let selectedPresetTitle = selectedPresetID.flatMap { id in askPresets.first(where: { $0.id == id })?.title }
        let fallbackTitle = selectedPresetTitle ?? intelligenceQuery.capitalized
        let title = result.title.isEmpty ? (fallbackTitle.isEmpty ? "Playlist" : fallbackTitle) : result.title
        let explanation = result.explanation.isEmpty ? result.summary : result.explanation

        return VStack(alignment: .leading, spacing: AppSpacing.md) {
            HStack(alignment: .top, spacing: AppSpacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    if !songs.isEmpty {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(AppTheme.primaryText)
                    }
                    if !explanation.isEmpty {
                        Text(explanation)
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    if !result.clarifications.isEmpty {
                        ForEach(result.clarifications, id: \.self) { note in
                            Label(note, systemImage: "questionmark.circle")
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                    if let note = result.note, !note.isEmpty {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    if result.usedFoundationModels {
                        AppleIntelligenceLabel("Apple Intelligence")
                            .padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
                if !songs.isEmpty {
                    HStack(spacing: AppSpacing.xs) {
                        Button {
                            saveResultAsPlaylist(result)
                        } label: {
                            Image(systemName: "plus")
                                .font(.body.weight(.semibold))
                                .frame(width: 44, height: 44)
                        }
                        .liquidGlassButton(prominent: false)
                        .foregroundStyle(AppTheme.primaryText)
                        .accessibilityLabel("Save as playlist")

                        Button {
                            Haptics.impact(.light)
                            player.play(songs, source: .named(String(localized: "Ask for Music"), icon: InternalSymbol.musicSparkles.name))
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.body.weight(.bold))
                                .frame(width: 44, height: 44)
                        }
                        .liquidGlassButton(prominent: true, tint: AppTheme.accent)
                        .foregroundStyle(AppTheme.onAccentGlyph)
                        .accessibilityLabel("Play \(songs.count) songs")
                    }
                }
            }

            if songs.isEmpty {
                Text("No matching tracks found. Try another mood, artist, or genre.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: AppSpacing.xs) {
                        ForEach(Self.refineChips, id: \.self) { chip in
                            Button {
                                Haptics.selection()
                                Task { await runIntelligence(prompt: chip) }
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
                            .disabled(runningIntelligence)
                        }
                    }
                }
                .scrollClipDisabled()

                VStack(spacing: AppSpacing.xs) {
                    ForEach(Array(songs.prefix(5)).indexed) { entry in
                        SongRow(song: entry.song) {
                            player.play(songs, from: entry.index, source: .named(String(localized: "Ask for Music"), icon: InternalSymbol.musicSparkles.name))
                        }
                    }
                }

                if songs.count > 5 {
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
        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
    }

    /// Routes the prompt through the MusicIntelligenceEngine. When a session is
    /// active and the text parses as a known refinement ("make it longer",
    /// "remove Drake", "undo"), it refines that session; anything else starts a
    /// fresh generation.
    private func runIntelligence(prompt override: String?) async {
        let activePresetPrompt = selectedPresetID.flatMap { id in
            askPresets.first(where: { $0.id == id })?.detailedPrompt
        }
        let rawPrompt = override ?? activePresetPrompt ?? intelligenceQuery
        let prompt = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !runningIntelligence else { return }
        promptFocused = false
        withAnimation(.easeInOut(duration: 0.2)) {
            runningIntelligence = true
            savedPlaylistBanner = nil
            stageTitle = ""
        }
        defer {
            withAnimation(.easeInOut(duration: 0.2)) {
                runningIntelligence = false
            }
        }

        let service = MusicIntelligenceService(store: library.intelligenceStore)
        do {
            var result: MIEGenerationResult
            var refined = false
            if let sessionID = mieSessionID,
               let session = await service.session(id: sessionID) {
                let refinement = MIERefinementParser.parse(prompt, session: session)
                if refinement != .unknown {
                    refined = true
                    result = try await service.refine(
                        sessionID: sessionID,
                        command: prompt,
                        progress: { stage in
                            Task { @MainActor in stageTitle = stage.title }
                        }
                    )
                } else {
                    result = try await service.generate(
                        prompt,
                        progress: { stage in
                            Task { @MainActor in stageTitle = stage.title }
                        }
                    )
                }
            } else {
                result = try await service.generate(
                    prompt,
                    progress: { stage in
                        Task { @MainActor in stageTitle = stage.title }
                    }
                )
            }
            mieSessionID = result.sessionID
            intelligenceQuery = refined ? "" : prompt
            selectedPresetID = nil
            withAnimation(.easeInOut(duration: 0.25)) { mieResult = result }
            Haptics.notification(result.songs.isEmpty ? .warning : .success)
        } catch is CancellationError {
            // User dismissed or a newer run superseded this one.
        } catch {
            mieResult = MIEGenerationResult(
                title: "",
                summary: "",
                explanation: error.localizedDescription,
                songs: [],
                intent: MIEGenerationIntent(rawPrompt: prompt),
                sessionID: mieSessionID ?? ""
            )
        }
    }

    private func saveResultAsPlaylist(_ result: MIEGenerationResult) {
        let songsToSave = result.songs
        guard !songsToSave.isEmpty else { return }
        let trimmed = intelligenceQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = trimmed.isEmpty ? "New Playlist" : trimmed.capitalized
        let name = result.title.isEmpty ? fallback : result.title
        library.createPlaylist(name, description: result.summary, songs: songsToSave)
        Haptics.notification(.success)
        savedPlaylistBanner = "Saved “\(name)” with \(songsToSave.count) songs"
    }
}
