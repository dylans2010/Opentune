import OpenTuneCore
import SwiftUI

/// Compact DJ configuration and session control view: steers the automatic queue via
/// natural-language instructions, manages the active session, and previews upcoming picks.
/// Generation never touches the song that's playing — it only replaces or extends the
/// automatic queue behind it.
struct DJView: View {
    @ObservedObject private var session = DJSession.shared
    @ObservedObject private var voiceProfileManager = DJVoiceProfileManager.shared
    @ObservedObject private var voiceCoordinator = DJVoicePlaybackCoordinator.shared
    @PlayerHandle private var player
    @Environment(\.openRoute) private var openRoute
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var instructionFocused: Bool
    @State private var instruction = ""
    @State private var savedPlaylistID: String?
    @State private var showPersonalization = false
    @State private var showingCustomizeVoice = false
    @State private var draftPreferences = DJPreferences.default
    @State private var explanation: String?
    /// Mirrors SongRow's artwork width so the reason/thumbs row under each upcoming
    /// song stays aligned with the song text at every Dynamic Type size.
    @ScaledMetric(relativeTo: .body) private var upcomingIndent: CGFloat = 50

    private static let suggestions = [
        "Play something energetic",
        "More music like this",
        "Songs I haven't heard recently",
        "Give me a late-night mix",
        "Switch to Latin music",
        "Something completely different",
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                if session.hasRestorableSession {
                    restoreBanner
                }
                modeStrip
                directionHeader
                voiceCard
                if let message = session.message {
                    messageBanner(message)
                }
                sessionControls
                personalizationCard
                instructionCard
                if session.isActive {
                    upcomingSection
                    currentFeedbackCard
                    sessionActions
                } else if !session.isGenerating {
                    aboutCard
                }
            }
            .padding(.horizontal, AppSpacing.md)
            .padding(.vertical, AppSpacing.md)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .bottomScrollClearance()
        .navigationTitle("DJ")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Regenerate Upcoming", systemImage: "arrow.triangle.2.circlepath") { session.regenerate() }
                        .disabled(!session.isActive || session.isGenerating)
                    Button("Back to For You", systemImage: "person.crop.circle") { session.resetDirection() }
                        .disabled(session.direction.intent.isOpen || session.isGenerating)
                    Button("Save Session as Playlist", systemImage: "text.badge.plus") { save() }
                        .disabled(!session.canSave)
                    Toggle("Explain Picks", systemImage: "text.bubble", isOn: $session.showsExplanations)
                    if session.isActive {
                        Divider()
                        Button("Stop DJ", systemImage: "stop.circle", role: .destructive) { session.stop() }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("DJ options")
            }
        }
        .task {
            session.restoreIfNeeded()
            draftPreferences = session.preferences
        }
        .sheet(isPresented: $showingCustomizeVoice) {
            NavigationStack {
                DJCustomizeVoiceView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showingCustomizeVoice = false }
                        }
                    }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: session.isActive)
    }

    // MARK: - DJ Voice

    /// Compact voice strip: active profile, voice and personality, the live
    /// speaking indicator, and the controls that belong in the DJ view.
    /// Everything else lives in Customize Voice.
    private var voiceCard: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.sm) {
                DJVoiceSpeakingIndicator()
                VStack(alignment: .leading, spacing: 2) {
                    Text(voiceProfileManager.activeProfile.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(1)
                    Text("\(activeVoiceName) · \(voiceProfileManager.activeProfile.personality.title)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("DJ voice: \(voiceProfileManager.activeProfile.name), \(activeVoiceName), \(voiceProfileManager.activeProfile.personality.title)")
                Spacer(minLength: 0)
                Button {
                    voiceCoordinator.setMuted(!voiceCoordinator.isMuted)
                } label: {
                    Image(systemName: voiceCoordinator.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.body)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(voiceCoordinator.isMuted ? "Unmute DJ voice" : "Mute DJ voice")
            }

            HStack(spacing: AppSpacing.xs) {
                Button {
                    showingCustomizeVoice = true
                } label: {
                    Label("Customize Voice", systemImage: "waveform")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)

                if voiceCoordinator.voiceState == .speaking
                    || voiceCoordinator.voiceState == .generating
                    || voiceCoordinator.voiceState == .preparing {
                    Button {
                        voiceCoordinator.stopPreview()
                    } label: {
                        Label("Stop Preview", systemImage: "stop.fill")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                } else {
                    Button {
                        Task { await voiceCoordinator.preview(text: DJVoiceScriptGenerator.defaultPreviewScript(language: voiceProfileManager.activeProfile.language)) }
                    } label: {
                        Label("Quick Preview", systemImage: "play.fill")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                }

                Button {
                    voiceCoordinator.skipCommentary()
                } label: {
                    Label("Skip", systemImage: "forward.end.fill")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .disabled(voiceCoordinator.voiceState != .speaking)
                .accessibilityLabel("Skip commentary")
            }
        }
        .padding(AppSpacing.md)
        .intelligenceCard()
    }

    private var activeVoiceName: String {
        let voiceId = voiceProfileManager.activeProfile.voiceId
        return DJVoiceCatalog.entry(for: voiceId)?.displayName ?? voiceId
    }

    // MARK: - Restore

    private var restoreBanner: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            HStack(spacing: AppSpacing.xs) {
                Image(systemName: "arrow.counterclockwise")
                    .foregroundStyle(AppTheme.textAccent)
                Text("Continue your last session?")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                Spacer(minLength: 0)
                Button {
                    session.dismissRestoredSession()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.subtle)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss saved session")
            }
            if let direction = session.restorableDirection {
                Text("\(direction.title) · \(session.restorablePicks.count) \(session.restorablePicks.count == 1 ? "song" : "songs") still queued")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
                    .lineLimit(2)
            }
            Button {
                Haptics.impact(.light)
                session.resumeRestoredSession()
            } label: {
                Label("Resume Session", systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .liquidGlassButton(prominent: true, tint: AppTheme.accent)
        }
        .padding(AppSpacing.md)
        .intelligenceCard()
    }

    // MARK: - Modes

    private var modeStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppSpacing.xs) {
                ForEach(DJListeningMode.allCases) { mode in
                    Button {
                        Haptics.selection()
                        explanation = nil
                        session.setMode(mode)
                    } label: {
                        Label(mode.title, systemImage: mode.systemImage)
                            .font(.caption.weight(.semibold))
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(session.mode == mode ? AppTheme.accent : AppTheme.primaryText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                session.mode == mode ? AppTheme.accent.opacity(0.16) : Color.primary.opacity(0.06),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(session.mode == mode ? [.isSelected] : [])
                }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }

    // MARK: - Direction Header

    private var directionHeader: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            HStack(spacing: AppSpacing.sm) {
                IntelligenceSymbol(size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.direction.title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    if !session.direction.detail.isEmpty {
                        Text(session.direction.detail)
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.subtle)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                if session.isActive {
                    Text("Active")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(AppTheme.textAccent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(AppTheme.accent.opacity(0.14), in: Capsule())
                }
            }

            if !directionTags.isEmpty {
                CentredFlowLayout(spacing: AppSpacing.xs) {
                    ForEach(directionTags, id: \.self) { tag in
                        Text(tag)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.textAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(AppTheme.accent.opacity(0.12), in: Capsule())
                    }
                }
            }

            if session.direction.usedModel {
                Label("Apple Intelligence", systemImage: "apple.intelligence")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.intelligenceGradient)
            }

            if session.isGenerating {
                HStack(spacing: AppSpacing.xs) {
                    ProgressView().controlSize(.small)
                    Text("Finding what's next…")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                .accessibilityLabel("DJ is finding what's next")
            }
        }
        .padding(AppSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .intelligenceCard()
    }

    private var directionTags: [String] {
        let intent = session.direction.intent
        var tags: [String] = []
        if let mood = intent.mood { tags.append(mood.title) }
        tags += intent.genres.prefix(2)
        if let decade = intent.decade { tags.append("\(decade)s") }
        tags += intent.artists.prefix(2)
        return tags
    }

    // MARK: - Message

    private func messageBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: AppSpacing.sm) {
            Image(systemName: "info.circle")
                .foregroundStyle(AppTheme.textAccent)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(AppTheme.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if !session.isGenerating {
                Button("Try Again") {
                    Haptics.impact(.light)
                    session.regenerate()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.textAccent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
                .accessibilityLabel("Try generating again")
            }
        }
        .padding(AppSpacing.md)
        .intelligenceCard()
    }

    // MARK: - Instruction composer

    private var instructionCard: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.xs) {
                IntelligenceSymbol(size: 18)
                TextField("Tell the DJ where to go next", text: $instruction)
                    .textFieldStyle(.plain)
                    .submitLabel(.send)
                    .focused($instructionFocused)
                    .onSubmit(send)
                if !instruction.isEmpty {
                    Button(action: send) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                            .foregroundStyle(AppTheme.textAccent)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .disabled(instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Send instruction")
                }
            }
            .padding(.horizontal, AppSpacing.md)
            .frame(minHeight: 46)
            .background(Color.primary.opacity(0.06), in: Capsule())

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AppSpacing.xs) {
                    ForEach(Self.suggestions, id: \.self) { suggestion in
                        FilterChip(title: suggestion, isSelected: false) {
                            instructionFocused = false
                            session.instruct(suggestion)
                        }
                    }
                }
            }
            .scrollClipDisabled()
        }
        .padding(AppSpacing.md)
        .intelligenceCard()
    }

    // MARK: - Feedback on the current song

    private var currentFeedbackCard: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            if let song = player.current {
                HStack(alignment: .center, spacing: AppSpacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.primaryText)
                            .lineLimit(1)
                        Text(song.artist)
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button {
                        Haptics.impact(.light)
                        explanation = session.explanation(for: song)
                            ?? "This song was already playing when the session started."
                    } label: {
                        Image(systemName: "questionmark.circle")
                            .font(.body)
                            .frame(width: 38, height: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Explain this recommendation")
                    Button {
                        Haptics.impact(.light)
                        session.more(like: song)
                    } label: {
                        Image(systemName: "hand.thumbsup")
                            .font(.body)
                            .frame(width: 38, height: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("More like this")
                    Button {
                        Haptics.impact(.light)
                        session.less(like: song)
                    } label: {
                        Image(systemName: "hand.thumbsdown")
                            .font(.body)
                            .frame(width: 38, height: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Less like this")
                    Menu {
                        Button("Not This Song", systemImage: "xmark.circle") { session.notThisSong(song) }
                        Button("Avoid This Artist", systemImage: "person.slash") { session.avoidArtist(song) }
                        Divider()
                        Menu("Change Mood", systemImage: "face.smiling") {
                            ForEach(MoodStationKind.allCases) { mood in
                                Button(mood.title) { session.changeMood(mood) }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.body)
                            .frame(width: 38, height: 38)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("More feedback options")
                }
            }
            if let explanation {
                HStack(alignment: .top, spacing: AppSpacing.xs) {
                    Image(systemName: "sparkles")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textAccent)
                    Text(explanation)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button {
                        self.explanation = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss explanation")
                }
            }
        }
        .padding(AppSpacing.sm)
        .intelligenceCard()
    }

    // MARK: - Personalization

    private var personalizationCard: some View {
        DisclosureGroup(isExpanded: $showPersonalization) {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Familiar or new")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.primaryText)
                        Spacer(minLength: 0)
                        Text(draftPreferences.familiarity < 0.4 ? "More discovery" : draftPreferences.familiarity > 0.7 ? "More familiar" : "Balanced")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    Slider(value: $draftPreferences.familiarity, in: 0...1)
                        .accessibilityLabel("Familiar or new music")
                }
                Picker("Artist variety", selection: $draftPreferences.artistDiversity) {
                    Text("Low").tag(1)
                    Text("Balanced").tag(2)
                    Text("High").tag(3)
                    Text("Maximum").tag(4)
                }
                .pickerStyle(.menu)
                Picker("Genre variety", selection: $draftPreferences.genreDiversity) {
                    ForEach(DJGenreDiversity.allCases) { value in Text(value.title).tag(value) }
                }
                .pickerStyle(.menu)
                Picker("Repeats", selection: $draftPreferences.repetition) {
                    ForEach(DJRepetitionPreference.allCases) { value in Text(value.title).tag(value) }
                }
                .pickerStyle(.menu)
                Picker("Language", selection: languageBinding) {
                    Text("Any language").tag("")
                    ForEach(Self.languages, id: \.code) { language in
                        Text(language.name).tag(language.code)
                    }
                }
                .pickerStyle(.menu)
                Toggle("Allow explicit tracks", isOn: $draftPreferences.allowExplicit)
                Text("Language steering uses on-device recognition of song and artist text; songs it cannot recognise are left unfiltered.")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.subtle)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    session.updatePreferences(draftPreferences)
                    Haptics.impact(.light)
                } label: {
                    Text("Apply to this Session")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .disabled(draftPreferences == session.preferences)
            }
            .padding(.top, AppSpacing.xs)
        } label: {
            Label("Personalization", systemImage: "slider.horizontal.3")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.primaryText)
        }
        .tint(AppTheme.textAccent)
        .padding(AppSpacing.md)
        .intelligenceCard()
    }

    private static let languages: [(code: String, name: String)] = [
        ("es", "Spanish"), ("fr", "French"), ("de", "German"), ("pt", "Portuguese"),
        ("it", "Italian"), ("ja", "Japanese"), ("ko", "Korean"), ("hi", "Hindi"),
    ]

    private var languageBinding: Binding<String> {
        Binding(
            get: { draftPreferences.languages.first ?? "" },
            set: { draftPreferences.languages = $0.isEmpty ? [] : [$0] }
        )
    }

    // MARK: - Session actions

    private var feedbackSummary: String? {
        let feedback = session.feedback
        var parts: [String] = []
        if !feedback.likedSongIds.isEmpty { parts.append("\(feedback.likedSongIds.count) liked") }
        if !feedback.dislikedSongIds.isEmpty { parts.append("\(feedback.dislikedSongIds.count) less like this") }
        if !feedback.rejectedSongIds.isEmpty { parts.append("\(feedback.rejectedSongIds.count) not this song") }
        if !feedback.avoidedArtistKeys.isEmpty {
            parts.append("\(feedback.avoidedArtistKeys.count) artist\(feedback.avoidedArtistKeys.count == 1 ? "" : "s") avoided")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var sessionActions: some View {
        VStack(spacing: AppSpacing.xs) {
            if let feedbackSummary = feedbackSummary {
                HStack(alignment: .firstTextBaseline, spacing: AppSpacing.xs) {
                    Image(systemName: "hand.thumbsup")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textAccent)
                    Text(feedbackSummary)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("DJ feedback: \(feedbackSummary)")
            }

            Button {
                save()
            } label: {
                Label(savedPlaylistID == nil ? "Save Session as Playlist" : "Saved to Playlists", systemImage: savedPlaylistID == nil ? "text.badge.plus" : "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .disabled(!session.canSave)

            HStack(spacing: AppSpacing.xs) {
                Button {
                    session.refreshQueue()
                } label: {
                    Label("Refresh Queue", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .disabled(session.isGenerating)

                Button(role: .destructive) {
                    session.stop()
                } label: {
                    Label("End DJ", systemImage: "stop.fill")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }

            Button(role: .destructive) {
                session.resetPersonalization()
            } label: {
                Text("Reset DJ Feedback")
                    .font(.caption)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.plain)
            .foregroundStyle(AppTheme.subtle)
        }
        .padding(AppSpacing.md)
        .intelligenceCard()
    }

    // MARK: - Session controls

    private var sessionControls: some View {
        HStack(spacing: AppSpacing.sm) {
            Button {
                Haptics.impact(.light)
                if session.isActive { session.regenerate() } else { session.start() }
            } label: {
                HStack(spacing: AppSpacing.xs) {
                    if session.isGenerating {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: session.isActive ? "arrow.triangle.2.circlepath" : "play.fill")
                    }
                    Text(session.isActive ? "Regenerate" : "Start DJ")
                }
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 28)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(session.isGenerating)

            if session.isActive {
                Button(role: .destructive) {
                    Haptics.impact(.light)
                    session.stop()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.body.weight(.semibold))
                        .frame(minWidth: 28, minHeight: 28)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .accessibilityLabel("Stop DJ")
            }

            Button {
                save()
            } label: {
                Image(systemName: savedPlaylistID == nil ? "text.badge.plus" : "checkmark")
                    .font(.body.weight(.semibold))
                    .frame(minWidth: 28, minHeight: 28)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .disabled(!session.canSave)
            .accessibilityLabel(savedPlaylistID == nil ? "Save session as playlist" : "Saved to playlists")
        }
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity)
    }

    // MARK: - About (idle state)

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("How DJ works")
                .font(.headline)
                .foregroundStyle(AppTheme.primaryText)
                .accessibilityAddTraits(.isHeader)
            Text("DJ learns from your Music Memory and builds a continuous queue from real songs in the catalogue and your library. Steer it in plain language any time — the song that's playing never stops while the DJ finds what's next.")
                .font(.subheadline)
                .foregroundStyle(AppTheme.subtle)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(AppSpacing.md)
        .intelligenceCard()
    }

    // MARK: - Up Next

    private var upcomingSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack {
                Text("Up Next")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(AppTheme.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Text(songCount(session.upcoming.count))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.subtle)
            }
            .padding(.horizontal, AppSpacing.xs)

            if session.upcoming.isEmpty {
                Text(session.isGenerating ? "Finding what's next…" : "Nothing queued yet.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
                    .padding(AppSpacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .intelligenceCard()
            } else {
                VStack(spacing: 2) {
                    ForEach(session.upcoming.indexed) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            SongRow(song: entry.song) {
                                player.jump(to: player.index + 1 + entry.index)
                            }
                            HStack(spacing: AppSpacing.xs) {
                                if session.isNew(entry.song) {
                                    Text("New")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(AppTheme.textAccent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(AppTheme.accent.opacity(0.12), in: Capsule())
                                }
                                if session.showsExplanations, let reason = session.reason(for: entry.song) {
                                    Text(reason.text)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                        .lineLimit(2)
                                        .accessibilityLabel("Why: \(reason.text)")
                                }
                                Spacer(minLength: AppSpacing.xs)
                                Button {
                                    session.more(like: entry.song)
                                } label: {
                                    Image(systemName: "hand.thumbsup")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("More like \(entry.song.title)")
                                Button {
                                    session.less(like: entry.song)
                                } label: {
                                    Image(systemName: "hand.thumbsdown")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Less like \(entry.song.title)")
                            }
                            .padding(.leading, upcomingIndent + AppSpacing.sm)
                        }
                        .padding(.horizontal, AppSpacing.xs)
                    }
                }
                .padding(.vertical, AppSpacing.xs)
                .intelligenceCard()
            }
        }
    }

    private func send() {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        instructionFocused = false
        instruction = ""
        savedPlaylistID = nil
        session.instruct(text)
    }

    private func save() {
        guard let id = session.saveAsPlaylist() else { return }
        Haptics.notification(.success)
        savedPlaylistID = id
        openRoute?(.playlist(id: id))
    }
}

struct DJControlSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DJView()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}

/// Lays children out in centred rows, wrapping when a row runs out of width.
/// The DJ direction tags (mood + genres + decade + artists) can be six chips at
/// once, which a plain HStack clips off the sides — at large Dynamic Type sizes
/// even three chips overflow.
private struct CentredFlowLayout: Layout {
    var spacing: CGFloat = 8

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(for proposal: ProposedViewSize, subviews: Subviews) -> [Row] {
        let maxWidth = proposal.width ?? .infinity
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if width > maxWidth, !current.indices.isEmpty {
                rows.append(current)
                current = Row(indices: [index], width: size.width, height: size.height)
            } else {
                current.indices.append(index)
                current.width = width
                current.height = max(current.height, size.height)
            }
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: proposal, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + CGFloat(max(0, rows.count - 1)) * spacing
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = rows(for: proposal, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX + (bounds.width - row.width) / 2
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: .unspecified
                )
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }
}
