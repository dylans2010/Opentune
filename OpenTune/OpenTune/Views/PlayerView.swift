import AVFAudio
import AVKit
import MediaPlayer
import OpenSocialKit
import OpenTuneCore
import SwiftUI
import UIKit

/// The player follows one arrangement: the artwork's own wash, the artwork, the
/// line being sung, the title and the playback dock. The wash is blurred far
/// past a picture (`NowPlayingBackdrop`), so every label stays readable over
/// any cover.
struct PlayerView: View, Equatable {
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
    @State private var scrub: Double?
    /// Lyrics drop their controls and header a few seconds after the last
    /// touch, leaving the words over the artwork.
    @State private var lyricsChromeVisible = true
    @State private var lyricsChromeTask: Task<Void, Never>?
    /// The window's insets. The presenting host is edge to edge (so the
    /// surface can become a full-bleed player and shrink from the very edges),
    /// so the player applies the safe area to its own content instead of
    /// inheriting it.
    let safeAreaInsets: EdgeInsets
    private let initialPane: Pane
    @State private var activeSheet: PlayerSheet?
    /// What Smart Shuffle just did, shown on the artwork for a moment.
    @State private var smartShuffleNotice: SmartShuffleNotice?
    @State private var smartShuffleTrigger = 0
    @State private var lyricsTranslationMessage: String?
    /// The last recommendation count seen, so only a real increase announces.
    @State private var knownRecommendationCount: Int?
    @State private var sharePlayMessage: String?

    private enum PlayerSheet: Identifiable {
        case audioSettings
        case transitionStudio
        case sectionRepeat
        case trackInfo
        case volume
        case mediaOutput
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
            case .mediaOutput: return "mediaOutput"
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

    init(initialPane: Pane = .cover, safeAreaInsets: EdgeInsets = EdgeInsets()) {
        _pane = State(initialValue: initialPane)
        self.initialPane = initialPane
        self.safeAreaInsets = safeAreaInsets
    }

    /// The transition re-evaluates its surface on every frame of a drag; the
    /// player only depends on these two inputs, so it is skipped unless they
    /// change.
    nonisolated static func == (lhs: PlayerView, rhs: PlayerView) -> Bool {
        lhs.initialPane == rhs.initialPane && lhs.safeAreaInsets == rhs.safeAreaInsets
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
    }

    /// Controls keep the app accent. The background is a neutral dark surface
    /// (`NowPlayingBackdrop`); no extracted colour palette is ever used.
    private var activeTint: Color { AppTheme.accent }
    private var carNowPlayingActive: Bool { carNowPlayingViewEnabled }

