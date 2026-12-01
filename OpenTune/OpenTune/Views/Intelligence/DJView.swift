import OpenTuneCore
import SwiftUI

/// DJ is a listening experience, not a chatbot: an artwork-driven session header, the song
/// that's playing now with transport controls, the queue the DJ is building next, and a
/// natural-language composer for steering it. Generation never touches the song that's
/// playing — it only replaces or extends the automatic queue behind it.
struct DJView: View {
    @ObservedObject private var session = DJSession.shared
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var status: NowPlayingStatus
    @PlayerHandle private var player
    @Environment(\.openRoute) private var openRoute
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var instructionFocused: Bool
    @State private var instruction = ""
    @State private var savedPlaylistID: String?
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
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                if session.hasRestorableSession {
                    restoreBanner
                }
                hero
                if session.isActive {
                    nowPlayingCard
                }
                if let message = session.message {
                    messageBanner(message)
                }
                instructionCard
                sessionControls
                if session.isActive {
                    upcomingSection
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
        .artworkBackdrop(session.isActive ? session.current?.thumbnailUrl : nil)
        .navigationTitle("DJ")
        .navigationBarTitleDisplayMode(.large)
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
        .task { session.restoreIfNeeded() }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: session.isActive)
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

    // MARK: - Hero

    private var hero: some View {
        VStack(spacing: AppSpacing.md) {
            Group {
                if session.isActive, let current = session.current {
                    Artwork(url: current.thumbnailUrl, size: Art.header, corner: AppRadius.xl)
                        .accessibilityLabel("Now playing \(current.title) by \(current.artist)")
                } else {
                    RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous)
                        .fill(AppTheme.card)
                        .overlay { IntelligenceSymbol(size: 72) }
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: 260)
            .aspectRatio(1, contentMode: .fit)
            .shadow(color: .black.opacity(0.25), radius: 18, y: 10)

            VStack(spacing: AppSpacing.xxs) {
                Text(session.direction.title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(AppTheme.primaryText)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .accessibilityAddTraits(.isHeader)
                if !session.direction.detail.isEmpty {
                    Text(session.direction.detail)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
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
                    .padding(.top, 2)
                }
                if session.direction.usedModel {
                    Label("Apple Intelligence", systemImage: "apple.intelligence")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.intelligenceGradient)
                        .padding(.top, 2)
                }
                if session.isGenerating {
                    HStack(spacing: AppSpacing.xs) {
                        ProgressView().controlSize(.small)
                        Text("Finding what's next…")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                    .padding(.top, 2)
                    .accessibilityLabel("DJ is finding what's next")
                }
            }
        }
        .frame(maxWidth: .infinity)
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

    // MARK: - Now Playing

    @ViewBuilder
    private var nowPlayingCard: some View {
        if let current = session.current {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                HStack(spacing: AppSpacing.xs) {
                    Text("Now Playing")
                        .font(.headline)
                        .foregroundStyle(AppTheme.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    if session.isNew(current) {
                        Text("New to you")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(AppTheme.textAccent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(AppTheme.accent.opacity(0.12), in: Capsule())
                    }
                }

                HStack(spacing: AppSpacing.sm) {
                    Artwork(url: current.thumbnailUrl)
                        .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(current.title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(AppTheme.primaryText)
                            .lineLimit(1)
                        SubtitleLine(text: current.artist, explicit: current.isExplicit == true)
                        if session.showsExplanations, let reason = session.reason(for: current) {
                            Text(reason.text)
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                    likeButton(for: current)
                }

                HStack(spacing: AppSpacing.lg) {
                    Spacer(minLength: 0)
                    Button {
                        player.previous()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.title3)
                            .foregroundStyle(AppTheme.primaryText)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Previous song")
                    Button {
                        Haptics.impact(.light)
                        player.toggle()
                    } label: {
                        Image(systemName: status.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title2)
                            .foregroundStyle(.white)
                            .frame(width: 64, height: 64)
                            .background(AppTheme.accent, in: Circle())
                            .shadow(color: AppTheme.accent.opacity(0.35), radius: 10, y: 4)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(status.isPlaying ? "Pause" : "Play")
                    Button {
                        player.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.title3)
                            .foregroundStyle(AppTheme.primaryText)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Next song")
                    Spacer(minLength: 0)
                }
            }
            .padding(AppSpacing.md)
            .intelligenceCard()
        }
    }

    private func likeButton(for song: Song) -> some View {
        let liked = library.isLiked(song)
        return Button {
            let wasLiked = library.isLiked(song)
            library.toggleLike(song)
            // A like is also "more like this" for the DJ; an unlike is not a dislike.
            if !wasLiked { session.more(like: song) }
            Haptics.impact(.light)
        } label: {
            Image(systemName: liked ? "heart.fill" : "heart")
                .font(.title3)
                .foregroundStyle(liked ? AppTheme.destructive : AppTheme.primaryText)
                .frame(width: 44, height: 44)
                .liquidGlass(in: Circle(), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(liked ? "Unlike \(song.title)" : "Like \(song.title)")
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

struct DJEntryCard: View {
    @ObservedObject private var session = DJSession.shared

    var body: some View {
        NavigationLink(value: IntelligenceDestination.dj) {
            HStack(spacing: AppSpacing.md) {
                IntelligenceSymbol(size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("DJ")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(AppTheme.primaryText)
                    Text(session.isActive ? "Playing: \(session.direction.title)" : "A personal mix that follows your taste and your instructions")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppTheme.subtle)
                    .accessibilityHidden(true)
            }
            .padding(AppSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous))
            .intelligenceCard()
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(session.isActive ? "DJ, playing \(session.direction.title)" : "DJ")
        .accessibilityHint("Opens your personal DJ")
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
