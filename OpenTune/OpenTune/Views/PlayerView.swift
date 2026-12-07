import AVFAudio
import AVKit
import MediaPlayer
import OpenSocialKit
import OpenTuneCore
import SwiftUI
import UIKit

struct PlayerView: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var haptics: MusicHapticsManager
    @EnvironmentObject private var socialCenter: SocialCenter
    @ObservedObject private var audioExperience = AudioExperienceService.shared
    @ObservedObject private var djSession = DJSession.shared
    @ObservedObject private var voiceCoordinator = DJVoicePlaybackCoordinator.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @AppStorage("player.animatedBackground") private var animatedBackground = true
    @AppStorage("appearance.carNowPlayingView") private var carNowPlayingViewEnabled = false

    @State private var pane: Pane
    @State private var scrub: Double?
    @State private var motionBackdropActive = false
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.30, dampingFraction: 0.88)))
    private var dismissalDrag: CGFloat = 0
    @State private var activeSheet: PlayerSheet?
    @State private var playerControlsVisible = true
    @State private var controlsActivityID = UUID()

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
        case credits(Song)
        case social(SocialDestination)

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
            case .credits(let song): return "credits-\(song.videoId)"
            case .social(let destination): return "social-\(String(describing: destination))"
            }
        }
    }

    init(initialPane: Pane = .cover) {
        _pane = State(initialValue: initialPane)
    }

    enum Pane: String, Identifiable, CaseIterable {
        case cover = "Cover"
        case lyrics = "Lyrics"
        case queue = "Queue"

        var id: String { rawValue }

        /// Segment title for the top picker. The stored raw values stay as
        /// they were; only what the listener reads changes.
        var title: String {
            switch self {
            case .cover: return String(localized: "Now Playing")
            case .lyrics: return String(localized: "Lyrics")
            case .queue: return String(localized: "Queue")
            }
        }
    }

    private var artworkURL: String? { player.current?.thumbnailUrl }

    /// Controls are tinted with the app accent. The screen background is the
    /// artwork itself (`NowPlayingBackdrop`); no extracted colour palette is
    /// ever used behind the player.
    private var activeTint: Color { AppTheme.accent }
    private var playerChromeVisible: Bool { pane != .lyrics || playerControlsVisible }
    private var carNowPlayingActive: Bool { carNowPlayingViewEnabled }

    var body: some View {
        Group {
            if carNowPlayingActive {
                NowPlayingCarView()
            } else if verticalSizeClass == .compact {
                compactBody
            } else if !animatedBackground {
                staticPortraitBody
            } else {
                portraitBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if carNowPlayingActive {
                Color.black
            } else {
                NowPlayingBackdrop(
                    song: player.current,
                    artworkURL: artworkURL,
                    animated: animatedBackground,
                    motionActive: $motionBackdropActive
                )
            }
        }
        .openTuneScrollEdgeEffects()
        // The player is the top-most presentation of its own backdrop; the
        // covered flag that pauses animations behind it never applies here.
        .motionArtworkCovered(false)
        .offset(y: reduceMotion ? 0 : dismissalDrag)
        .adaptiveAnimation(.spring(response: 0.38, dampingFraction: 0.92), value: pane, reduceMotion: reduceMotion)
        .task(id: player.current?.videoId) {
            NowPlayingSnapshot.current = player.current
            motionBackdropActive = false
            await MotionArtworkManager.shared.preload(next: player.upNext.first)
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
            case .credits(let song):
                SongCreditsView(song: song)
            case .social(let destination):
                RoutedStack {
                    SocialDestinationView(destination: destination)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { activeSheet = nil }
                            }
                        }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openTuneShowNowPlaying)) { _ in
            pane = .cover
        }
        .onReceive(NotificationCenter.default.publisher(for: .openTuneShowLyrics)) { _ in
            pane = .lyrics
        }
        .onAppear { scheduleControlsAutoHide() }
        .onChange(of: pane) { _, _ in revealPlayerControls() }
        .onChange(of: player.current?.videoId) { _, _ in revealPlayerControls() }
        .simultaneousGesture(TapGesture().onEnded { revealPlayerControls() })
        .environment(\.openRoute) { route in
            activeSheet = .route(route)
        }
        .offlinePlaybackAlert(player: player)
        .preferredColorScheme(.dark)
    }

    private func paneContent(staticLyrics: Bool = false) -> some View {
        Group {
            switch pane {
            case .cover:
                coverPane
            case .lyrics:
                LyricsPane(
                    controlsVisible: $playerControlsVisible,
                    onUserScrollUp: revealPlayerControls,
                    onDismissLyrics: { pane = .cover },
                    onAddToPlaylist: { song in activeSheet = .addToPlaylist(song) },
                    artworkTint: activeTint,
                    isStaticLayout: staticLyrics
                )
            case .queue:
                QueuePane(onShowHistory: { activeSheet = .history })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
    }

    private var playerHeader: some View {
        ZStack {
            Group {
                if motionBackdropActive, pane == .cover, let song = player.current {
                    // The animated arrangement centres the song title instead
                    // of the playback source chip.
                    Text(song.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                        .transition(.opacity)
                } else if !djSession.isActive, let source = player.playbackSource, source != .dj {
                    PlaybackSourceButton(source: source) {
                        dismiss()
                    }
                }
            }
            .padding(.horizontal, 58)

            HStack(spacing: AppSpacing.xs) {
                headerButton("chevron.down", label: "Close player", id: "now-playing-close") {
                    dismiss()
                }

                Spacer(minLength: 0)

                optionsMenu
            }
        }
        .frame(height: 46)
        .contentShape(Rectangle())
        .accessibilityAction(.escape) { dismiss() }
        .simultaneousGesture(dismissalDragGesture)
    }

    private var dismissalDragGesture: some Gesture {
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
    }

    private func headerButton(
        _ symbol: String,
        label: LocalizedStringKey,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .contentShape(Circle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .liquidGlass(in: Circle(), interactive: true)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private var portraitBody: some View {
        GeometryReader { geometry in
            let tight = geometry.size.height < 680
            VStack(spacing: 0) {
                if playerChromeVisible {
                    playerHeader
                        .padding(.bottom, tight ? 4 : 8)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }

                if player.current == nil && pane == .cover {
                    emptyPlayer
                } else if player.current == nil {
                    paneContent()
                } else if pane == .cover {
                    if dynamicTypeSize.isAccessibilitySize {
                        ScrollView {
                            VStack(spacing: 16) {
                                if motionBackdropActive {
                                    Color.clear.frame(height: 60)
                                } else {
                                    coverPane.aspectRatio(1, contentMode: .fit)
                                }
                                if playerChromeVisible {
                                    lyricPreview
                                    titleRow
                                    playbackDock(tight: true)
                                }
                            }
                        }
                    } else {
                        if motionBackdropActive {
                            // The motion artwork is the background itself, so
                            // the interface leaves it the top of the screen and
                            // settles onto the scrim below.
                            Spacer(minLength: tight ? 12 : 28)
                                .transition(.opacity)
                        } else {
                            coverPane
                                .layoutPriority(1)
                        }
                        if playerChromeVisible {
                            lyricPreview
                                .frame(height: tight ? 40 : 76, alignment: .leading)
                                .padding(.top, tight ? 5 : 10)
                            titleRow
                                .padding(.top, tight ? 4 : 9)
                            playbackDock(tight: tight)
                                .padding(.top, tight ? 5 : 12)
                        }
                    }
                } else {
                    paneContent()
                        .clipped()
                        .layoutPriority(1)
                    if playerChromeVisible {
                        playbackDock(tight: tight)
                            .padding(.top, tight ? 4 : 8)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .frame(maxWidth: horizontalSizeClass == .regular ? 520 : 440)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.bottom, tight ? 0 : 7)
        }
        // The interface settles from the square artwork arrangement into the
        // full-bleed animated one (and back) as a song's artwork is resolved.
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.38), value: motionBackdropActive)
    }

    private var compactBody: some View {
        VStack(spacing: 4) {
            if playerChromeVisible {
                playerHeader
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
            HStack(alignment: .center, spacing: AppSpacing.lg) {
                if player.current == nil && pane == .cover {
                    emptyPlayer
                } else {
                    paneContent()
                }

                if player.current != nil {
                    ScrollView {
                        VStack(spacing: 8) {
                            if pane == .cover && playerChromeVisible {
                                titleRow
                                lyricPreview
                            }
                            if playerChromeVisible {
                                playbackDock(tight: true)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .padding(.horizontal, AppSpacing.lg)
    }

    private var staticPortraitBody: some View {
        GeometryReader { geometry in
            let tight = geometry.size.height < 680
            VStack(spacing: 0) {
                staticHeader
                    .padding(.bottom, tight ? 2 : 6)

                if player.current == nil && pane == .cover {
                    emptyPlayer
                } else if player.current == nil {
                    paneContent(staticLyrics: true)
                        .clipped()
                        .layoutPriority(1)
                    staticDock(tight: tight)
                        .padding(.top, tight ? 4 : 8)
                } else if pane == .cover {
                    if dynamicTypeSize.isAccessibilitySize {
                        ScrollView {
                            VStack(spacing: 16) {
                                coverPane.aspectRatio(1, contentMode: .fit)
                                staticArtistName
                                staticTitleRow
                                staticDock(tight: true)
                            }
                        }
                    } else {
                        coverPane
                            .layoutPriority(1)
                        staticArtistName
                            .padding(.top, tight ? 10 : 20)
                        staticTitleRow
                            .padding(.top, tight ? 14 : 28)
                        staticDock(tight: tight)
                            .padding(.top, tight ? 10 : 20)
                    }
                } else {
                    paneContent(staticLyrics: true)
                        .clipped()
                        .layoutPriority(1)
                    staticDock(tight: tight)
                        .padding(.top, tight ? 4 : 8)
                }
            }
            .frame(maxWidth: horizontalSizeClass == .regular ? 520 : 440)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.bottom, tight ? 0 : 7)
        }
    }

    private var staticHeader: some View {
        ZStack {
            if let title = staticHeaderTitle {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 58)
            }

            HStack(spacing: AppSpacing.xs) {
                headerButton("chevron.down", label: "Close player", id: "now-playing-close") {
                    dismiss()
                }

                Spacer(minLength: 0)

                optionsMenu
            }
        }
        .frame(height: 46)
        .contentShape(Rectangle())
        .accessibilityAction(.escape) { dismiss() }
        .simultaneousGesture(dismissalDragGesture)
    }

    private var staticHeaderTitle: String? {
        if let source = player.playbackSource {
            return source.title
        }
        return player.current?.title
    }

    private var staticArtistName: some View {
        Group {
            if let song = player.current {
                Text(staticMainArtist(song: song))
                    .font(.title.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func staticMainArtist(song: Song) -> String {
        let separators = [",", " feat.", " feat ", " ft.", " ft ", " featuring ", " • ", ";"]
        var cut = song.artist.startIndex
        for separator in separators {
            var searchFrom = song.artist.startIndex
            while let range = song.artist.range(of: separator, options: .caseInsensitive, range: searchFrom..<song.artist.endIndex) {
                if range.upperBound > cut {
                    cut = range.upperBound
                }
                searchFrom = range.upperBound
            }
        }
        let name = song.artist[cut...].trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? song.artist : name
    }

    @ViewBuilder
    private var staticTitleRow: some View {
        if let song = player.current {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack(alignment: .center, spacing: AppSpacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.title.weight(.bold))
                            .textCase(.uppercase)
                            .tracking(-0.35)
                            .foregroundStyle(Color.white)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        SubtitleLine(text: song.artist, explicit: song.isExplicit == true, font: .callout)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                    PlayerLikeDislikeButtons(song: song)
                }

                if djSession.isActive, djSession.isSessionPick(song) {
                    djStatusChip
                }

                if socialCenter.isInLiveSocialSession {
                    activeSocialSessionChip
                }

                playerErrorLabel
            }
        }
    }

    private func staticDock(tight: Bool) -> some View {
        VStack(spacing: tight ? 8 : 12) {
            PlayerSeekBar(
                scrub: $scrub,
                tint: activeTint,
                repeatSection: player.repeatSection,
                repeatSectionEnabled: player.repeatSectionEnabled
            )
            staticControls
            staticBottomRow
                .padding(.top, tight ? 4 : 10)
        }
    }

    private var staticControls: some View {
        HStack(spacing: 0) {
            Button {
                Haptics.selection()
                ShuffleModePresenter.shared.activate(for: player)
            } label: {
                VStack(spacing: 3) {
                    ShuffleModeIcon(mode: player.shuffleMode, isShuffled: player.shuffled, size: 19)
                    Circle()
                        .fill(activeTint)
                        .frame(width: 4, height: 4)
                        .opacity(player.shuffled ? 1 : 0)
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlayerPressButtonStyle())
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Shuffle")
            .accessibilityValue(Text(player.shuffled ? player.shuffleMode.title : String(localized: "Off")))
            .accessibilityIdentifier("now-playing-shuffle")
            transportButton("backward.fill", size: 34, label: "Previous track", id: "now-playing-previous-track") {
                player.previous()
            }
            .frame(maxWidth: .infinity)
            playPauseButton(iconSize: 44)
                .frame(maxWidth: .infinity)
            transportButton("forward.fill", size: 34, label: "Next track", id: "now-playing-next-track") {
                player.next()
            }
            .frame(maxWidth: .infinity)
            transportButton(player.repeatMode == .one ? "repeat.1" : "repeat", size: 19,
                            label: "Repeat", id: "now-playing-repeat",
                            tint: player.repeatMode == .off ? .white : activeTint,
                            value: player.repeatMode.rawValue) {
                player.repeatMode = player.repeatMode.next
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    private var staticBottomRow: some View {
        HStack(spacing: 0) {
            lyricsButton
                .frame(maxWidth: .infinity)
            staticAirPlayControl
                .frame(maxWidth: .infinity)
            queueButton
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    private var staticAirPlayControl: some View {
        Image(systemName: "airplayvideo")
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(.white)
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
                            .padding(.horizontal, AppSpacing.md)
                            .padding(.vertical, AppSpacing.sm)
                            .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
                            .id(lines[index].text)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                            .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: lines[index].text)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens full lyrics")
                }
            }
        }
    }

    private func playbackDock(tight: Bool) -> some View {
        VStack(spacing: tight ? AppSpacing.xs : AppSpacing.sm) {
            PlayerSeekBar(
                scrub: $scrub,
                tint: activeTint,
                repeatSection: player.repeatSection,
                repeatSectionEnabled: player.repeatSectionEnabled
            )
            controls
            bottomBar
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, tight ? AppSpacing.xs : AppSpacing.sm)
        .frame(maxWidth: .infinity)
        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous))
    }

    private func revealPlayerControls() {
        controlsActivityID = UUID()
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) {
            playerControlsVisible = true
        }
        scheduleControlsAutoHide()
    }

    private func scheduleControlsAutoHide() {
        guard pane == .lyrics, !carNowPlayingActive, animatedBackground else { return }
        let activityID = UUID()
        controlsActivityID = activityID
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            guard controlsActivityID == activityID, player.current != nil, pane == .lyrics, !carNowPlayingActive else { return }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.32)) {
                playerControlsVisible = false
            }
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
            Section("Player View") {
                Button {
                    pane = .queue
                } label: {
                    Label("Queue", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
            }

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
                Menu {
                    Button {
                        Haptics.selection()
                        ShuffleModePresenter.shared.activate(for: player)
                    } label: {
                        Label(player.shuffled ? "Shuffle · \(player.shuffleMode.title)" : "Shuffle", systemImage: "shuffle")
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
                } label: {
                    Label("Playback", systemImage: "play.circle")
                }

                Menu {
                    if let song = player.current {
                        Button {
                            activeSheet = .addToPlaylist(song)
                        } label: {
                            Label("Add to Playlist", systemImage: "text.badge.plus")
                        }
                        SongOfflineMenuItems(song: song) {
                            activeSheet = .editInfo(song.videoId)
                        }
                        Divider()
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
                        Button {
                            activeSheet = .credits(song)
                        } label: {
                            Label("View Credits", systemImage: "text.quote")
                        }
                        if let shareURL = shareURL(for: song) {
                            ShareLink(item: shareURL, subject: Text(song.title), message: Text(verbatim: "\(song.title) — \(song.artist)")) {
                                Label("Share Track", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                } label: {
                    Label("Song", systemImage: "music.note")
                }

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
                    Toggle(isOn: $animatedBackground) {
                        Label("Motion Artwork Backdrop", systemImage: "sparkles.tv")
                    }
                } label: {
                    Label("Audio & Device", systemImage: "waveform")
                }

                if FeatureFlags.isEnabled(FeatureFlags.socialFeatures) {
                    Menu {
                        Button {
                            if let active = socialCenter.activeSharedSession {
                                activeSheet = .social(.sharedPlaylistSession(id: active.id))
                            } else {
                                activeSheet = .social(.sharedPlaylists)
                            }
                        } label: {
                            Label(
                                socialCenter.activeSharedSession != nil ? "Open Shared Playlist" : "Start Shared Playlists",
                                systemImage: "waveform.badge.plus"
                            )
                        }
                        Button {
                            Task {
                                let activity = OpenTuneListeningActivity(
                                    title: player.current?.title ?? "OpenTune Listening Session",
                                    subtitle: player.current?.artist,
                                    initialTrack: player.current?.toSocialTrackRef()
                                )
                                _ = try? await socialCenter.ecosystem.sharePlayService.activate(activity: activity)
                            }
                        } label: {
                            Label("SharePlay", systemImage: "shareplay")
                        }
                        Button {
                            activeSheet = .social(.musicDrop)
                        } label: {
                            Label("Music Drop", systemImage: "dot.radiowaves.left.and.right")
                        }
                        if let song = player.current, let shareURL = shareURL(for: song) {
                            ShareLink(item: shareURL, subject: Text(song.title), message: Text(verbatim: "\(song.title) — \(song.artist)")) {
                                Label("Share Song", systemImage: "square.and.arrow.up")
                            }
                        }
                    } label: {
                        Label("Social", systemImage: "person.2.fill")
                    }
                }

                Menu {
                    Button {
                        activeSheet = .trackInfo
                    } label: {
                        Label("Track Info & Quality", systemImage: "waveform.path.ecg")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(width: 42, height: 42)
                .contentShape(Circle())
                .liquidGlass(in: Circle(), interactive: true)
        }
        .accessibilityLabel("Player options")
        .accessibilityValue(sleepIsOn ? Text("Sleep timer on") : Text("Sleep timer off"))
        .accessibilityIdentifier("now-playing-options")
    }

    private var coverPane: some View {
        GeometryReader { geo in
            let side = max(0, min(geo.size.width, geo.size.height))
            // The square shows the still artwork only. Motion artwork is the
            // backdrop itself (`MotionArtworkBackground`): it must never be
            // demoted to a small video inside an artwork container, and two
            // presenters would fight over which one is allowed to play.
            Artwork(url: player.current?.thumbnailUrl, size: Art.player, corner: 12)
                .frame(width: side, height: side)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.34), radius: 22, y: 12)
                .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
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

                    AudioExperienceBadge(song: song)

                    HStack(spacing: AppSpacing.xxs) {
                        PlayerAddToPlaylistButton(tint: activeTint) {
                            activeSheet = .addToPlaylist(song)
                        }
                        PlayerLibraryButton(song: song, tint: activeTint)
                    }
                }

                if djSession.isActive, djSession.isSessionPick(song) {
                    djStatusChip
                }

                if socialCenter.isInLiveSocialSession {
                    activeSocialSessionChip
                }

                playerErrorLabel
            }
        }
    }

    @ViewBuilder
    private var playerErrorLabel: some View {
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

    /// Live DJ state under the title: what the session is playing toward, the
    /// real speaking indicator, and a tap target for the full DJ controls.
    private var djStatusChip: some View {
        Button {
            Haptics.selection()
            activeSheet = .djConfig
        } label: {
            HStack(spacing: 6) {
                if voiceCoordinator.voiceState == .speaking {
                    DJVoiceSpeakingIndicator()
                        .frame(width: 12)
                } else if djSession.isGenerating {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .bold))
                }
                Text(djSession.isActive ? djSession.direction.title : String(localized: "DJ is starting"))
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.14), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(djSession.isActive ? "DJ session: \(djSession.direction.title)" : "DJ is starting")
        .accessibilityHint("Opens the DJ controls")
        .accessibilityIdentifier("now-playing-dj-status")
    }

    private var activeSocialSessionChip: some View {
        Button {
            Haptics.selection()
            if let session = socialCenter.activeSharedSession {
                activeSheet = .social(.sharedPlaylistSession(id: session.id))
            } else {
                activeSheet = .social(.sharedPlaylists)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: socialCenter.activeSharedSession != nil ? "person.2.wave.2.fill" : "shareplay")
                    .font(.system(size: 11, weight: .bold))
                if let session = socialCenter.activeSharedSession {
                    Text("\(session.title) · \(session.participants.filter(\.isConnected).count)")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                } else {
                    Text("SharePlay · \(socialCenter.ecosystem.sharePlayService.activeParticipantIds.count)")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.14), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Active social listening session")
        .accessibilityHint("Opens live Shared Playlist controls")
    }

    private var controls: some View {
        HStack(spacing: 0) {
            transportButton("shuffle", size: 19, label: "Shuffle", id: "now-playing-shuffle",
                            tint: player.shuffled ? activeTint : .white,
                            value: player.shuffled ? player.shuffleMode.title : String(localized: "Off")) {
                ShuffleModePresenter.shared.activate(for: player)
            }
            .frame(maxWidth: .infinity)
            transportButton("backward.fill", size: 31, label: "Previous track", id: "now-playing-previous-track") {
                player.previous()
            }
            .frame(maxWidth: .infinity)
            playPauseButton(iconSize: 36)
                .frame(maxWidth: .infinity)
            transportButton("forward.fill", size: 31, label: "Next track", id: "now-playing-next-track") {
                player.next()
            }
            .frame(maxWidth: .infinity)
            transportButton(player.repeatMode == .one ? "repeat.1" : "repeat", size: 19,
                            label: "Repeat", id: "now-playing-repeat",
                            tint: player.repeatMode == .off ? .white : activeTint,
                            value: player.repeatMode.rawValue) {
                player.repeatMode = player.repeatMode.next
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: 340)
        .frame(maxWidth: .infinity)
    }

    private func playPauseButton(iconSize: CGFloat) -> some View {
        Button {
            Haptics.impact(.medium)
            player.toggle()
        } label: {
            Group {
                if player.isBuffering && !player.isPlaying {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: iconSize, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .foregroundStyle(.white)
            .frame(width: iconSize + 16, height: iconSize + 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
        .accessibilityValue(player.isBuffering && !player.isPlaying ? Text("Loading") : Text(""))
        .accessibilityIdentifier("now-playing-play-pause")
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

    private var hapticsButton: some View {
        let supported = haptics.isSupported
        let enabled = supported && haptics.isEnabled
        return Button {
            Haptics.selection()
            haptics.isEnabled.toggle()
        } label: {
            Image(systemName: enabled ? "apple.haptics.and.music.note" : "apple.haptics.and.music.note.slash")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(enabled ? Color.white : Color.white.opacity(supported ? 0.62 : 0.30))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .disabled(!supported)
        .accessibilityLabel("Music Haptics")
        .accessibilityValue(Text(haptics.isEnabled ? String(localized: "On") : String(localized: "Off")))
        .accessibilityHint(supported ? Text("Turns Music Haptics on or off") : Text("This device doesn't support haptics"))
        .accessibilityIdentifier("now-playing-haptics")
    }

    /// DJ controls are available here only for a session started from Library.
    @ViewBuilder
    private var djButton: some View {
        if djSession.isActive || djSession.isGenerating {
            Button {
                Haptics.impact(.medium)
                activeSheet = .djConfig
            } label: {
                Group {
                    if voiceCoordinator.voiceState == .speaking {
                        DJVoiceSpeakingIndicator()
                            .frame(width: 22, height: 22)
                    } else if djSession.isGenerating {
                        ProgressView().controlSize(.small).tint(.white)
                    } else {
                        Image(systemName: "waveform")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlayerPressButtonStyle())
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.45)
                    .onEnded { _ in activeSheet = .djConfig }
            )
            .accessibilityLabel("DJ")
            .accessibilityValue(djSession.isActive ? Text(String(localized: "On")) : Text(String(localized: "Starting")))
            .accessibilityHint("Opens the DJ controls. Touch and hold to open the DJ menu.")
            .accessibilityIdentifier("now-playing-dj")
        }
    }

    /// Secondary controls stay symbol-only and evenly spaced, as in the
    /// reference layout: lyrics, haptics, output devices, queue and DJ.
    private var bottomBar: some View {
        HStack(spacing: 0) {
            lyricsButton
                .frame(maxWidth: .infinity)
            hapticsButton
                .frame(maxWidth: .infinity)
            airPlayControl
                .frame(maxWidth: .infinity)
            queueButton
                .frame(maxWidth: .infinity)
            djButton
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    private var lyricsButton: some View {
        Button {
            Haptics.selection()
            pane = pane == .lyrics ? .cover : .lyrics
        } label: {
            Image(systemName: pane == .lyrics ? "quote.bubble.fill" : "quote.bubble")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel("Lyrics")
        .accessibilityValue(pane == .lyrics ? Text("On") : Text("Off"))
        .accessibilityHint("Shows or hides lyrics")
        .accessibilityIdentifier("now-playing-lyrics")
    }

    private var queueButton: some View {
        Button {
            Haptics.selection()
            pane = .queue
        } label: {
            Image(systemName: "list.bullet")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel("Queue")
        .accessibilityValue(pane == .queue ? Text("On") : Text("Off"))
        .accessibilityHint("Shows the queue")
        .accessibilityIdentifier("now-playing-queue")
    }

    private var airPlayControl: some View {
        Image(systemName: "headphones")
            .font(.system(size: 18, weight: .medium))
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
            Image(systemName: liked ? "heart.fill" : "heart")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(liked ? tint : Color.white.opacity(0.72))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel(liked ? "Remove from Liked Songs" : "Like Song")
        .accessibilityIdentifier("now-playing-like")
    }
}

struct PlayerLikeDislikeButtons: View {
    @EnvironmentObject private var library: Library
    @ObservedObject private var musicMemory = MusicMemoryManager.shared
    let song: Song

    var body: some View {
        HStack(spacing: 6) {
            dislikeButton
            likeButton
        }
    }

    private var isLiked: Bool { library.isLiked(song) }
    private var isDisliked: Bool { musicMemory.feedback(for: song) < 0 }

    private var dislikeButton: some View {
        Button {
            Haptics.selection()
            if isDisliked {
                musicMemory.setFeedback(0, for: song)
            } else {
                if isLiked {
                    library.toggleLike(song)
                }
                musicMemory.setFeedback(-1, for: song)
            }
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(isDisliked ? Color.white.opacity(0.16) : Color.clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel(isDisliked ? "Remove dislike" : "Dislike song")
        .accessibilityHint("Records that you don't like this song")
        .accessibilityIdentifier("now-playing-dislike")
    }

    private var likeButton: some View {
        Button {
            Haptics.selection()
            library.toggleLike(song)
        } label: {
            Image(systemName: "checkmark")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(isLiked ? .black : .white)
                .frame(width: 46, height: 46)
                .background(isLiked ? Color(red: 30 / 255, green: 215 / 255, blue: 96 / 255) : Color.clear, in: Circle())
                .overlay {
                    if !isLiked {
                        Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel(isLiked ? "Remove from Liked Songs" : "Like Song")
        .accessibilityIdentifier("now-playing-like-check")
    }
}

struct PlayerLibraryButton: View {
    @EnvironmentObject private var library: Library
    let song: Song
    let tint: Color

    var body: some View {
        let isSaved = library.isSavedSong(song)
        Button(role: isSaved ? .destructive : nil) {
            Haptics.selection()
            library.toggleSavedSong(song)
        } label: {
            Image(systemName: "music.pages")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(isSaved ? AppTheme.destructive : Color.white.opacity(0.72))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .tint(isSaved ? AppTheme.destructive : tint)
        .accessibilityLabel(isSaved ? "Remove from Library" : "Add to Library")
        .accessibilityIdentifier("now-playing-library")
    }
}

struct PlayerAddToPlaylistButton: View {
    let tint: Color
    var identifier = "now-playing-add-to-playlist"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel("Add to Playlist")
        .accessibilityIdentifier(identifier)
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

            HStack(spacing: 0) {
                Text(formatTime(activePosition))
                Spacer()
                Text("-" + formatTime(max(0, duration - activePosition)))
            }
            .font(.caption2.monospacedDigit())
            .accessibilityHidden(true)
            .foregroundStyle(Color.white.opacity(isScrubbing ? 0.95 : 0.70))
            .adaptiveAnimation(.easeOut(duration: 0.2), value: isScrubbing, reduceMotion: reduceMotion)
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
                            // The queue can change between the list snapshot and
                            // the delete callback (autoplay appends, another
                            // scene edits it); a stale local offset must never
                            // index past the array.
                            let mapped = IndexSet(localOffsets.compactMap {
                                manuallyQueued.indices.contains($0) ? manuallyQueued[$0].offset : nil
                            })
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
                            let mapped = IndexSet(localOffsets.compactMap {
                                autoplayUpcoming.indices.contains($0) ? autoplayUpcoming[$0].offset : nil
                            })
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
                case let .concerts(artistName, artistId): ConcertsView(artistName: artistName, artistId: artistId)
                case let .artistSongs(name, browseId): ArtistSongsView(name: name, browseId: browseId)
                case let .shelf(browseId, title): CollectionShelfView(browseId: browseId, initialTitle: title)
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

struct PlaybackSourceButton: View {
    let source: PlaybackSource
    let onDismissPlayer: () -> Void

    @Environment(\.openRoute) private var openRoute
    @Environment(\.openLibraryDestination) private var openLibraryDestination

    var body: some View {
        Button {
            Haptics.selection()
            onDismissPlayer()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                switch source {
                case .route(_, _, let route):
                    openRoute?(route)
                case .library(_, _, let destination):
                    openLibraryDestination?(destination)
                case .dj:
                    break
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: source.icon)
                    .font(.caption.weight(.semibold))
                Text(source.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 12)
            .frame(height: 36)
            .liquidGlass(in: Capsule(), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Playing from \(source.title)")
        .accessibilityHint("Opens \(source.title)")
    }
}
