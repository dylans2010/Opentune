import AVKit
import MediaPlayer
import OpenTuneCore
import SwiftUI
import UIKit

struct PlayerView: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var haptics: MusicHapticsManager
    @ObservedObject private var djSession = DJSession.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @AppStorage("player.background") private var background = "artwork"
    @AppStorage("player.animatedBackground") private var animatedBackground = true

    @State private var pane: Pane
    @State private var scrub: Double?
    @State private var artworkPalette: PlayerArtworkPalette?
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.30, dampingFraction: 0.88)))
    private var dismissalDrag: CGFloat = 0
    @State private var activeSheet: PlayerSheet?

    private enum PlayerSheet: Identifiable {
        case audioSettings
        case transitionStudio
        case sectionRepeat
        case trackInfo
        case volume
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
            case .volume: return "volume"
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

    private var artworkURL: String? { player.current?.thumbnailUrl }

    private var currentPalette: PlayerArtworkPalette? {
        guard artworkPalette?.url == artworkURL else { return nil }
        return artworkPalette
    }

    private var activeTint: Color { currentPalette?.control ?? .white }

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
                artworkURL: artworkURL,
                primary: currentPalette?.primary,
                secondary: currentPalette?.secondary,
                highlight: currentPalette?.highlight,
                style: background,
                animated: animatedBackground
            )
        }
        .offset(y: reduceMotion ? 0 : dismissalDrag)
        .adaptiveAnimation(.spring(response: 0.38, dampingFraction: 0.92), value: pane, reduceMotion: reduceMotion)
        .task(id: artworkURL) { await loadArtworkPalette(for: artworkURL) }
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
            case .volume:
                VStack(spacing: 18) {
                    Text("Volume").font(.headline)
                    VolumeBar(tint: activeTint)
                }
                .padding(24)
                .frame(maxWidth: 440)
                .presentationDetents([.height(150)])
                .presentationDragIndicator(.visible)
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
        .onReceive(NotificationCenter.default.publisher(for: .openTuneShowNowPlaying)) { _ in
            pane = .cover
        }
        .onReceive(NotificationCenter.default.publisher(for: .openTuneShowLyrics)) { _ in
            pane = .lyrics
        }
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
                LyricsPane(onDismissLyrics: { pane = .cover }, artworkTint: activeTint)
            case .queue:
                QueuePane(onShowHistory: { activeSheet = .history })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
    }

    private var playerHeader: some View {
        ZStack {
            Text(pane == .queue ? "Up Next" : "Main")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)

            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlayerPressButtonStyle())
                .accessibilityLabel("Close player")
                .accessibilityIdentifier("now-playing-close")
                Spacer()
                optionsMenu
            }
        }
        .frame(height: 46)
        .contentShape(Rectangle())
        .accessibilityAction(.escape) { dismiss() }
        .simultaneousGesture(
            DragGesture(minimumDistance: 12, coordinateSpace: .global)
                .updating($dismissalDrag) { value, offset, _ in
                    if value.translation.height > abs(value.translation.width) {
                        offset = max(0, value.translation.height)
                    }
                }
                .onEnded { value in
                    let vertical = value.translation.height
                    guard vertical > abs(value.translation.width),
                          vertical > 100 || (vertical > 32 && value.predictedEndTranslation.height > 155) else { return }
                    dismiss()
                }
        )
    }

    private var portraitBody: some View {
        GeometryReader { geometry in
            let tight = geometry.size.height < 680
            VStack(spacing: 0) {
                playerHeader
                    .padding(.horizontal, -10)
                    .padding(.bottom, tight ? 4 : 8)

                if player.current == nil && pane == .cover {
                    emptyPlayer
                    HStack {
                        Spacer()
                        djToggleButton
                    }
                    .padding(.bottom, tight ? 0 : 4)
                } else if player.current == nil {
                    paneContent
                    HStack {
                        Spacer()
                        djToggleButton
                    }
                    .padding(.bottom, tight ? 0 : 4)
                } else if pane == .cover {
                    if dynamicTypeSize.isAccessibilitySize {
                        ScrollView {
                            VStack(spacing: 16) {
                                coverPane.aspectRatio(1, contentMode: .fit)
                                lyricPreview
                                titleRow
                                playbackDock(tight: true)
                            }
                        }
                    } else {
                        coverPane
                            .layoutPriority(1)
                        lyricPreview
                            .frame(height: tight ? 40 : 76, alignment: .leading)
                            .padding(.top, tight ? 5 : 10)
                        titleRow
                            .padding(.top, tight ? 4 : 9)
                        playbackDock(tight: tight)
                            .padding(.top, tight ? 5 : 12)
                    }
                } else {
                    paneContent
                        .clipped()
                        .layoutPriority(1)
                    playbackDock(tight: tight)
                        .padding(.top, tight ? 4 : 8)
                }
            }
            .frame(maxWidth: horizontalSizeClass == .regular ? 520 : 440)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.bottom, tight ? 0 : 7)
        }
    }

    private var compactBody: some View {
        VStack(spacing: 4) {
            playerHeader
            HStack(alignment: .center, spacing: AppSpacing.lg) {
                if player.current == nil && pane == .cover {
                    emptyPlayer
                } else {
                    paneContent
                }

                if player.current != nil {
                    ScrollView {
                        VStack(spacing: 8) {
                            if pane == .cover {
                                titleRow
                                lyricPreview
                            }
                            playbackDock(tight: true)
                        }
                    }
                    .scrollIndicators(.hidden)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            if player.current == nil {
                HStack {
                    Spacer()
                    djToggleButton
                }
            }
        }
        .padding(.horizontal, AppSpacing.lg)
    }

    private var emptyPlayer: some View {
        ContentUnavailableView(
            "Nothing Playing",
            systemImage: "music.note",
            description: Text("Pick a song from your library or search to start listening.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var lyricPreview: some View {
        if case let .synced(lines, _)? = player.lyrics, !lines.isEmpty {
            ProgressReader { progress in
                let index = lines.activeIndex(Int64(progress.position * 1_000))
                if lines.indices.contains(index) {
                    Button { pane = .lyrics } label: {
                        Text(lines[index].text)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens full lyrics")
                }
            }
        }
    }

    private func playbackDock(tight: Bool) -> some View {
        VStack(spacing: tight ? 8 : 21) {
            PlayerSeekBar(
                scrub: $scrub,
                tint: activeTint,
                repeatSection: player.repeatSection,
                repeatSectionEnabled: player.repeatSectionEnabled
            )
            controls
            bottomBar
        }
    }

    private func loadArtworkPalette(for url: String?) async {
        guard let url else {
            artworkPalette = nil
            return
        }
        async let primary = ArtworkColorExtractor.shared.surfaceColor(forArtwork: url)
        async let highlight = ArtworkColorExtractor.shared.dominantColor(forArtwork: url)
        async let secondary = ArtworkColorExtractor.shared.secondaryColor(forArtwork: url)
        let (surface, vivid, accent) = await (primary, highlight, secondary)
        guard !Task.isCancelled, artworkURL == url else { return }
        let palette = PlayerArtworkPalette(url: url, primary: surface, secondary: accent ?? vivid, highlight: vivid)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.42)) {
            artworkPalette = palette
        }
    }

    private func shareURL(for song: Song) -> URL? {
        guard !song.isLocalTrack else { return nil }
        return URL(string: "https://music.youtube.com/watch?v=\(song.videoId)")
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

                Button {
                    activeSheet = .volume
                } label: {
                    Label("Volume", systemImage: "speaker.wave.2")
                }

                if haptics.isSupported {
                    Toggle(isOn: Binding(get: { haptics.isEnabled }, set: { haptics.isEnabled = $0 })) {
                        Label("Music Haptics", systemImage: "apple.haptics.and.music.note")
                    }
                }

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
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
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
            let side = max(0, min(geo.size.width, geo.size.height))
            MotionArtworkView(song: player.current, staticURL: player.current?.thumbnailUrl, size: Art.player, corner: 12)
                .frame(width: side, height: side)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.24), radius: 12, y: 5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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
                            .font(.title2.weight(.bold))
                            .tracking(-0.35)
                            .foregroundStyle(Color.white)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        SubtitleLine(text: song.artist, explicit: song.isExplicit == true, font: .callout)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                    PlayerLikeButton(song: song, tint: activeTint)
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
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            transportButton("shuffle", size: 22, label: "Shuffle", id: "now-playing-shuffle",
                            tint: player.shuffled ? activeTint : .white,
                            value: player.shuffled ? player.shuffleMode.title : String(localized: "Off")) {
                player.toggleShuffle()
            }
            Spacer(minLength: 0)
            transportButton("backward.fill", size: 37, label: "Previous track", id: "now-playing-previous-track") {
                player.previous()
            }
            Spacer(minLength: 0)
            Button {
                Haptics.impact(.medium)
                player.toggle()
            } label: {
                Group {
                    if player.isBuffering && !player.isPlaying {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 42, weight: .bold))
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .foregroundStyle(.white)
                .frame(width: 59, height: 59)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlayerPressButtonStyle())
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            .accessibilityValue(player.isBuffering && !player.isPlaying ? Text("Loading") : Text(""))
            .accessibilityIdentifier("now-playing-play-pause")
            Spacer(minLength: 0)
            transportButton("forward.fill", size: 37, label: "Next track", id: "now-playing-next-track") {
                player.next()
            }
            Spacer(minLength: 0)
            transportButton(player.repeatMode == .one ? "repeat.1" : "repeat", size: 22,
                            label: "Repeat", id: "now-playing-repeat",
                            tint: player.repeatMode == .off ? .white : activeTint,
                            value: player.repeatMode.rawValue) {
                player.repeatMode = player.repeatMode.next
            }
        }
    }

    private func transportButton(
        _ symbol: String, size: CGFloat, label: LocalizedStringKey, id: String,
        tint: Color = .white, value: String = "", action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel(label)
        .accessibilityValue(Text(value))
        .accessibilityIdentifier(id)
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            transportButton(pane == .lyrics ? "quote.bubble.fill" : "quote.bubble", size: 21,
                            label: "Lyrics", id: "now-playing-lyrics",
                            tint: pane == .lyrics ? .white : .white.opacity(0.67),
                            value: pane == .lyrics ? String(localized: "Selected") : "") {
                pane = pane == .lyrics ? .cover : .lyrics
            }
            .frame(maxWidth: .infinity)

            Image(systemName: "headphones")
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(activeTint)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
                .overlay {
                    AirPlayButton(activeTint: UIColor(activeTint))
                        .frame(width: 44, height: 44)
                        .opacity(0.02)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("AirPlay")
                        .accessibilityHint("Choose speakers, headphones, or AirPlay devices")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("now-playing-airplay")
                }
                .frame(maxWidth: .infinity)

            transportButton(pane == .queue ? "list.bullet.rectangle.fill" : "list.bullet", size: 21,
                            label: pane == .queue ? "Now Playing" : "Queue",
                            id: "now-playing-queue", tint: pane == .queue ? activeTint : .white) {
                pane = pane == .queue ? .cover : .queue
            }
            .frame(maxWidth: .infinity)

            djToggleButton
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var djToggleButton: some View {
        let isOn = djSession.isActive
        let isBusy = djSession.isGenerating

        return Button {
            Haptics.selection()
            if isOn || isBusy {
                djSession.stop()
            } else {
                djSession.start()
            }
        } label: {
            HStack(spacing: 4) {
                if isBusy && !isOn {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                }
                Text("DJ")
                    .font(.caption.weight(.bold))
            }
            .foregroundStyle(isOn ? Color.black.opacity(0.9) : Color.white.opacity(0.88))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(isOn ? activeTint : Color.white.opacity(0.14))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(isOn ? Color.clear : Color.white.opacity(0.18), lineWidth: 0.5)
            )
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .contextMenu {
            Button {
                activeSheet = .djConfig
            } label: {
                Label("Configure DJ", systemImage: "slider.horizontal.3")
            }
        }
        .accessibilityLabel("DJ")
        .accessibilityValue(isBusy ? Text("Starting") : isOn ? Text("On") : Text("Off"))
        .accessibilityHint("Double tap to turn DJ on or off. Long press to configure DJ.")
        .accessibilityIdentifier("now-playing-dj")
    }
}

struct PlayerLikeButton: View {
    @EnvironmentObject private var library: Library
    let song: Song
    let tint: Color

    var body: some View {
        let liked = library.isLiked(song)
        Button {
            Haptics.selection()
            library.toggleLike(song)
        } label: {
            Image(systemName: liked ? "checkmark.circle.fill" : "plus.circle")
                .font(.system(size: 29, weight: .medium))
                .symbolRenderingMode(.palette)
                .foregroundStyle(liked ? Color.black : tint, tint)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel(liked ? "Remove from Liked Songs" : "Like Song")
        .accessibilityIdentifier("now-playing-like")
    }
}

private struct PlayerArtworkPalette {
    let url: String
    let primary: Color?
    let secondary: Color?
    let highlight: Color?

    var control: Color {
        let choices = [primary, highlight].compactMap { $0 }
        for color in choices {
            var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
            guard UIColor(color).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil),
                  saturation > 0.16 else { continue }
            return Color(hue: Double(hue), saturation: Double(min(saturation * 0.82, 0.56)), brightness: 0.96)
        }
        return .white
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
        let trackHeight: CGFloat = isScrubbing ? 9 : 7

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

                    Rectangle()
                        .fill(.white)
                        .frame(width: width * fraction, height: trackHeight)
                }
                .frame(height: trackHeight)
                .clipShape(Capsule())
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

            HStack {
                Text(formatTime(activePosition))
                Spacer()
                Text("-" + formatTime(max(0, duration - activePosition)))
            }
            .font(.caption.monospacedDigit())
            .accessibilityHidden(true)
            .foregroundStyle(Color.white.opacity(isScrubbing ? 1 : 0.70))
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
    let primary: Color?
    let secondary: Color?
    let highlight: Color?
    let style: String
    let animated: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.scenePhase) private var scenePhase

    @State private var image: UIImage?
    @State private var imageURL: String?
    @State private var drifting = false

    private var moves: Bool {
        animated && !reduceMotion && scenePhase == .active && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private var tintStrength: Double {
        // Scale around default 0.6 so default is already vivid (1.0),
        // while still responding to the Appearance tint intensity slider.
        let intensity = AppearanceStore.shared.backdropTintIntensity
        return min(1.25, max(0.35, 0.35 + (intensity / 0.6) * 0.65))
    }

    private func boostedColor(
        _ color: Color?,
        fallback: Color,
        saturationScale: CGFloat = 1.4,
        minSaturation: CGFloat = 0.55,
        brightnessRange: ClosedRange<CGFloat> = 0.42...0.78
    ) -> Color {
        guard let color else { return fallback }
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        guard UIColor(color).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else {
            return color
        }
        guard saturation > 0.08 else {
            let clampedBrightness = min(max(brightness, brightnessRange.lowerBound * 0.6), brightnessRange.upperBound * 0.65)
            return Color(hue: Double(hue), saturation: Double(saturation), brightness: Double(clampedBrightness))
        }
        let boostedSaturation = min(1.0, max(saturation * saturationScale, minSaturation))
        let clampedBrightness = min(max(brightness, brightnessRange.lowerBound), brightnessRange.upperBound)
        return Color(hue: Double(hue), saturation: Double(boostedSaturation), brightness: Double(clampedBrightness))
    }

    var body: some View {
        let strength = tintStrength
        let baseTop = boostedColor(
            highlight ?? primary,
            fallback: Color(white: 0.16),
            saturationScale: 1.45,
            minSaturation: 0.62,
            brightnessRange: 0.46...0.76
        )
        let baseMid = boostedColor(
            primary ?? highlight,
            fallback: Color(white: 0.11),
            saturationScale: 1.4,
            minSaturation: 0.55,
            brightnessRange: 0.34...0.64
        )
        let baseBottom = boostedColor(
            secondary ?? primary ?? highlight,
            fallback: Color(white: 0.06),
            saturationScale: 1.35,
            minSaturation: 0.50,
            brightnessRange: 0.22...0.40
        )
        let glowPrimary = boostedColor(
            highlight ?? primary,
            fallback: baseTop,
            saturationScale: 1.55,
            minSaturation: 0.72,
            brightnessRange: 0.55...0.88
        )
        let glowSecondary = boostedColor(
            secondary ?? highlight,
            fallback: baseMid,
            saturationScale: 1.55,
            minSaturation: 0.72,
            brightnessRange: 0.52...0.86
        )

        ZStack {
            if style == "amoled" || reduceTransparency {
                Color.black
            } else {
                Color(white: 0.03)

                if style == "artwork", imageURL == artworkURL, let image {
                    Color.clear
                        .overlay {
                            Image(uiImage: image)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFill()
                                .scaleEffect(drifting ? 1.24 : 1.12)
                                .saturation(1.45)
                                .contrast(1.08)
                        }
                        .clipped()
                        .opacity(0.55)
                        .transition(.opacity)
                }

                LinearGradient(
                    stops: [
                        .init(color: baseTop.opacity(min(1.0, 0.88 * strength)), location: 0.0),
                        .init(color: baseMid.opacity(min(1.0, 0.78 * strength)), location: 0.48),
                        .init(color: baseBottom.opacity(min(1.0, 0.90 * strength)), location: 1.0)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                RadialGradient(
                    colors: [
                        glowPrimary.opacity(min(0.85, 0.56 * strength)),
                        glowPrimary.opacity(min(0.45, 0.22 * strength)),
                        .clear
                    ],
                    center: drifting ? UnitPoint(x: 0.24, y: 0.22) : UnitPoint(x: 0.34, y: 0.28),
                    startRadius: 20,
                    endRadius: 420
                )

                RadialGradient(
                    colors: [
                        glowSecondary.opacity(min(0.85, 0.54 * strength)),
                        glowSecondary.opacity(min(0.45, 0.20 * strength)),
                        .clear
                    ],
                    center: drifting ? UnitPoint(x: 0.78, y: 0.66) : UnitPoint(x: 0.66, y: 0.56),
                    startRadius: 20,
                    endRadius: 380
                )

                // Subtle contrast scrim so white titles, lyrics, and controls stay crisp
                // without washing out the artwork colors.
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.14), location: 0.0),
                        .init(color: Color.black.opacity(0.16), location: 0.52),
                        .init(color: Color.black.opacity(0.40), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .ignoresSafeArea()
        .task(id: [style, artworkURL ?? "", String(reduceTransparency)]) {
            guard style == "artwork", !reduceTransparency else {
                image = nil
                return
            }
            let url = artworkURL
            let blurred = await BlurredArtworkCache.shared.image(for: url)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.6)) {
                image = blurred
                imageURL = url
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
