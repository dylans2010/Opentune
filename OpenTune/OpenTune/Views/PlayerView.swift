import AVFAudio
import AVKit
import MediaPlayer
import OpenSocialKit
import OpenTuneCore
import SwiftUI
import UIKit

/// The player follows one arrangement: a dark, neutral backdrop, the artwork,
/// the artist, the title, and the playback dock. Nothing from the artwork is
/// ever drawn behind the text, so every label stays readable over any cover.
struct PlayerView: View {
    static let artworkGeometryID = "nowPlayingArtwork"

    @Namespace private var artworkNamespace
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var haptics: MusicHapticsManager
    @EnvironmentObject private var socialCenter: SocialCenter
    @ObservedObject private var djSession = DJSession.shared
    @ObservedObject private var voiceCoordinator = DJVoicePlaybackCoordinator.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @AppStorage("player.animatedBackground") private var animatedBackground = true
    @AppStorage("appearance.carNowPlayingView") private var carNowPlayingViewEnabled = false

    @State private var pane: Pane
    @State private var paneIsMovingForward = true
    @State private var scrub: Double?
    @State private var motionBackdropActive = false
    @State private var activeSheet: PlayerSheet?
    @State private var djLongPressAt: Date?
    private let dismissal: PlayerDismissalCoordinator

    private enum PlayerSheet: Identifiable {
        case audioSettings
        case transitionStudio
        case sectionRepeat
        case trackInfo
        case volume
        case airplay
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
            case .airplay: return "airplay"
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

    init(initialPane: Pane = .cover, dismissal: PlayerDismissalCoordinator) {
        _pane = State(initialValue: initialPane)
        self.dismissal = dismissal
    }

    enum Pane: String, Identifiable, CaseIterable {
        case cover = "Cover"
        case lyrics = "Lyrics"
        case queue = "Queue"

        var id: String { rawValue }

        /// Segment title for the pane controls. The stored raw values stay as
        /// they were; only what the listener reads changes.
        var title: String {
            switch self {
            case .cover: return String(localized: "Now Playing")
            case .lyrics: return String(localized: "Lyrics")
            case .queue: return String(localized: "Queue")
            }
        }

        var order: Int {
            switch self {
            case .cover: return 0
            case .lyrics: return 1
            case .queue: return 2
            }
        }
    }

    /// Controls keep the app accent. The background is a neutral dark surface
    /// (`NowPlayingBackdrop`); no extracted colour palette is ever used.
    private var activeTint: Color { AppTheme.accent }
    private var carNowPlayingActive: Bool { carNowPlayingViewEnabled }

