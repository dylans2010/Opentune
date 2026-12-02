import AVKit
import MediaPlayer
import OpenTuneCore
import SwiftUI

struct PlayerView: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var haptics: MusicHapticsManager
    @ObservedObject private var djSession = DJSession.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @AppStorage("player.background") private var background = "artwork"
    @AppStorage("player.animatedBackground") private var animatedBackground = true

    @State private var pane: Pane
    @State private var scrub: Double?
    @State private var artworkTint: Color?
    @State private var activeSheet: PlayerSheet?
    @State private var motionEditor = MotionArtworkEditorModel()
    @State private var motionTarget: MotionArtworkTarget?

    private struct MotionTargetSync: Hashable {
        let videoId: String?
        let picking: Bool
    }

    private enum PlayerSheet: Identifiable {
        case audioSettings
        case transitionStudio
        case sectionRepeat
        case trackInfo
        case history
        case djConfig
        case route(Route)
        case addToPlaylist(Song)
        case editInfo(String)

        var id: String {
            switch self {
            case .audioSettings: return "audioSettings"
            case .transitionStudio: return "transitionStudio"
            case .sectionRepeat: return "sectionRepeat"
            case .trackInfo: return "trackInfo"
            case .history: return "history"
            case .djConfig: return "djConfig"
            case .route(let route): return "route-\(String(describing: route))"
            case .addToPlaylist(let song): return "addToPlaylist-\(song.videoId)"
            case .editInfo(let videoId): return "editInfo-\(videoId)"
            }
        }
    }

    init(initialPane: Pane = .cover) {
        _pane = State(initialValue: initialPane)
    }

    enum Pane: String, Identifiable {
        case cover = "Cover"
        case lyrics = "Lyrics"
        case queue = "Queue"

        var id: String { rawValue }
    }

    private var activeTint: Color {
        AppTheme.adaptiveTint(from: artworkTint)
    }

    var body: some View {
        Group {
            if verticalSizeClass == .compact {
                compactBody
            } else {
                portraitBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            PlayerBackdrop(
                artworkURL: player.current?.thumbnailUrl,
                tint: activeTint,
                style: background,
                animated: animatedBackground
            )
        }
        .adaptiveAnimation(.spring(response: 0.38, dampingFraction: 0.92), value: pane, reduceMotion: reduceMotion)
        .task(id: player.current?.videoId) {
            await loadArtworkTint(for: player.current)
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .audioSettings:
                AudioSettingsSheet()
            case .transitionStudio:
                TransitionStudioSheet()
            case .sectionRepeat:
                SectionRepeatSheet()
            case .trackInfo:
                TrackDiagnosticsSheet(song: player.current, artworkTint: activeTint)
            case .history:
                QueueHistorySheet()
            case .djConfig:
                DJControlSheet()
            case .route(let route):
                PlayerRouteSheet(route: route)
            case .addToPlaylist(let song):
                PlaylistPicker(song: song)
            case .editInfo(let videoId):
                TrackMetadataEditor(videoId: videoId)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openTuneShowLyrics)) { _ in
            pane = .lyrics
        }
        .onChange(
            of: MotionTargetSync(videoId: player.current?.videoId, picking: motionEditor.showsPhotos || motionEditor.showsFiles),
            initial: true
        ) { _, sync in
            guard !sync.picking else { return }
            let target = player.current.map(MotionArtworkTarget.song)
            motionTarget = target?.keys.isEmpty == false ? target : nil
        }
        .motionArtworkEditor(motionEditor, target: motionTarget)
        .environment(\.openRoute) { route in
            activeSheet = .route(route)
        }
        .preferredColorScheme(.dark)
    }

    private var paneContent: some View {
        Group {
            switch pane {
            case .cover:
                coverPane
            case .lyrics:
                LyricsPane(onDismissLyrics: { pane = .cover })
            case .queue:
                QueuePane(onShowHistory: { activeSheet = .history })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
    }

    private var portraitBody: some View {
        VStack(spacing: AppSpacing.md) {
            if pane == .queue {
                queueHeaderBar
            }

            if player.current == nil && pane == .cover {
                ContentUnavailableView(
                    "Nothing Playing",
                    systemImage: "music.note",
                    description: Text("Pick a song from your library or search to start listening.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                paneContent

                if player.current != nil {
                    VStack(spacing: AppSpacing.lg) {
                        if pane == .cover {
                            titleRow
                        }

                        PlayerSeekBar(
                            scrub: $scrub,
                            tint: activeTint,
                            repeatSection: player.repeatSection,
                            repeatSectionEnabled: player.repeatSectionEnabled,
                            musicHapticsSupported: haptics.isSupported,
                            musicHapticsEnabled: haptics.isEnabled,
                            musicHapticsActive: haptics.activeMode != .none,
                            onToggleMusicHaptics: { haptics.isEnabled.toggle() }
                        )

                        controls

                        VStack(spacing: AppSpacing.md) {
                            VolumeBar(tint: .white)
                            bottomBar
                        }
                    }
                    .padding(.top, AppSpacing.xs)
                }
            }
        }
        .frame(maxWidth: horizontalSizeClass == .regular ? 460 : 390)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, AppSpacing.xl)
        .padding(.top, pane == .cover ? AppSpacing.lg : AppSpacing.xs)
        .padding(.bottom, AppSpacing.md)
    }

    private var compactBody: some View {
        VStack(spacing: AppSpacing.xs) {
            if pane == .queue {
                queueHeaderBar
            }

            HStack(alignment: .center, spacing: AppSpacing.lg) {
                if player.current == nil && pane == .cover {
                    ContentUnavailableView(
                        "Nothing Playing",
                        systemImage: "music.note",
                        description: Text("Pick a song from your library or search to start listening.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    paneContent
                }

                if player.current != nil {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: AppSpacing.lg) {
                            if pane == .cover {
                                titleRow
                            }
                            PlayerSeekBar(
                                scrub: $scrub,
                                tint: activeTint,
                                repeatSection: player.repeatSection,
                                repeatSectionEnabled: player.repeatSectionEnabled,
                                musicHapticsSupported: haptics.isSupported,
                                musicHapticsEnabled: haptics.isEnabled,
                                musicHapticsActive: haptics.activeMode != .none,
                                onToggleMusicHaptics: { haptics.isEnabled.toggle() }
                            )
                            controls
                            VolumeBar(tint: .white)
                            bottomBar
                        }
                        .padding(.vertical, AppSpacing.xs)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
                }
            }
        }
        .padding(.horizontal, AppSpacing.lg)
        .padding(.vertical, AppSpacing.xs)
    }

    private func loadArtworkTint(for song: Song?) async {
        guard let song else {
            artworkTint = nil
            return
        }
        if let cached = ArtworkColorExtractor.shared.cachedColor(for: song.videoId) {
            setArtworkTint(cached)
            return
        }
        guard let url = song.thumbnailUrl.artworkAt(Art.card),
              let image = await ArtworkImageCache.shared.image(for: url) else {
            return
        }
        guard let extracted = await ArtworkColorExtractor.shared.dominantColor(for: image, cacheKey: song.videoId),
              !Task.isCancelled else { return }
        setArtworkTint(extracted)
    }

    private func setArtworkTint(_ color: Color) {
        if reduceMotion {
            artworkTint = color
        } else {
            withAnimation(.easeInOut(duration: 0.6)) { artworkTint = color }
        }
    }

    private func shareURL(for song: Song) -> URL? {
        guard !song.isLocalTrack else { return nil }
        return URL(string: "https://music.youtube.com/watch?v=\(song.videoId)")
    }

    private var queueHeaderBar: some View {
        VStack(spacing: AppSpacing.xs) {
            HStack(spacing: AppSpacing.sm) {
                if let song = player.current {
                    Button {
                        Haptics.selection()
                        pane = .cover
                    } label: {
                        HStack(spacing: AppSpacing.sm) {
                            Artwork(url: song.thumbnailUrl)
                                .frame(width: 42, height: 42)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                                )
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(Color.white)
                                    .lineLimit(1)
                                Text(song.artist)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(Color.white.opacity(0.68))
                                    .lineLimit(1)
                            }
                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("\(song.title) by \(song.artist)"))
                    .accessibilityHint("Returns to Now Playing")
                } else {
                    Text("Up Next")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.white)
                    Spacer()
                }

                optionsMenu
            }

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.5)
        }
        .padding(.top, AppSpacing.xs)
    }

    private var sleepIsOn: Bool { player.sleepAt != nil || player.sleepAtSongEnd }

    private var optionsActive: Bool { sleepIsOn || player.speed != 1 }

    private var sleepMenuTitle: String {
        if player.sleepAtSongEnd { return String(localized: "Sleep Timer · End of Song") }
        if let at = player.sleepAt {
            return String(localized: "Sleep Timer · \(at.formatted(date: .omitted, time: .shortened))")
        }
        return String(localized: "Sleep Timer")
    }

    private var optionsMenu: some View {
        Menu {
            if let song = player.current {
                Section {
                    Button {
                        Haptics.impact(.light)
                        library.toggleLike(song)
                    } label: {
                        Label(
                            library.isLiked(song) ? "Remove from Liked Songs" : "Like Song",
                            systemImage: library.isLiked(song) ? "heart.fill" : "heart"
                        )
                    }
                }
            }

            Section {
                Button {
                    Haptics.selection()
                    player.toggleShuffle()
                } label: {
                    Label(
                        player.shuffled ? "Shuffle · \(player.shuffleMode.title)" : "Shuffle",
                        systemImage: "shuffle"
                    )
                }

                Button {
                    Haptics.selection()
                    player.repeatMode = player.repeatMode.next
                } label: {
                    Label(
                        player.repeatMode == .off
                            ? "Repeat · Off"
                            : player.repeatMode == .all ? "Repeat · All" : "Repeat · One",
                        systemImage: player.repeatMode == .one ? "repeat.1" : "repeat"
                    )
                }
            }

            Section {
                Menu {
                    ForEach([15, 30, 45, 60], id: \.self) { minutes in
                        Button(String(localized: "\(minutes) minutes")) {
                            Haptics.selection()
                            player.sleep(inMinutes: minutes)
                        }
                    }
                    Button("End of Song") {
                        Haptics.selection()
                        player.sleepAtEndOfSong()
                    }
                    if sleepIsOn {
                        Divider()
                        Button("Turn Off", role: .destructive) {
                            Haptics.selection()
                            player.sleep(inMinutes: nil)
                        }
                    }
                } label: {
                    Label(sleepMenuTitle, systemImage: sleepIsOn ? "moon.zzz.fill" : "moon.zzz")
                }

                Menu {
                    Picker("Speed", selection: Binding(get: { player.speed }, set: { player.speed = $0 })) {
                        ForEach(PlaybackSpeed.options, id: \.self) { value in
                            Text(PlaybackSpeed.label(value)).tag(value)
                        }
                    }
                    Toggle("Keep the pitch", isOn: Binding(get: { player.keepPitch }, set: { player.keepPitch = $0 }))
                } label: {
                    Label(String(localized: "Speed · \(PlaybackSpeed.label(player.speed))"), systemImage: "gauge.with.needle")
                }
            }

            if let song = player.current {
                Section {
                    Button {
                        activeSheet = .addToPlaylist(song)
                    } label: {
                        Label("Add to Playlist", systemImage: "text.badge.plus")
                    }
                    SongOfflineMenuItems(song: song) {
                        activeSheet = .editInfo(song.videoId)
                    }
                    if let motionTarget {
                        Menu {
                            MotionArtworkMenuItems(model: motionEditor, target: motionTarget)
                        } label: {
                            Label("Motion Artwork", systemImage: "livephoto")
                        }
                    }
                }

                Section {
                    if let albumId = song.albumId {
                        Button {
                            activeSheet = .route(.collection(browseId: albumId, title: song.albumName))
                        } label: {
                            Label("View Album", systemImage: "square.stack")
                        }
                    }
                    if let artistId = song.artistId {
                        Button {
                            activeSheet = .route(.artist(browseId: artistId))
                        } label: {
                            Label("View Artist", systemImage: "person")
                        }
                    }
                    if let shareURL = shareURL(for: song) {
                        ShareLink(item: shareURL, subject: Text(song.title), message: Text(verbatim: "\(song.title) — \(song.artist)")) {
                            Label("Share Track", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }

            Section {
                Button {
                    activeSheet = .djConfig
                } label: {
                    Label(djSession.isActive ? "Configure DJ · Active" : "Configure DJ", systemImage: "sparkles")
                }

                Button {
                    activeSheet = .trackInfo
                } label: {
                    Label("Track Info & Quality", systemImage: "waveform.path.ecg")
                }

                audioMenu

                if background != "amoled" {
                    Toggle(isOn: $animatedBackground) {
                        Label("Animated Backdrop", systemImage: "sparkles.tv")
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.92))
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .accessibilityLabel("Player options")
        .accessibilityValue(sleepIsOn ? Text("Sleep timer on") : Text("Sleep timer off"))
        .accessibilityIdentifier("now-playing-options")
    }

    private var audioMenu: some View {
        Menu {
            Button {
                activeSheet = .audioSettings
            } label: {
                Label("Equalizer & Effects", systemImage: "slider.horizontal.3")
            }
            Button {
                activeSheet = .transitionStudio
            } label: {
                Label("Transition Studio", systemImage: "arrow.triangle.merge")
            }
            if player.current != nil {
                Section("Section Repeat") {
                    Button {
                        Haptics.selection()
                        player.setRepeatSectionStart(at: player.precisePosition)
                    } label: {
                        Label("Set Start Here", systemImage: "arrow.right.to.line")
                    }
                    Button {
                        Haptics.selection()
                        player.setRepeatSectionEnd(at: player.precisePosition)
                    } label: {
                        Label("Set End Here", systemImage: "arrow.left.to.line")
                    }
                    if player.repeatSection != nil {
                        Toggle(isOn: Binding(get: { player.repeatSectionEnabled }, set: { player.setRepeatSectionEnabled($0) })) {
                            Label("Repeat Section", systemImage: "repeat.1")
                        }
                    }
                    Button {
                        activeSheet = .sectionRepeat
                    } label: {
                        Label("Edit Section…", systemImage: "slider.horizontal.below.rectangle")
                    }
                    if player.repeatSection != nil {
                        Button {
                            player.saveRepeatSection(named: "")
                            Haptics.notification(.success)
                        } label: {
                            Label("Save Section", systemImage: "bookmark")
                        }
                        Button(role: .destructive) {
                            player.clearRepeatSection()
                        } label: {
                            Label("Reset Section", systemImage: "arrow.counterclockwise")
                        }
                    }
                }
            }
        } label: {
            Label("Audio", systemImage: "waveform")
        }
    }

    private var coverPane: some View {
        GeometryReader { geo in
            let side = max(0, min(geo.size.width, geo.size.height) - 8)
            MotionArtworkView(song: player.current, staticURL: player.current?.thumbnailUrl, size: Art.player, corner: 14)
                .frame(width: side, height: side)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                )
                .scaleEffect(player.isPlaying ? 1.0 : 0.96)
                .shadow(color: .black.opacity(player.isPlaying ? 0.44 : 0.24), radius: 26, y: 12)
                .adaptiveAnimation(.spring(response: 0.48, dampingFraction: 0.78), value: player.isPlaying, reduceMotion: reduceMotion)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    guard let song = player.current else { return }
                    Haptics.impact(.medium)
                    library.toggleLike(song)
                }
                .accessibilityLabel(player.current.map { Text("Album artwork for \($0.title) by \($0.artist)") } ?? Text("Album artwork"))
                .accessibilityHint("Double tap to like or unlike")
        }
    }

    @ViewBuilder
    private var titleRow: some View {
        if let song = player.current {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack(alignment: .center, spacing: AppSpacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.system(size: 21, weight: .bold))
                            .tracking(-0.3)
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                        SubtitleLine(text: song.artist, explicit: song.isExplicit == true, font: .system(size: 17, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.70))
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                    optionsMenu
                }

                if let error = player.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                        .padding(.horizontal, AppSpacing.sm)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous))
                }

                if motionEditor.isProcessing {
                    Label("Preparing motion artwork…", systemImage: "livephoto.play")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .padding(.horizontal, AppSpacing.sm)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: AppRadius.sm, style: .continuous))
                }
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 42) {
            Button {
                Haptics.impact(.light)
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 56, height: 56)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlayerPressButtonStyle(scale: 0.88))
            .accessibilityLabel("Previous track")
            .accessibilityIdentifier("now-playing-previous-track")

            Button {
                Haptics.impact(.medium)
                player.toggle()
            } label: {
                ZStack {
                    if player.isBuffering && !player.isPlaying {
                        ProgressView()
                            .controlSize(.large)
                            .tint(.white)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 44, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .contentTransition(.symbolEffect(.replace))
                            .offset(x: player.isPlaying ? 0 : 2)
                    }
                }
                .frame(width: 72, height: 72)
                .contentShape(Circle())
            }
            .buttonStyle(PlayerPressButtonStyle(scale: 0.91))
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            .accessibilityIdentifier("now-playing-play-pause")
            .accessibilityValue(player.isBuffering && !player.isPlaying ? Text("Loading") : Text(""))

            Button {
                Haptics.impact(.light)
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 56, height: 56)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlayerPressButtonStyle(scale: 0.88))
            .accessibilityLabel("Next track")
            .accessibilityIdentifier("now-playing-next-track")
        }
        .frame(maxWidth: .infinity)
    }

    private var bottomBar: some View {
        LiquidGlassContainer(spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.xs) {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: 1)

                HStack(spacing: 2) {
                    Button {
                        Haptics.selection()
                        pane = pane == .lyrics ? .cover : .lyrics
                    } label: {
                        Image(systemName: pane == .lyrics ? "quote.bubble.fill" : "quote.bubble")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(pane == .lyrics ? Color.white : Color.white.opacity(0.70))
                            .frame(width: 44, height: 34)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(pane == .lyrics ? Color.white.opacity(0.24) : Color.clear)
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PlayerPressButtonStyle(scale: 0.92))
                    .accessibilityLabel("Lyrics")
                    .accessibilityHint("Shows or hides the lyrics")
                    .accessibilityValue(pane == .lyrics ? "Selected" : "Not selected")
                    .accessibilityIdentifier("now-playing-lyrics")

                    Image(systemName: "airplayaudio")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.70))
                        .frame(width: 44, height: 34)
                        .contentShape(Capsule())
                        .accessibilityHidden(true)
                        .overlay {
                            AirPlayButton(activeTint: .white)
                                .frame(width: 44, height: 34)
                                .opacity(0.02)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("AirPlay")
                                .accessibilityHint("Choose speakers, headphones, or AirPlay devices")
                                .accessibilityAddTraits(.isButton)
                                .accessibilityIdentifier("now-playing-airplay")
                        }

                    Button {
                        Haptics.selection()
                        pane = pane == .queue ? .cover : .queue
                    } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(pane == .queue ? Color.white : Color.white.opacity(0.70))
                            .frame(width: 44, height: 34)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(pane == .queue ? Color.white.opacity(0.24) : Color.clear)
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PlayerPressButtonStyle(scale: 0.92))
                    .accessibilityLabel(pane == .queue ? "Now Playing" : "Queue")
                    .accessibilityValue(pane == .queue ? "Queue shown" : "Now Playing shown")
                    .accessibilityIdentifier("now-playing-queue")
                }
                .padding(3)
                .liquidGlass(in: Capsule(), interactive: true)
                .layoutPriority(1)
                .adaptiveAnimation(.spring(response: 0.28, dampingFraction: 0.85), value: pane, reduceMotion: reduceMotion)

                HStack(spacing: 0) {
                    Spacer(minLength: 0)

                    Button {
                        Haptics.selection()
                        activeSheet = .djConfig
                    } label: {
                        HStack(spacing: 5) {
                            if djSession.isActive {
                                Image(systemName: "apple.intelligence")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(AppTheme.intelligenceGradient)
                                    .symbolEffect(.pulse, isActive: djSession.isGenerating)
                            } else {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.82))
                                    .symbolEffect(.pulse, isActive: djSession.isGenerating)
                            }
                            Text("DJ")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(djSession.isActive ? Color.white : Color.white.opacity(0.82))
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 40)
                        .background {
                            if djSession.isActive {
                                Capsule(style: .continuous)
                                    .fill(AppTheme.intelligenceGradient.opacity(0.18))
                            }
                        }
                    }
                    .liquidGlass(in: Capsule(), interactive: true)
                    .overlay {
                        if djSession.isActive {
                            Capsule(style: .continuous)
                                .strokeBorder(AppTheme.intelligenceGradient, lineWidth: 1.2)
                                .allowsHitTesting(false)
                        }
                    }
                    .shadow(
                        color: djSession.isActive ? AppTheme.intelligenceColors[1].opacity(0.32) : .clear,
                        radius: 8,
                        y: 2
                    )
                    .buttonStyle(PlayerPressButtonStyle(scale: 0.92))
                    .accessibilityLabel(djSession.isActive ? "DJ, Active" : "DJ")
                    .accessibilityHint("Opens DJ controls")
                    .accessibilityIdentifier("now-playing-dj")
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct PlayerPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var scale: CGFloat = 0.92

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