    var body: some View {
        Group {
            if carNowPlayingActive {
                NowPlayingCarView()
                    .playerCollapseFade(.metadata)
            } else if verticalSizeClass == .compact {
                compactBody
            } else {
                portraitBody
            }
        }
        .padding(safeAreaInsets)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // The wash thins on its own curve as the player contracts, over
            // the glass the surface is turning into.
            Group {
                if carNowPlayingActive {
                    Color.black
                } else {
                    // The wash drifts and swells behind the blend, so the
                    // change of colour arrives as movement rather than a cut.
                    NowPlayingBackdrop(song: player.current)
                        .scaleEffect(autoMixActive && !reduceMotion ? 1.18 : 1)
                        .rotationEffect(.degrees(autoMixActive && !reduceMotion ? 1.5 : 0))
                        .animation(.easeInOut(duration: 1.8), value: autoMixActive)
                }
            }
            .playerCollapseFade(.backdrop)
        }
        .onChange(of: showsArtworkTile, initial: true) { _, visible in
            PlayerTransitionCoordinator.shared.hasArtworkSource = visible
        }
        .openTuneScrollEdgeEffects()
        // The player is the top-most presentation of its own backdrop; the
        // covered flag that pauses animations behind it never applies here.
        .motionArtworkCovered(false)
        .adaptiveAnimation(.spring(response: 0.38, dampingFraction: 0.92), value: pane, reduceMotion: reduceMotion)
        .task(id: player.current?.videoId) {
            NowPlayingSnapshot.current = player.current
            await MotionArtworkManager.shared.preload(next: player.upNext.first)
        }
        .task(id: pane) {
            lyricsChromeTask?.cancel()
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                lyricsChromeVisible = true
            }
            guard pane == .lyrics else { return }
            lyricsChromeTask = Task { await hideLyricsChromeWhenIdle() }
        }
        .onDisappear { lyricsChromeTask?.cancel() }
        .alert(
            "SharePlay",
            isPresented: Binding(
                get: { sharePlayMessage != nil },
                set: { if !$0 { sharePlayMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { sharePlayMessage = nil }
        } message: {
            Text(sharePlayMessage ?? "")
        }
        .alert(
            "Translate Lyrics",
            isPresented: Binding(
                get: { lyricsTranslationMessage != nil },
                set: { if !$0 { lyricsTranslationMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { lyricsTranslationMessage = nil }
        } message: {
            Text(lyricsTranslationMessage ?? "")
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
            case .mediaOutput:
                MediaOutputView(
                    song: player.current,
                    onOpenAudioSettings: { activeSheet = .audioSettings },
                    onOpenAutoMix: { activeSheet = .transitionStudio }
                )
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
        .environment(\.openRoute) { route in
            activeSheet = .route(route)
        }
        .offlinePlaybackAlert(player: player)
        .preferredColorScheme(.dark)
    }

    /// Whether the artwork tile is on screen and free to travel into the
    /// Mini Player. Lyrics, Queue, the car layout and the scrolling
    /// accessibility layout have no tile to carry across.
    private var showsArtworkTile: Bool {
        pane == .cover && player.current != nil && !carNowPlayingActive && !dynamicTypeSize.isAccessibilitySize
    }

    // MARK: - Arrangement

    private var portraitBody: some View {
        GeometryReader { geometry in
            let tight = geometry.size.height < 760
            VStack(spacing: 0) {
                playerHeader
                    .padding(.top, tight ? 2 : 8)
                    .autoMixDepth(autoMixActive, layer: 0, reduceMotion: reduceMotion)

                if player.current == nil {
                    emptyPlayer
                        .playerCollapseFade(.metadata)
                } else if dynamicTypeSize.isAccessibilitySize {
                    ScrollView {
                        VStack(spacing: 18) {
                            if pane == .cover {
                                coverPane
                                lyricPreview
                                titleRow
                            } else {
                                paneContent
                                    .frame(height: 420)
                            }
                            playerDock(tight: true)
                        }
                    }
                    .scrollIndicators(.hidden)
                    .playerCollapseFade(.metadata)
                } else if pane == .cover {
                    coverPane
                        .frame(maxHeight: tight ? geometry.size.height * 0.42 : .infinity)
                        .padding(.top, tight ? 8 : 14)
                        .layoutPriority(1)

                    Spacer(minLength: tight ? 8 : 10)

                    lyricPreview
                        .padding(.bottom, tight ? 10 : 14)
                        .autoMixDepth(autoMixActive, layer: 1, reduceMotion: reduceMotion)
                        .playerCollapseFade(.lyricPreview, lifts: true)

                    titleRow
                        .contentShape(Rectangle())
                        .playerDismissalDrag()
                        .autoMixDepth(autoMixActive, layer: 2, reduceMotion: reduceMotion)
                        .playerCollapseFade(.metadata, lifts: true)

                    playerDock(tight: tight)
                        .padding(.top, tight ? 14 : 20)
                        .autoMixDepth(autoMixActive, layer: 3, reduceMotion: reduceMotion)
                        .playerCollapseFade(.dock, lifts: true)
                } else {
                    paneContent
                        .padding(.top, tight ? 6 : 12)
                        .clipped()
                        .layoutPriority(1)
                        .playerCollapseFade(.metadata)

                    if pane != .lyrics || lyricsChromeVisible {
                        playerDock(tight: tight)
                            .padding(.top, tight ? 10 : 14)
                            .playerCollapseFade(.dock)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .frame(maxWidth: horizontalSizeClass == .regular ? 520 : .infinity)
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, tight ? 6 : 14)
        }
    }

    private var compactBody: some View {
        VStack(spacing: 2) {
            playerHeader

            HStack(alignment: .center, spacing: AppSpacing.lg) {
                if player.current == nil {
                    emptyPlayer
                        .playerCollapseFade(.metadata)
                } else {
                    if pane == .cover {
                        coverPane
                    } else {
                        paneContent
                            .playerCollapseFade(.metadata)
                    }

                    ScrollView {
                        VStack(spacing: 10) {
                            titleRow
                            if pane != .lyrics || lyricsChromeVisible {
                                playerDock(tight: true)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .playerCollapseFade(.dock)
                }
            }
        }
        .padding(.horizontal, AppSpacing.lg)
    }

    // MARK: - Header

    private var headerTitle: String {
        // Where the music is coming from, never the song itself: the title
        // row under the artwork already names the song.
        if let title = player.playbackSource?.title, !title.isEmpty {
            return title
        }
        return String(localized: "Now Playing")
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
                    close()
                }

                Spacer(minLength: 0)

                optionsMenu
            }
        }
        .frame(height: 46)
        .contentShape(Rectangle())
        .accessibilityAction(.escape) { close() }
        .playerDismissalDrag()
        .playerCollapseFade(.header)
    }

    private func close() {
        PlayerTransitionCoordinator.shared.close()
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
                onDismissLyrics: { pane = .cover },
                artworkTint: activeTint,
                chromeVisible: lyricsChromeVisible,
                onInteraction: { revealLyricsChrome() }
            )
        case .queue:
            QueuePane(onShowHistory: { activeSheet = .history })
        }
    }

    /// The artwork tile. Paused pulls it in slightly about its centre and
    /// playing restores it; the transition starts from whichever frame that
    /// leaves on screen and carries the same tile into the Mini Player.
    private var coverPane: some View {
        artworkTile
            .playerCollapsingArtwork(
                pausedScale: (player.isPlaying ? 1 : 0.9) * (autoMixActive && !reduceMotion ? 0.93 : 1),
                corner: 10,
                morphs: !dynamicTypeSize.isAccessibilitySize
            )
            // While two songs blend the cover leans back into the screen, and
            // stands up again when the next song has taken over.
            .rotation3DEffect(
                .degrees(autoMixActive && !reduceMotion ? 9 : 0),
                axis: (x: 1, y: -0.35, z: 0),
                perspective: 0.55
            )
            .animation(reduceMotion ? nil : .spring(response: 0.7, dampingFraction: 0.78), value: autoMixActive)
            .playerDismissalDrag()
            // Above the header and the title while it travels across them.
            .zIndex(1)
    }

    /// True only while the player is really blending two songs: the plan is
    /// published when the fade starts and cleared when the next song has
    /// taken over.
    private var autoMixActive: Bool {
        player.activeTransitionPlan != nil
    }

    /// Translates the lyrics on screen straight away and switches the pane to
    /// show the result, whatever the automatic-translation setting is.
    private func translateLyricsNow(_ lyrics: Lyrics, for song: Song) {
        Haptics.selection()
        let manager = LyricsTranslationManager.shared
        if manager.translationMode == .original {
            manager.translationMode = .originalAndTranslated
        }
        Task {
            let result = await manager.translateNow(lyrics, for: song)
            guard result == nil, player.current?.videoId == song.videoId else { return }
            lyricsTranslationMessage = String(localized: "These lyrics are already in your language, or this language can't be translated on this device.")
        }
    }

    private var smartShuffleOn: Bool {
        player.shuffled && player.shuffleMode == .intelligent
    }

    /// Announces a real Smart Shuffle event on the artwork: a thin line of
    /// light travels once around its edge under a faint wash of colour, and a
    /// small badge resolves into focus to name what happened.
    private func announceSmartShuffle(_ notice: SmartShuffleNotice) {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.45)) {
            smartShuffleNotice = notice
        }
        smartShuffleTrigger += 1
    }

    /// The cover itself, replaced with depth when the song changes.
    private var artworkImage: some View {
        ZStack {
            MotionArtworkView(
                song: player.current,
                staticURL: player.current?.thumbnailUrl,
                size: Art.player,
                corner: 10
            )
            // A new song's cover arrives from in front of the old one,
            // which sinks back as it leaves.
            .id(player.current?.videoId)
            .transition(
                reduceMotion
                    ? .opacity
                    : .asymmetric(
                        insertion: .scale(scale: 1.08).combined(with: .opacity),
                        removal: .scale(scale: 0.94).combined(with: .opacity)
                    )
            )
        }
        .animation(
            reduceMotion ? .easeInOut(duration: 0.25) : .spring(response: 0.6, dampingFraction: 0.86),
            value: player.current?.videoId
        )
    }

    private var artworkTile: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                // The animation *is* the artwork: while a genuine clip is on
                // screen the still is not drawn at all, and it comes back
                // whenever motion artwork is off, absent or paused away.
                artworkImage
            }
            // AutoMix, in three beats: as the song ends the artwork eases back
            // and dims; while the two songs overlap it carries the AutoMix
            // badge; when the next song has taken over it springs forward
            // again. The pull-back is folded into the tile's playback scale,
            // so a dismissal during a blend still starts from the real frame.
            .overlay {
                Color.black
                    .opacity(autoMixActive ? 0.22 : 0)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottom) {
                if autoMixActive {
                    AutoMixBadge()
                        .padding(.bottom, 16)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .animation(
                reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.8),
                value: autoMixActive
            )
            // Smart Shuffle triggers: turning it on, and each time it adds
            // songs of its own to the queue.
            .overlay {
                if !reduceMotion {
                    SmartShuffleGlow(trigger: smartShuffleTrigger)
                }
            }
            .overlay(alignment: .top) {
                if let notice = smartShuffleNotice {
                    SmartShuffleBadge(notice: notice)
                        .padding(.top, 14)
                        .transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace))
                }
            }
            .onChange(of: smartShuffleOn) { _, isOn in
                if isOn { announceSmartShuffle(.enabled) }
            }
            .onReceive(SmartShuffleController.shared.$recommendationIds.removeDuplicates()) { ids in
                let previous = knownRecommendationCount
                knownRecommendationCount = ids.count
                guard let previous, smartShuffleOn, ids.count > previous else { return }
                announceSmartShuffle(.added(ids.count - previous))
            }
            .task(id: smartShuffleNotice) {
                guard smartShuffleNotice != nil else { return }
                try? await Task.sleep(for: .seconds(2.2))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.3)) { smartShuffleNotice = nil }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                guard let song = player.current else { return }
                Haptics.impact(.medium)
                library.toggleLike(song)
            }
            .accessibilityLabel(player.current.map { Text("Album artwork for \($0.title) by \($0.artist)") } ?? Text("Album artwork"))
            .accessibilityHint("Double tap to like or unlike")
    }

    /// The line being sung, just above the title: tapping it opens the full
    /// lyrics. Nothing is shown when the track has no synced lyrics.
    ///
    /// A new line rises from below while the old one lifts away — a different
    /// motion from the lyrics pane, where the active line springs in place.
    @ViewBuilder
    private var lyricPreview: some View {
        if case let .synced(lines, _)? = player.lyrics, !lines.isEmpty {
            ProgressReader { progress in
                let index = lines.activeIndex(Int64(progress.position * 1_000))
                if lines.indices.contains(index) {
                    Button { pane = .lyrics } label: {
                        ZStack(alignment: .leading) {
                            Text(lines[index].text)
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.92))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .tracking(-0.2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                                .transition(.asymmetric(
                                    insertion: .offset(y: 20).combined(with: .opacity),
                                    removal: .offset(y: -20).combined(with: .opacity)
                                ))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .animation(reduceMotion ? nil : .spring(response: 0.44, dampingFraction: 0.86), value: index)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens full lyrics")
                }
            }
        }
    }

    @ViewBuilder
    private var titleRow: some View {
        if let song = player.current {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack(alignment: .center, spacing: AppSpacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.system(size: 24, weight: .bold))
                            .tracking(-0.35)
                            .foregroundStyle(Color.white)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        SubtitleLine(text: song.artist, explicit: song.isExplicit == true, font: .callout)
                            .foregroundStyle(Color.white.opacity(0.9))
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    // The next song's name rises into place as the last one lifts away.
                    .id(song.videoId)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .offset(y: 16).combined(with: .opacity),
                                removal: .offset(y: -16).combined(with: .opacity)
                            )
                    )

                    PlayerCheckButton(song: song) {
                        activeSheet = .addToPlaylist(song)
                    }
                }
                .animation(
                    reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.86),
                    value: song.videoId
                )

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

    /// Lyrics, the output route and the queue, evenly spaced across the bottom
    /// of the dock.
    private var bottomRow: some View {
        HStack(spacing: 0) {
            lyricsButton
                .frame(maxWidth: .infinity)
            airPlayButton
                .frame(maxWidth: .infinity)
            queueButton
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
                .font(.system(size: 19, weight: .semibold))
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
            pane = pane == .queue ? .cover : .queue
        } label: {
            Image(systemName: "list.bullet")
                .font(.system(size: 19, weight: .semibold))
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

    /// Where the song is going: the sheet shows the current output and opens
    /// the system AirPlay picker.
    private var airPlayButton: some View {
        Button {
            Haptics.selection()
            activeSheet = .mediaOutput
        } label: {
            Image(systemName: "airplayaudio")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel("AirPlay")
        .accessibilityHint("Chooses where this song plays")
        .accessibilityIdentifier("now-playing-airplay")
    }

    /// The DJ keeps its place in the player, one level down in the options menu.
    @ViewBuilder
    private var djMenuButton: some View {
        Button {
            Haptics.impact(.medium)
            if djSession.isActive || djSession.isGenerating {
                activeSheet = .djConfig
            } else {
                djSession.start()
            }
        } label: {
            Label(djSession.isActive ? "DJ Controls" : "Start DJ", systemImage: "waveform")
        }
    }

    // MARK: - Lyrics chrome

    /// Brings the lyrics controls back and restarts the idle timer.
    private func revealLyricsChrome() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
            lyricsChromeVisible = true
        }
        lyricsChromeTask?.cancel()
        guard pane == .lyrics else { return }
        lyricsChromeTask = Task { await hideLyricsChromeWhenIdle() }
    }

    private func hideLyricsChromeWhenIdle() async {
        try? await Task.sleep(for: .seconds(3))
        guard !Task.isCancelled, pane == .lyrics else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) {
            lyricsChromeVisible = false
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
                djMenuButton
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
                        Label("AutoMix", systemImage: "arrow.triangle.merge")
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
                        activeSheet = .mediaOutput
                    } label: {
                        Label("Speakers & AirPlay", systemImage: "airplayaudio")
                    }
                    if haptics.isSupported {
                        Toggle(isOn: Binding(get: { haptics.isEnabled }, set: { haptics.isEnabled = $0 })) {
                            Label("Music Haptics", systemImage: "apple.haptics.and.music.note")
                        }
                    }
                    Toggle(isOn: $animatedBackground) {
                        Label("Motion Artwork", systemImage: "sparkles.tv")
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
                            Task { sharePlayMessage = await socialCenter.startSharePlayFromPlayer() }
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
                    if pane == .lyrics, let song = player.current, let lyrics = player.lyrics {
                        Button {
                            translateLyricsNow(lyrics, for: song)
                        } label: {
                            Label("Translate Lyrics", systemImage: "translate")
                        }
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

/// Shown on the artwork only while two songs are really being blended.
private struct AutoMixBadge: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.triangle.merge")
                .font(.system(size: 13, weight: .bold))
                .symbolEffect(.pulse, options: .repeating)
            Text("AutoMix")
                .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .liquidGlass(in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("AutoMix is blending into the next song")
    }
}

/// A real Smart Shuffle event.
private enum SmartShuffleNotice: Hashable {
    case enabled
    case added(Int)

    var text: String {
        switch self {
        case .enabled:
            return String(localized: "Smart Shuffle")
        case .added(let count):
            return count == 1
                ? String(localized: "1 song added for you")
                : String(format: String(localized: "%d songs added for you"), count)
        }
    }
}

private struct SmartShuffleBadge: View {
    let notice: SmartShuffleNotice

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "sparkles")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(AppTheme.intelligenceGradient)
                .symbolEffect(.bounce.up.byLayer, value: notice)
            Text(notice.text)
                .font(.system(size: 12, weight: .semibold))
                .contentTransition(.numericText())
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .liquidGlass(in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(notice.text)
    }
}

/// One pass of light around the artwork's edge, with a breath of colour over
/// the cover. It plays once per trigger and leaves nothing behind.
private struct SmartShuffleGlow: View {
    let trigger: Int

    private enum Phase: CaseIterable {
        case rest, rising, travelling, leaving

        var trim: (from: CGFloat, to: CGFloat) {
            switch self {
            case .rest: return (0, 0)
            case .rising: return (0, 0.42)
            case .travelling: return (0.5, 1)
            case .leaving: return (1, 1)
            }
        }

        var wash: Double {
            switch self {
            case .rest, .leaving: return 0
            case .rising: return 0.1
            case .travelling: return 0.06
            }
        }
    }

    var body: some View {
        let edge = RoundedRectangle(cornerRadius: 10, style: .continuous).inset(by: 1.25)
        let colors = AppTheme.intelligenceColors + [AppTheme.intelligenceColors[0]]
        PhaseAnimator(Phase.allCases, trigger: trigger) { phase in
            ZStack {
                LinearGradient(colors: AppTheme.intelligenceColors, startPoint: .topLeading, endPoint: .bottomTrailing)
                    .opacity(phase.wash)
                    .blendMode(.plusLighter)

                edge
                    .trim(from: phase.trim.from, to: phase.trim.to)
                    .stroke(
                        AngularGradient(colors: colors, center: .center),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                    )
                    .shadow(color: AppTheme.intelligenceColors[2].opacity(0.7), radius: 6)
            }
        } animation: { phase in
            switch phase {
            case .rest: return nil
            case .rising: return .easeIn(duration: 0.45)
            case .travelling: return .linear(duration: 0.5)
            case .leaving: return .easeOut(duration: 0.5)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Depth across the player during an AutoMix blend: each layer settles back a
/// little further and a little later than the one above it, then returns in
/// the same order when the next song has taken over.
private struct AutoMixDepth: ViewModifier {
    let active: Bool
    let layer: Int
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let depth = CGFloat(layer + 1)
        content
            .scaleEffect(active && !reduceMotion ? 1 - 0.011 * depth : 1)
            .offset(y: active && !reduceMotion ? 2.5 * depth : 0)
            .opacity(active ? 1 - 0.06 * Double(depth) : 1)
            .animation(
                reduceMotion
                    ? .easeInOut(duration: 0.2)
                    : .spring(response: 0.65, dampingFraction: 0.8).delay(Double(layer) * 0.06),
                value: active
            )
    }
}

private extension View {
    func autoMixDepth(_ active: Bool, layer: Int, reduceMotion: Bool) -> some View {
        modifier(AutoMixDepth(active: active, layer: layer, reduceMotion: reduceMotion))
    }
}