    private var paneAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.92)
    }

    private func requestDismiss() {
        if reduceMotion {
            dismissal.translation = dismissal.containerHeight > 0 ? dismissal.containerHeight : 1600
        }
        dismissal.requestCoordinatedDismiss()
    }

    private func cancelDismissalDrag() {
        if reduceMotion {
            dismissal.translation = 0
        } else {
            dismissal.cancelDrag()
        }
    }

    private func setPane(_ newPane: Pane) {
        guard newPane != pane else { return }
        paneIsMovingForward = newPane.order > pane.order
        withAnimation(paneAnimation) {
            pane = newPane
        }
    }

    private var paneSlideTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .move(edge: paneIsMovingForward ? .trailing : .leading).combined(with: .opacity),
            removal: .opacity.combined(with: .scale(scale: 0.98))
        )
    }

    var body: some View {
        GeometryReader { geometry in
            DismissalTransformView(dismissal: dismissal, reduceMotion: reduceMotion) {
                Group {
                    if carNowPlayingActive {
                        NowPlayingCarView()
                    } else if verticalSizeClass == .compact {
                        compactBody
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
                            animated: animatedBackground,
                            motionActive: $motionBackdropActive
                        )
                    }
                }
            }
            .onAppear { dismissal.containerHeight = geometry.size.height }
            .onChange(of: geometry.size.height) { _, newHeight in
                dismissal.containerHeight = newHeight
            }
        }
        .openTuneScrollEdgeEffects()
        // The player is the top-most presentation of its own backdrop; the
        // covered flag that pauses animations behind it never applies here.
        .motionArtworkCovered(false)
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
            case .airplay:
                VStack(spacing: 14) {
                    Text("Speakers").font(.headline)
                    Text("Choose where this plays.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.subtle)
                    AirPlayButton(activeTint: UIColor(activeTint))
                        .frame(width: 64, height: 64)
                }
                .padding(24)
                .frame(maxWidth: 440)
                .presentationDetents([.height(190)])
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
            setPane(.cover)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openTuneShowLyrics)) { _ in
            setPane(.lyrics)
        }
        .environment(\.openRoute) { route in
            activeSheet = .route(route)
        }
        .offlinePlaybackAlert(player: player)
        .preferredColorScheme(.dark)
    }

    // MARK: - Arrangement

    private var portraitBody: some View {
        GeometryReader { geometry in
            let tight = geometry.size.height < 760
            VStack(spacing: 0) {
                playerHeader
                    .padding(.top, tight ? 0 : 4)

                if player.current == nil {
                    emptyPlayer
                } else if dynamicTypeSize.isAccessibilitySize {
                    ScrollView {
                        VStack(spacing: 18) {
                            if pane == .cover {
                                coverPane
                                artistName
                                titleRow
                            } else {
                                paneContent
                                    .frame(height: 420)
                            }
                            playerDock(tight: true)
                        }
                    }
                    .scrollIndicators(.hidden)
                } else if pane == .cover {
                    coverPane
                        .frame(maxHeight: tight ? geometry.size.height * 0.42 : .infinity)
                        .padding(.top, tight ? 8 : 14)
                        .layoutPriority(1)

                    artistName
                        .padding(.top, tight ? 12 : 18)

                    Spacer(minLength: tight ? 8 : 12)

                    titleRow

                    playerDock(tight: tight)
                        .padding(.top, tight ? 16 : 22)
                } else {
                    paneContent
                        .padding(.top, tight ? 6 : 12)
                        .clipped()
                        .layoutPriority(1)

                    playerDock(tight: tight)
                        .padding(.top, tight ? 10 : 14)
                }
            }
            .frame(maxWidth: horizontalSizeClass == .regular ? 520 : .infinity)
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, tight ? 2 : 10)
        }
    }

    private var compactBody: some View {
        VStack(spacing: 2) {
            playerHeader

            HStack(alignment: .center, spacing: AppSpacing.lg) {
                if player.current == nil {
                    emptyPlayer
                } else {
                    if pane == .cover {
                        coverPane
                    } else {
                        paneContent
                    }

                    ScrollView {
                        VStack(spacing: 10) {
                            titleRow
                            playerDock(tight: true)
                        }
                    }
                    .scrollIndicators(.hidden)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .padding(.horizontal, AppSpacing.lg)
    }

    // MARK: - Header

    private var headerTitle: String {
        if let source = player.playbackSource {
            return source.title
        }
        return player.current?.title ?? ""
    }

    private var playerHeader: some View {
        ZStack {
            Text(headerTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 64)

            HStack(spacing: AppSpacing.xs) {
                headerButton("chevron.down", label: "Close player", id: "now-playing-close") {
                    requestDismiss()
                }

                Spacer(minLength: 0)

                optionsMenu
            }
        }
        .frame(height: 46)
        .contentShape(Rectangle())
        .accessibilityAction(.escape) { requestDismiss() }
        .simultaneousGesture(dismissalDragGesture)
    }

    private var dismissalDragGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { value in
                guard value.translation.height > abs(value.translation.width) else { return }
                dismissal.updateDrag(max(0, value.translation.height))
            }
            .onEnded { value in
                let vertical = value.translation.height
                guard vertical > abs(value.translation.width),
                      vertical > 100 || (vertical > 32 && value.predictedEndTranslation.height > 155) else {
                    cancelDismissalDrag()
                    return
                }
                requestDismiss()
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

    // MARK: - Panes

    @ViewBuilder
    private var paneContent: some View {
        switch pane {
        case .cover:
            coverPane
        case .lyrics:
            LyricsPane(
                onDismissLyrics: { setPane(.cover) },
                artworkTint: activeTint,
                artworkNamespace: artworkNamespace
            )
            .transition(.opacity)
        case .queue:
            QueuePane(onShowHistory: { activeSheet = .history })
                .transition(paneSlideTransition)
        }
    }

    private var coverPane: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                Artwork(url: player.current?.thumbnailUrl, size: Art.player, corner: 10)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.38), radius: 20, y: 10)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                guard let song = player.current else { return }
                Haptics.impact(.medium)
                library.toggleLike(song)
            }
            .accessibilityLabel(player.current.map { Text("Album artwork for \($0.title) by \($0.artist)") } ?? Text("Album artwork"))
            .accessibilityHint("Double tap to like or unlike")
            .matchedGeometryEffect(id: Self.artworkGeometryID, in: artworkNamespace, properties: .frame)
            .transition(.opacity)
    }

    /// The artist reads large under the artwork, exactly as the reference
    /// arrangement: the primary credit, without the featured names.
    @ViewBuilder
    private var artistName: some View {
        if let song = player.current {
            Text(Self.primaryCredit(song.artist))
                .font(.system(size: 27, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Artist \(song.artist)")
                .transition(paneSlideTransition)
        }
    }

    private static func primaryCredit(_ artist: String) -> String {
        let separators = [",", " feat.", " feat ", " ft.", " ft ", " featuring ", " • ", ";"]
        var cut = artist.startIndex
        for separator in separators {
            var searchFrom = artist.startIndex
            while let range = artist.range(of: separator, options: .caseInsensitive, range: searchFrom..<artist.endIndex) {
                if range.upperBound > cut {
                    cut = range.upperBound
                }
                searchFrom = range.upperBound
            }
        }
        let name = artist[cut...].trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? artist : name
    }

    @ViewBuilder
    private var titleRow: some View {
        if let song = player.current {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack(alignment: .center, spacing: AppSpacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.system(size: 30, weight: .bold))
                            .tracking(-0.4)
                            .foregroundStyle(Color.white)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        SubtitleLine(text: song.artist, explicit: song.isExplicit == true, font: .callout)
                            .foregroundStyle(Color.white.opacity(0.9))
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
            .transition(paneSlideTransition)
        }
    }

    // MARK: - Dock

    private func playerDock(tight: Bool) -> some View {
        VStack(spacing: 0) {
            PlayerSeekBar(
                scrub: $scrub,
                tint: activeTint,
                repeatSection: player.repeatSection,
                repeatSectionEnabled: player.repeatSectionEnabled
            )
            transportRow(tight: tight)
                .padding(.top, tight ? 2 : 6)
            bottomRow
                .padding(.top, tight ? 6 : 14)
        }
        .frame(maxWidth: .infinity)
    }

    private func transportRow(tight: Bool) -> some View {
        HStack(spacing: 0) {
            Button {
                Haptics.selection()
                ShuffleModePresenter.shared.activate(for: player)
            } label: {
                VStack(spacing: 3) {
                    ShuffleModeIcon(mode: player.shuffleMode, isShuffled: player.shuffled, size: 21)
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

            transportButton("backward.fill", size: tight ? 28 : 33, label: "Previous track", id: "now-playing-previous-track") {
                player.previous()
            }
            .frame(maxWidth: .infinity)

            playPauseButton(iconSize: tight ? 34 : 40)
                .frame(maxWidth: .infinity)

            transportButton("forward.fill", size: tight ? 28 : 33, label: "Next track", id: "now-playing-next-track") {
                player.next()
            }
            .frame(maxWidth: .infinity)

            transportButton(player.repeatMode == .one ? "repeat.1" : "repeat", size: 21,
                            label: "Repeat", id: "now-playing-repeat",
                            tint: player.repeatMode == .off ? .white.opacity(0.72) : activeTint,
                            value: player.repeatMode.rawValue) {
                player.repeatMode = player.repeatMode.next
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity)
    }

    /// Lyrics, DJ, Music Haptics and the queue, evenly spaced across the bottom of the dock.
    private var bottomRow: some View {
        HStack(spacing: 0) {
            lyricsButton
                .frame(maxWidth: .infinity)
            djButton
                .frame(maxWidth: .infinity)
            if haptics.isSupported {
                hapticsButton
                    .frame(maxWidth: .infinity)
            }
            queueButton
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    private var lyricsButton: some View {
        Button {
            Haptics.selection()
            setPane(pane == .lyrics ? .cover : .lyrics)
        } label: {
            Image(systemName: pane == .lyrics ? "quote.bubble.fill" : "quote.bubble")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(pane == .lyrics ? activeTint : .white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PlayerPressButtonStyle())
        .adaptiveAnimation(.easeOut(duration: 0.2), value: pane, reduceMotion: reduceMotion)
        .accessibilityLabel("Lyrics")
        .accessibilityValue(pane == .lyrics ? Text("On") : Text("Off"))
        .accessibilityHint("Shows or hides lyrics")
        .accessibilityIdentifier("now-playing-lyrics")
    }

    private var queueButton: some View {
        Button {
            Haptics.selection()
            setPane(pane == .queue ? .cover : .queue)
        } label: {
            Image(systemName: "list.bullet")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(pane == .queue ? activeTint : .white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PlayerPressButtonStyle())
        .adaptiveAnimation(.easeOut(duration: 0.2), value: pane, reduceMotion: reduceMotion)
        .accessibilityLabel("Queue")
        .accessibilityValue(pane == .queue ? Text("On") : Text("Off"))
        .accessibilityHint("Shows the queue")
        .accessibilityIdentifier("now-playing-queue")
    }

    /// The DJ starts a session when it is off and opens its controls when it is
    /// on, with the real speaking indicator while it talks.
    private var djButton: some View {
        Button {
            if let pressedAt = djLongPressAt, Date().timeIntervalSince(pressedAt) < 1 {
                djLongPressAt = nil
                return
            }
            djLongPressAt = nil
            Haptics.impact(.medium)
            if djSession.isActive || djSession.isGenerating {
                activeSheet = .djConfig
            } else {
                djSession.start()
            }
        } label: {
            Group {
                if voiceCoordinator.voiceState == .speaking {
                    DJVoiceSpeakingIndicator()
                        .frame(width: 20, height: 20)
                } else if djSession.isGenerating {
                    ProgressView().controlSize(.small).tint(.white)
                } else {
                    Image(systemName: "waveform")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(djSession.isActive ? activeTint : .white)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.45)
                .onEnded { _ in
                    djLongPressAt = Date()
                    activeSheet = .djConfig
                }
        )
        .accessibilityLabel("DJ")
        .accessibilityValue(djSession.isActive ? Text(String(localized: "On")) : Text(String(localized: "Off")))
        .accessibilityHint(djSession.isActive ? "Opens the DJ controls" : "Starts a DJ session")
        .accessibilityIdentifier("now-playing-dj")
    }

    private var hapticsButton: some View {
        Button {
            Haptics.selection()
            haptics.isEnabled.toggle()
        } label: {
            Image(systemName: "apple.haptics.and.music.note")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(haptics.isEnabled && !hapticsIsUnavailableForTrack ? activeTint : .white.opacity(0.72))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel("Music Haptics")
        .accessibilityValue(hapticsButtonValue)
        .accessibilityHint(haptics.isEnabled ? "Turns off Music Haptics" : "Turns on Music Haptics")
        .accessibilityIdentifier("now-playing-haptics")
    }

    private var hapticsIsUnavailableForTrack: Bool {
        haptics.isEnabled
            && haptics.activeMode == .none
            && haptics.unavailableReason != nil
            && haptics.unavailableReason != .preparing
    }

    private var hapticsButtonValue: Text {
        if !haptics.isEnabled {
            return Text(String(localized: "Off"))
        }
        if hapticsIsUnavailableForTrack {
            return Text(String(localized: "Unavailable"))
        }
        return Text(String(localized: "On"))
    }

    private var emptyPlayer: some View {
        ContentUnavailableView(
            "Nothing Playing",
            systemImage: "music.note",
            description: Text("Pick a song from your library or search to start listening.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Actions

    private func shareURL(for song: Song) -> URL? {
        guard !song.isLocalTrack else { return nil }
        return URL(string: "https://music.youtube.com/watch?v=\(song.videoId)")
    }

    private var sleepIsOn: Bool { player.sleepAt != nil || player.sleepAtSongEnd }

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
                    setPane(.queue)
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
                    Button {
                        activeSheet = .airplay
                    } label: {
                        Label("Speakers & AirPlay", systemImage: "airplayaudio")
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
            .frame(width: iconSize + 20, height: iconSize + 20)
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
}

private struct DismissalTransformView<Content: View>: View {
    let dismissal: PlayerDismissalCoordinator
    let reduceMotion: Bool
    let content: Content

    init(dismissal: PlayerDismissalCoordinator, reduceMotion: Bool, @ViewBuilder content: () -> Content) {
        self.dismissal = dismissal
        self.reduceMotion = reduceMotion
        self.content = content()
    }

    private var progress: CGFloat {
        let height = dismissal.containerHeight
        guard height > 0 else { return 0 }
        return min(1, max(0, dismissal.translation / (height * 0.55)))
    }

    var body: some View {
        content
            .scaleEffect(reduceMotion ? 1 : 1 - 0.05 * progress, anchor: .bottom)
            .clipShape(RoundedRectangle(cornerRadius: reduceMotion ? 0 : progress * 28, style: .continuous))
            .offset(y: dismissal.translation)
    }
}