private struct PlayerSeekBar: View {
    @PlayerHandle private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Binding var scrub: Double?
    let tint: Color
    let repeatSection: ClosedRange<Double>?
    let repeatSectionEnabled: Bool
    var musicHapticsSupported: Bool = false
    var musicHapticsEnabled: Bool = false
    var musicHapticsActive: Bool = false
    var onToggleMusicHaptics: (() -> Void)? = nil

    var body: some View {
        ProgressReader { progress in
            seekTrack(position: progress.position, duration: progress.duration)
        }
    }

    private func seekTrack(position: Double, duration: Double) -> some View {
        let activePosition = scrub ?? position
        let safeDuration = max(duration, 1)
        let fraction = min(max(activePosition / safeDuration, 0), 1)
        let isScrubbing = scrub != nil
        let trackHeight: CGFloat = isScrubbing ? 8 : 5

        return VStack(spacing: 6) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.22))
                        .frame(height: trackHeight)

                    if let section = repeatSection, duration > 0 {
                        let start = CGFloat(min(max(section.lowerBound / duration, 0), 1)) * width
                        let end = CGFloat(min(max(section.upperBound / duration, 0), 1)) * width
                        Capsule(style: .continuous)
                            .fill(tint.opacity(repeatSectionEnabled ? 0.55 : 0.32))
                            .frame(width: max(4, end - start), height: trackHeight)
                            .offset(x: start)
                    }

                    Capsule(style: .continuous)
                        .fill(isScrubbing ? Color.white : Color.white.opacity(0.88))
                        .frame(width: max(trackHeight, width * fraction), height: trackHeight)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if scrub == nil { Haptics.selection() }
                            let clamped = min(max(value.location.x / width, 0), 1)
                            scrub = clamped * safeDuration
                        }
                        .onEnded { value in
                            let clamped = min(max(value.location.x / width, 0), 1)
                            let target = clamped * safeDuration
                            Haptics.selection()
                            player.seek(to: target)
                            scrub = nil
                        }
                )
            }
            .frame(height: 24)
            .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.8), value: isScrubbing)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Playback position")
            .accessibilityValue(Text(sectionAccessibilityValue(position: activePosition, duration: duration)))
            .accessibilityAdjustableAction { direction in
                let delta: Double = direction == .increment ? 10 : -10
                let target = min(max(position + delta, 0), safeDuration)
                player.seek(to: target)
            }

            ZStack {
                HStack {
                    Text(formatTime(activePosition))
                        .foregroundStyle(isScrubbing ? Color.white : Color.white.opacity(0.55))
                    Spacer()
                    Text("-" + formatTime(max(0, duration - activePosition)))
                        .foregroundStyle(isScrubbing ? Color.white : Color.white.opacity(0.55))
                }
                .font(.caption2.monospacedDigit().weight(.medium))

                if musicHapticsSupported {
                    Button {
                        Haptics.selection()
                        onToggleMusicHaptics?()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: musicHapticsEnabled ? "apple.haptics.and.music.note" : "apple.haptics.and.music.note.slash")
                                .font(.system(size: 10, weight: .semibold))
                            Text("Music Haptics")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(
                            musicHapticsEnabled
                                ? (musicHapticsActive ? Color.white : Color.white.opacity(0.84))
                                : Color.white.opacity(0.50)
                        )
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                    }
                    .liquidGlass(
                        in: Capsule(),
                        tint: musicHapticsEnabled ? (musicHapticsActive ? tint.opacity(0.45) : Color.white.opacity(0.16)) : nil,
                        interactive: true
                    )
                    .buttonStyle(PlayerPressButtonStyle(scale: 0.94))
                    .accessibilityLabel("Music Haptics")
                    .accessibilityValue(musicHapticsEnabled ? (musicHapticsActive ? "On, active" : "On") : "Off")
                    .accessibilityHint("Toggles Music Haptics on or off")
                }
            }
        }
    }

    private func sectionAccessibilityValue(position: Double, duration: Double) -> String {
        let base = String(localized: "\(formatTime(position)) of \(formatTime(duration))")
        guard let section = repeatSection else { return base }
        let state = repeatSectionEnabled ? String(localized: "repeating") : String(localized: "marked")
        return base + ", " + String(localized: "section \(formatTime(section.lowerBound)) to \(formatTime(section.upperBound)) \(state)")
    }
}

enum PlaybackSpeed {
    static let options: [Float] = [0.5, 0.75, 0.9, 1, 1.1, 1.25, 1.5, 2]

    static func label(_ value: Float) -> String {
        let text = value == value.rounded() ? String(format: "%.0f", value) : String(format: "%g", value)
        return text + "×"
    }
}

private struct PlayerBackdrop: View {
    let artworkURL: String?
    let tint: Color
    let style: String
    let animated: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.scenePhase) private var scenePhase

    @State private var image: UIImage?
    @State private var drifting = false

    private var moves: Bool {
        animated && !reduceMotion && scenePhase == .active && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    var body: some View {
        ZStack {
            if style == "amoled" {
                Color.black
            } else if reduceTransparency {
                Color.black
            } else {
                Color.black

                if style == "artwork", let image {
                    Color.clear
                        .overlay {
                            Image(uiImage: image)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFill()
                                .scaleEffect(drifting ? 1.5 : 1.3)
                                .rotationEffect(.degrees(drifting ? 7 : -4))
                        }
                        .clipped()
                        .opacity(0.68)
                        .transition(.opacity)
                }

                LinearGradient(
                    colors: [
                        tint.opacity(style == "gradient" ? 0.52 : 0.34),
                        Color.black.opacity(0.38),
                        Color.black.opacity(0.72)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .ignoresSafeArea()
        .task(id: [style, artworkURL ?? ""]) {
            guard style == "artwork", !reduceTransparency else {
                image = nil
                return
            }
            let blurred = await BlurredArtworkCache.shared.image(for: artworkURL)
            guard !Task.isCancelled else { return }
            if reduceMotion {
                image = blurred
            } else {
                withAnimation(.easeInOut(duration: 0.6)) { image = blurred }
            }
        }
        .onAppear { setDrifting(moves) }
        .onChange(of: moves) { _, moves in setDrifting(moves) }
    }

    private func setDrifting(_ on: Bool) {
        if on {
            withAnimation(.easeInOut(duration: 12).repeatForever(autoreverses: true)) { drifting = true }
        } else {
            withAnimation(.easeOut(duration: 0.3)) { drifting = false }
        }
    }
}

struct QueuePane: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library

    var onShowHistory: (() -> Void)?

    @State private var editMode: EditMode = .inactive
    @State private var showingSavePlaylist = false
    @State private var playlistName = ""

    private var indexedUpNext: [(offset: Int, song: Song)] {
        player.upNext.enumerated().map { (offset: $0.offset, song: $0.element) }
    }

    private var manuallyQueued: [(offset: Int, song: Song)] {
        indexedUpNext.filter { player.isManuallyQueued($0.song) }
    }

    private var autoplayUpcoming: [(offset: Int, song: Song)] {
        indexedUpNext.filter { !player.isManuallyQueued($0.song) }
    }

    var body: some View {
        let manuallyQueued = self.manuallyQueued
        let autoplayUpcoming = self.autoplayUpcoming
        VStack(spacing: AppSpacing.xs) {
            queueToolbar

            List {
                if !manuallyQueued.isEmpty {
                    Section {
                        ForEach(manuallyQueued, id: \.offset) { item in
                            QueueRow(
                                song: item.song,
                                onTap: {
                                    Haptics.selection()
                                    player.jump(to: player.index + 1 + item.offset)
                                },
                                onRemove: {
                                    Haptics.impact(.light)
                                    player.remove(at: IndexSet(integer: item.offset))
                                }
                            )
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
                            .listRowSeparatorTint(Color.white.opacity(0.08))
                        }
                        .onDelete { localOffsets in
                            let mapped = IndexSet(localOffsets.map { manuallyQueued[$0].offset })
                            Haptics.impact(.light)
                            player.remove(at: mapped)
                        }
                        .onMove { localSource, localDestination in
                            move(within: manuallyQueued, from: localSource, to: localDestination)
                        }
                    } header: {
                        HStack(spacing: 6) {
                            Label("Queued", systemImage: "text.insert")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textAccent)
                            Spacer()
                            Text("\(manuallyQueued.count)")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(Color.white.opacity(0.65))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.10), in: Capsule())
                        }
                        .textCase(nil)
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 4, trailing: 0))
                    }
                }

                Section {
                    if autoplayUpcoming.isEmpty && manuallyQueued.isEmpty {
                        ContentUnavailableView(
                            "Queue is Empty",
                            systemImage: "music.note.list",
                            description: Text("Songs you add to Up Next will appear here.")
                        )
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    } else {
                        ForEach(autoplayUpcoming, id: \.offset) { item in
                            QueueRow(
                                song: item.song,
                                onTap: {
                                    Haptics.selection()
                                    player.jump(to: player.index + 1 + item.offset)
                                },
                                onRemove: {
                                    Haptics.impact(.light)
                                    player.remove(at: IndexSet(integer: item.offset))
                                }
                            )
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
                            .listRowSeparatorTint(Color.white.opacity(0.08))
                        }
                        .onDelete { localOffsets in
                            let mapped = IndexSet(localOffsets.map { autoplayUpcoming[$0].offset })
                            Haptics.impact(.light)
                            player.remove(at: mapped)
                        }
                        .onMove { localSource, localDestination in
                            move(within: autoplayUpcoming, from: localSource, to: localDestination)
                        }
                    }
                } header: {
                    HStack(spacing: 8) {
                        Text(manuallyQueued.isEmpty ? "Up Next" : "Autoplay")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.white.opacity(0.65))
                        Spacer()
                        HStack(spacing: 6) {
                            Text("Autoplay")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Color.white.opacity(0.55))
                                .accessibilityHidden(true)
                            Toggle("Autoplay", isOn: Binding(get: { player.autoplay }, set: { player.autoplay = $0 }))
                                .labelsHidden()
                                .controlSize(.mini)
                                .accessibilityLabel("Autoplay")
                                .tint(AppTheme.accent)
                        }
                    }
                    .textCase(nil)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 4, trailing: 0))
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .environment(\.editMode, $editMode)
        }
        .alert("Save Queue as Playlist", isPresented: $showingSavePlaylist) {
            TextField("Playlist name", text: $playlistName)
            Button("Save") {
                saveQueueAsPlaylist()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves the current song and all upcoming tracks to a new playlist.")
        }
    }

    private var queueToolbar: some View {
        LiquidGlassContainer(spacing: AppSpacing.xs) {
            HStack(spacing: AppSpacing.xs) {
                if !player.upNext.isEmpty {
                    Text("\(player.upNext.count) Up Next")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.60))
                }

                Spacer()

                if player.canUndoQueue {
                    Button {
                        Haptics.impact(.light)
                        player.undoQueueChange()
                    } label: {
                        Label("Undo", systemImage: "arrow.uturn.backward")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                    }
                    .liquidGlass(in: Capsule(), tint: AppTheme.accent.opacity(0.3), interactive: true)
                    .buttonStyle(PlayerPressButtonStyle(scale: 0.94))
                    .foregroundStyle(AppTheme.primaryText)
                }

                Button {
                    Haptics.selection()
                    withAnimation { editMode = editMode == .active ? .inactive : .active }
                } label: {
                    Text(editMode == .active ? "Done" : "Edit")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }
                .liquidGlass(in: Capsule(), interactive: true)
                .buttonStyle(PlayerPressButtonStyle(scale: 0.94))
                .foregroundStyle(AppTheme.primaryText)
                .accessibilityLabel(editMode == .active ? "Done editing queue" : "Edit queue")

                Menu {
                    Button {
                        Haptics.selection()
                        onShowHistory?()
                    } label: {
                        Label("History", systemImage: "clock.arrow.circlepath")
                    }

                    if player.current != nil || !player.upNext.isEmpty {
                        Button {
                            playlistName = player.current.map { "\($0.title) Mix" } ?? "Saved Queue"
                            showingSavePlaylist = true
                        } label: {
                            Label("Save Queue as Playlist", systemImage: "text.badge.plus")
                        }
                    }

                    if !player.upNext.isEmpty {
                        Button(role: .destructive) {
                            Haptics.impact(.medium)
                            player.clearUpcoming()
                        } label: {
                            Label("Clear Queue", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AppTheme.primaryText)
                        .frame(width: 30, height: 30)
                }
                .liquidGlass(in: Circle(), interactive: true)
                .accessibilityLabel("Queue options")
            }
        }
        .padding(.top, 2)
    }

    private func move(within section: [(offset: Int, song: Song)], from localSource: IndexSet, to localDestination: Int) {
        let mappedSource = IndexSet(localSource.map { section[$0].offset })
        let mappedDestination: Int
        if localDestination >= section.count {
            mappedDestination = (section.last?.offset ?? 0) + 1
        } else {
            mappedDestination = section[localDestination].offset
        }
        Haptics.selection()
        player.move(from: mappedSource, to: mappedDestination)
    }

    private func saveQueueAsPlaylist() {
        let trimmed = playlistName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "Saved Queue" : trimmed
        var tracks: [Song] = []
        if let current = player.current { tracks.append(current) }
        tracks.append(contentsOf: player.upNext)
        guard !tracks.isEmpty else { return }
        library.createPlaylist(name, songs: tracks)
        Haptics.notification(.success)
    }
}

private struct QueueRow: View {
    let song: Song
    let onTap: () -> Void
    let onRemove: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: AppSpacing.sm) {
                Artwork(url: song.thumbnailUrl)
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                    SubtitleLine(text: song.artist, explicit: song.isExplicit == true, font: .caption)
                        .foregroundStyle(Color.white.opacity(0.62))
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                onTap()
            } label: {
                Label("Play Now", systemImage: "play.fill")
            }
            Button(role: .destructive) {
                onRemove()
            } label: {
                Label("Remove from Queue", systemImage: "trash")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(song.title) by \(song.artist)")
    }
}

private struct QueueHistorySheet: View {
    @EnvironmentObject private var player: Player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if player.queueHistory.isEmpty {
                    ContentUnavailableView(
                        "No queue history yet",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("Tracks you play during this session will appear here.")
                    )
                } else {
                    List {
                        ForEach(Array(player.queueHistory.enumerated()), id: \.offset) { _, song in
                            SongRow(song: song) {
                                player.play([song])
                                dismiss()
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Queue History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct TrackDiagnosticsSheet: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss

    let song: Song?
    let artworkTint: Color

    var body: some View {
        NavigationStack {
            List {
                if let song {
                    Section("Track") {
                        LabeledContent("Title", value: song.title)
                        LabeledContent("Artist", value: song.artist)
                        if let album = song.albumName, !album.isEmpty {
                            LabeledContent("Album", value: album)
                        }
                        if let genre = song.genre, !genre.isEmpty {
                            LabeledContent("Genre", value: genre)
                        }
                        if let year = song.releaseYear {
                            LabeledContent("Year", value: String(year))
                        }
                        if player.duration > 0 {
                            LabeledContent("Duration", value: formatTime(player.duration))
                        } else if let duration = song.durationText, !duration.isEmpty {
                            LabeledContent("Duration", value: duration)
                        }
                        LabeledContent("Source", value: sourceDescription(for: song))
                    }
                }

                Section {
                    let d = player.diagnostics
                    LabeledContent("Codec", value: d.codec?.isEmpty == false ? d.codec! : String(localized: "Not reported"))
                    LabeledContent("Bitrate", value: d.bitrateKbps.map { String(localized: "\($0) kbps") } ?? String(localized: "Not reported"))
                    LabeledContent("Delivery", value: deliveryDescription(d))
                    LabeledContent("Output Route", value: d.outputRoute)
                    LabeledContent("Effects", value: player.effectsAreProcessing ? String(localized: "Processing") : String(localized: "Not processing"))
                    LabeledContent("Equalizer", value: player.isEqualizerActive ? String(localized: "Active") : String(localized: "Bypassed"))
                    LabeledContent("Crossfade", value: player.crossfadeDuration > 0 ? String(localized: "\(String(format: "%.1f", player.crossfadeDuration)) s") : String(localized: "Off"))
                    LabeledContent("Loudness Normalization", value: player.loudnessNormalization ? String(localized: "On") : String(localized: "Off"))
                    if let loudness = d.loudnessDb {
                        LabeledContent("Track Loudness", value: String(format: "%+.1f dB", loudness))
                    }
                    if let gain = d.replayGainDb {
                        LabeledContent(d.replayGainSource ?? "ReplayGain", value: String(format: "%+.2f dB", gain))
                    }
                    if let gain = d.normalizationGainDb {
                        LabeledContent("Volume Adjustment", value: String(format: "%+.1f dB", gain))
                    }
                    if d.isGaplessQueued {
                        LabeledContent("Next Track", value: String(localized: "Queued gapless"))
                    }
                    LabeledContent("Mono Audio", value: player.monoAudio && player.effectsAreProcessing ? String(localized: "On") : String(localized: "Off"))
                } header: {
                    Text("Audio Pipeline")
                } footer: {
                    Text("Values are reported by the playback pipeline for the current stream. Streams are lossy-compressed; values that aren't reported are shown as such.")
                }
            }
            .navigationTitle("Track & Audio Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(artworkTint)
        .presentationDetents([.medium, .large])
    }

    private func sourceDescription(for song: Song) -> String {
        if song.isLocalTrack { return String(localized: "Imported File") }
        if library.isDownloaded(song) { return String(localized: "Offline Download") }
        return String(localized: "YouTube Music Stream")
    }

    private func deliveryDescription(_ d: AudioDiagnostics) -> String {
        if d.isOffline { return String(localized: "Local file") }
        return d.isHLS ? String(localized: "Adaptive stream (HLS)") : String(localized: "Progressive stream")
    }
}

struct AirPlayButton: UIViewRepresentable {
    var activeTint: UIColor = AppTheme.currentPreset.uiColor

    func makeUIView(context: Context) -> AVRoutePickerViewWrapper {
        let view = AVRoutePickerViewWrapper()
        view.setActiveTint(activeTint)
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerViewWrapper, context: Context) {
        uiView.setActiveTint(activeTint)
    }
}

final class AVRoutePickerViewWrapper: UIView {
    private let picker = AVRoutePickerView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        picker.tintColor = .label
        picker.prioritizesVideoDevices = false
        addSubview(picker)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setActiveTint(_ color: UIColor) {
        picker.activeTintColor = color
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        picker.frame = bounds
    }
}

struct VolumeBar: View {
    var tint: Color

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            Image(systemName: "speaker.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.55))
                .accessibilityHidden(true)
            SystemVolumeSlider(tint: UIColor(tint))
                .frame(height: 30)
                .accessibilityLabel("Volume")
            Image(systemName: "speaker.wave.3.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.55))
                .accessibilityHidden(true)
        }
    }
}

struct SystemVolumeSlider: UIViewRepresentable {
    var tint: UIColor

    func makeUIView(context: Context) -> SystemVolumeContainer {
        SystemVolumeContainer()
    }

    func updateUIView(_ uiView: SystemVolumeContainer, context: Context) {
        uiView.apply(tint: tint)
    }
}

final class SystemVolumeContainer: UIView {
    private let volumeView = MPVolumeView(frame: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(volumeView)
    }

    required init?(coder: NSCoder) { nil }

    func apply(tint: UIColor) {
        volumeView.tintColor = tint
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        volumeView.frame = bounds
    }
}

private struct PlayerRouteSheet: View {
    @Environment(\.dismiss) private var dismiss
    let route: Route

    var body: some View {
        RoutedStack {
            Group {
                switch route {
                case let .collection(id, title): CollectionView(browseId: id, initialTitle: title)
                case let .artist(id): ArtistView(browseId: id)
                case let .playlist(id): LocalPlaylistView(id: id)
                case .radio: RadioBrowseView()
                case let .radioStation(station): RadioNowPlayingView(station: station)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
