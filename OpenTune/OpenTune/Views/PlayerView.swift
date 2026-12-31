import AVFAudio
import AVKit
import MediaPlayer
import OpenAuthKit
import OpenSocialKit
import OpenTuneCore
import SwiftUI
import UIKit

struct PlayerView: View, Equatable {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var haptics: MusicHapticsManager
    @EnvironmentObject private var socialCenter: SocialCenter
    @EnvironmentObject private var authManager: OpenAuthManager
    @ObservedObject private var djSession = DJSession.shared
    @ObservedObject private var musicBrainzRuntime = MusicBrainzRuntime.shared
    @ObservedObject private var voiceCoordinator = DJVoicePlaybackCoordinator.shared
    @ObservedObject private var lyricStyle = LyricCustomizationStore.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @AppStorage("player.animatedBackground") private var animatedBackground = true
    @AppStorage("appearance.carNowPlayingView") private var carNowPlayingViewEnabled = false
    @AppStorage("lyrics.fontSize") private var lyricsFontSizeRaw: String = LyricsFontSize.medium.rawValue
    @ScaledMetric(relativeTo: .title2) private var lyricPreviewDynamicScale: CGFloat = 1.0

    @State private var pane: Pane
    @State private var scrub: Double?
    @State private var lyricsChromeVisible = true
    @State private var lyricsChromeTask: Task<Void, Never>?
    let safeAreaInsets: EdgeInsets
    private let initialPane: Pane
    @State private var activeSheet: PlayerSheet?
    @State private var outputSymbol: InternalSymbol?
    @State private var linkCover: PlayerRouteCoverItem?
    @State private var pendingLinkRoute: Route?
    @ObservedObject private var artistCredits = ArtistCreditsObserver.shared
    @ObservedObject private var cleanMusic = CleanMusicEngine.shared
    @State private var watchEngine = WSEEngineCoordinator.shared
    @State private var smartShuffleNotice: SmartShuffleNotice?
    @State private var smartShuffleTrigger = 0
    @State private var lyricsTranslationMessage: String?
    @State private var knownRecommendationCount: Int?
    @State private var sharePlayMessage: String?
    @State private var autoMixIncoming: Song?
    @State private var autoMixHandovers = 0
    @State private var autoMixTint: Color?
    @State private var autoMixFrame = 0
    @State private var fullscreenMotionActive = false
    @State private var trackDirection: CGFloat = 1

    private enum PlayerSheet: Identifiable {
        case audioSettings
        case cleanMusic
        case transitionStudio
        case sectionRepeat
        case trackInfo
        case volume
        case mediaOutput
        case history
        case queue
        case crossfade
        case djConfig
        case explainLyrics(Song)
        case songLinks(Song)
        case route(Route)
        case addToPlaylist(Song)
        case editInfo(String)
        case credits(Song)
        case social(SocialDestination)

        var id: String {
            switch self {
            case .audioSettings: return "audioSettings"
            case .cleanMusic: return "cleanMusic"
            case .transitionStudio: return "transitionStudio"
            case .sectionRepeat: return "sectionRepeat"
            case .trackInfo: return "trackInfo"
            case .volume: return "volume"
            case .mediaOutput: return "mediaOutput"
            case .history: return "history"
            case .queue: return "queue"
            case .crossfade: return "crossfade"
            case .djConfig: return "djConfig"
            case .songLinks(let song): return "songLinks-\(song.videoId)"
            case .explainLyrics(let song): return "explainLyrics-\(song.videoId)"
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

    nonisolated static func == (lhs: PlayerView, rhs: PlayerView) -> Bool {
        lhs.initialPane == rhs.initialPane && lhs.safeAreaInsets == rhs.safeAreaInsets
    }

    enum Pane: String, Identifiable, CaseIterable {
        case cover = "Cover"
        case lyrics = "Lyrics"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .cover: return String(localized: "Now Playing")
            case .lyrics: return String(localized: "Lyrics")
            }
        }
    }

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
        .overlay {
            if voiceCoordinator.isExclusiveNarration {
                AXSpeakingVoiceView(style: .takeover)
            }
        }
        .siriOnscreenEntity(player.current.map { .song(id: $0.videoId) })
        .background {
            Group {
                if carNowPlayingActive {
                    Color.black
                } else {
                    ZStack {
                        NowPlayingBackdrop(song: player.current)
                        if pane == .lyrics, lyricStyle.value.background.kind != .default {
                            // Lyric backgrounds belong to the whole player, not the
                            // scrollable lyrics region. Rendering them here keeps every
                            // style seamless edge-to-edge instead of drawing a visible
                            // rectangle inside the artwork wash.
                            LyricBackgroundView(
                                config: lyricStyle.value.background,
                                tint: activeTint,
                                reduceMotion: reduceMotion
                            )
                            .transition(.opacity)
                        }
                        if animatedBackground, pane == .cover {
                            MotionArtworkFullscreenSurface(song: player.current) { active in
                                guard active != fullscreenMotionActive else { return }
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.4)) {
                                    fullscreenMotionActive = active
                                }
                            }
                            .id(player.current?.videoId)
                        }
                        if fullscreenMotionActive, pane == .cover {
                            // Subtle frosted blur at the bottom where controls sit, so they
                            // render properly without disturbing the motion artwork above.
                            MotionArtworkBottomScrim()
                                .allowsHitTesting(false)
                                .transition(.opacity)
                        }
                        if let incoming = autoMixPending {
                            AutoMixBackdropBlend(song: incoming, fadeDuration: autoMixFadeDuration, reduceMotion: reduceMotion)
                                .id(incoming.videoId)
                        }
                    }
                    .autoMixBackdropMotion(autoMixActive, reduceMotion: reduceMotion)
                }
            }
            .playerCollapseFade(.backdrop)
        }
        .onChange(of: autoMixActive, initial: true) { _, active in
            if active {
                autoMixIncoming = player.nextTransitionSong ?? player.upNext.first
            } else {
                if autoMixIncoming != nil { autoMixHandovers += 1 }
                autoMixIncoming = nil
            }
        }
        .onChange(of: player.current?.videoId) { _, id in
            guard let incoming = autoMixIncoming, incoming.videoId == id else { return }
            autoMixHandovers += 1
            autoMixIncoming = nil
        }
        .onChange(of: player.index) { old, new in
            let count = player.queueState.entries.count
            let wrapsForward = new == 0 && old == count - 1 && count > 1
            trackDirection = (new > old || wrapsForward) ? 1 : -1
        }
        .task(id: autoMixIncoming?.videoId) {
            guard let song = autoMixIncoming, let url = song.thumbnailUrl.artworkAt(Art.player) else {
                autoMixTint = nil
                return
            }
            guard let image = await ArtworkImageCache.shared.image(for: url, maxPixelSize: 96),
                  let color = await ArtworkColorExtractor.shared.dominantColor(for: image, cacheKey: url.absoluteString) else { return }
            guard !Task.isCancelled, autoMixIncoming?.videoId == song.videoId else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.6)) { autoMixTint = color }
        }
        .task(id: autoMixActive) {
            guard autoMixActive, !reduceMotion else { return }
            while !Task.isCancelled, player.activeTransitionPlan != nil {
                try? await Task.sleep(for: .milliseconds(33))
                autoMixFrame &+= 1
            }
        }
        .onChange(of: showsArtworkTile, initial: true) { _, visible in
            PlayerTransitionCoordinator.shared.hasArtworkSource = visible
        }
        .openTuneScrollEdgeEffects()
        .motionArtworkCovered(pane != .cover)
        .adaptiveAnimation(.spring(response: 0.52, dampingFraction: 0.86), value: pane, reduceMotion: reduceMotion)
        .task(id: player.current?.videoId) {
            NowPlayingSnapshot.current = player.current
            await MotionArtworkManager.shared.preload(next: player.upNext.first)
        }
        .task(id: pane) {
            if pane != .cover, fullscreenMotionActive {
                fullscreenMotionActive = false
            }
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
        .fullScreenCover(item: $linkCover) { item in
            PlayerRouteCover(route: item.route) {
                linkCover = nil
                PlayerTransitionCoordinator.shared.close()
            }
        }
        .onAppear {
            if AppPlaybackBridge.shared.consumeQueuePresentationRequest() {
                pane = .cover
                activeSheet = .queue
            }
            if let song = player.current { ArtistCreditsObserver.request(song, prioritized: true) }
        }
        .onChange(of: player.current?.videoId) { _, _ in
            if let song = player.current { ArtistCreditsObserver.request(song, prioritized: true) }
        }
        .sheet(item: $activeSheet, onDismiss: {
            if let route = pendingLinkRoute {
                pendingLinkRoute = nil
                linkCover = PlayerRouteCoverItem(route: route)
            }
        }) { sheet in
            switch sheet {
            case .audioSettings:
                AudioSettingsSheet()
            case .cleanMusic:
                RoutedStack {
                    CleanMusicSettingsView()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { activeSheet = nil }
                            }
                        }
                }
            case .transitionStudio:
                TransitionStudioSheet().whatsNew(.autoMix)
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
            case .queue:
                QueueSheet()
            case .crossfade:
                CrossfadeSheet()
            case .djConfig:
                DJControlSheet().whatsNew(.dj)
            case .songLinks(let song):
                PlayerSongLinksSheet(song: song) { route in
                    pendingLinkRoute = route
                    activeSheet = nil
                }
            case .explainLyrics(let song):
                ExplainLyricsSheet(song: song, lines: player.lyrics?.lineTexts ?? [], translatedLines: nil)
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
        .onReceive(NotificationCenter.default.publisher(for: .openTuneShowQueue)) { _ in
            _ = AppPlaybackBridge.shared.consumeQueuePresentationRequest()
            pane = .cover
            activeSheet = .queue
        }
        .environment(\.openRoute) { route in
            activeSheet = .route(route)
        }
        .offlinePlaybackAlert(player: player)
        .cleanMusicUnsupportedAlert(player: player)
        .whatsNew(.nowPlaying)
        .screenshotShareContext(screenshotContext)
        .preferredColorScheme(.dark)
    }

    private var screenshotContext: ScreenshotShareContext? {
        guard let song = player.current else { return nil }
        guard let lyrics = player.lyrics, !lyrics.lineTexts.isEmpty else { return .song(song) }
        let lines = lyrics.lineTexts
        var focus = 0
        if case let .synced(synced, _) = lyrics {
            focus = max(0, synced.activeIndex(Int64(player.position * 1000)))
        }
        return .lyrics(song, lines: lines, focus: focus, startsInLyrics: pane == .lyrics)
    }

    private var paneTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: AnyTransition(.blurReplace)
                    .combined(with: .offset(y: 34))
                    .combined(with: .scale(scale: 0.955, anchor: .top)),
                removal: AnyTransition(.blurReplace)
                    .combined(with: .scale(scale: 0.985, anchor: .top))
                    .combined(with: .offset(y: -16))
            )
    }

    private var showsArtworkTile: Bool {
        pane == .cover && player.current != nil && !carNowPlayingActive && !dynamicTypeSize.isAccessibilitySize
    }

    private var portraitBody: some View {
        GeometryReader { geometry in
            let tight = geometry.size.height < 760
            VStack(spacing: 0) {
                playerHeader
                    .padding(.top, tight ? 2 : 8)
                    .autoMixDepth(autoMixActive, layer: 0, handovers: autoMixHandovers, reduceMotion: reduceMotion)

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
                } else {
                    if pane == .cover {
                        coverPane
                            .frame(maxHeight: tight ? geometry.size.height * 0.42 : .infinity, alignment: .top)
                            .padding(.top, tight ? 6 : 10)
                            .layoutPriority(1)
                            .transition(paneTransition)

                        Spacer(minLength: tight ? 8 : 18)

                        lyricPreview
                            .padding(.bottom, tight ? 14 : 26)
                            .autoMixDepth(autoMixActive, layer: 1, handovers: autoMixHandovers, reduceMotion: reduceMotion)
                            .playerCollapseFade(.lyricPreview, lifts: true)
                            .transition(paneTransition)

                        titleRow
                            .contentShape(Rectangle())
                            .playerDismissalDrag()
                            .autoMixDepth(autoMixActive, layer: 2, handovers: autoMixHandovers, reduceMotion: reduceMotion)
                            .playerCollapseFade(.metadata, lifts: true)
                            .transition(paneTransition)
                    } else {
                        paneContent
                            .padding(.top, tight ? 6 : 12)
                            .layoutPriority(1)
                            .playerCollapseFade(.metadata)
                            .transition(paneTransition)
                    }

                    if pane != .lyrics || lyricsChromeVisible {
                        playerDock(tight: tight)
                            .padding(.top, pane == .cover ? (tight ? 18 : 30) : (tight ? 10 : 16))
                            .autoMixDepth(pane == .cover && autoMixActive, layer: 3, handovers: autoMixHandovers, reduceMotion: reduceMotion)
                            .playerCollapseFade(.dock, lifts: pane == .cover)
                            .transition(.opacity.combined(with: .offset(y: 24)))
                    }
                }
            }
            .frame(maxWidth: horizontalSizeClass == .regular ? 520 : .infinity)
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, tight ? 6 : 14)
            .overlay {
                if !reduceMotion {
                    AutoMixSheenSweep(trigger: autoMixHandovers)
                }
            }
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

    private var adaptiveChromeTint: Color {
        guard pane == .lyrics else { return .white }
        return LyricChromeContrast.foreground(for: lyricStyle.value.background)
    }

    private var headerTitle: String {
        if ProductionStyleValues.showHeaderSource,
           let title = player.playbackSource?.title, !title.isEmpty {
            return title
        }
        return String(localized: "Now Playing")
    }

    private var playerHeader: some View {
        ZStack {
            Text(headerTitle)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(adaptiveChromeTint)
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
                .foregroundStyle(adaptiveChromeTint)
                .frame(width: 42, height: 42)
                .contentShape(Circle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .liquidGlass(in: Circle(), interactive: true)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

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
        }
    }

    private var coverPane: some View {
        artworkTile
            .playerCollapsingArtwork(
                pausedScale: ProductionStyleValues.artworkScale(isPlaying: player.isPlaying) * (reduceMotion ? 1 : 1 - 0.07 * autoMixProgress),
                corner: ProductionStyleValues.artworkCornerRadius ?? 10,
                morphs: !dynamicTypeSize.isAccessibilitySize
            )
            .background {
                if let incoming = autoMixPending {
                    ZStack {
                        AutoMixAura(color: autoMixTint ?? AppTheme.accent, reduceMotion: reduceMotion)
                        AutoMixIncomingCard(
                            song: incoming,
                            fadeDuration: autoMixFadeDuration,
                            reduceMotion: reduceMotion,
                            tint: autoMixTint ?? AppTheme.accent
                        )
                        .id(incoming.videoId)
                        .playerCollapseFade(.lyricPreview)
                    }
                }
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.6, dampingFraction: 0.82), value: autoMixPending?.videoId)
            .rotation3DEffect(
                .degrees(reduceMotion ? 0 : 11 * autoMixProgress),
                axis: (x: 1, y: autoMixPending != nil ? -0.6 : -0.35, z: 0),
                perspective: 0.55
            )
            .offset(x: reduceMotion ? 0 : -14 * autoMixProgress)
            .animation(reduceMotion ? nil : .spring(response: 0.7, dampingFraction: 0.78), value: autoMixActive)
            .animation(reduceMotion ? nil : .spring(response: 0.8, dampingFraction: 0.8), value: autoMixPending?.videoId)
            .modifier(AutoMixArtworkLanding(handovers: autoMixHandovers, reduceMotion: reduceMotion))
            .playerDismissalDrag()
            .zIndex(1)
    }

    private var autoMixActive: Bool {
        player.activeTransitionPlan != nil
    }

    private var autoMixPending: Song? {
        guard autoMixActive, let incoming = autoMixIncoming, incoming.videoId != player.current?.videoId else { return nil }
        return incoming
    }

    private var autoMixFadeDuration: Double {
        player.activeTransitionPlan?.fadeDuration ?? 0
    }

    /// Continuous 0…1 progress through the audible crossfade. Driving the
    /// artwork, dimming and incoming card from this value removes the abrupt
    /// binary snap at the start and end of AutoMix while keeping the final
    /// handover spring in `AutoMixArtworkLanding`.
    private var autoMixProgress: Double {
        // `autoMixFrame` is advanced only during a transition; reading it here
        // makes this otherwise position-derived value refresh continuously.
        _ = autoMixFrame
        guard let plan = player.activeTransitionPlan, plan.fadeDuration > 0 else { return 0 }
        let elapsed = player.precisePosition - plan.outgoingFadeStart
        return min(1, max(0, elapsed / plan.fadeDuration))
    }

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

    private func announceSmartShuffle(_ notice: SmartShuffleNotice) {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.45)) {
            smartShuffleNotice = notice
        }
        smartShuffleTrigger += 1
    }

    private var artworkImage: some View {
        // The still cover never sits on top of a playing motion artwork — while the
        // fullscreen loop is up the tile stays only as layout/transition geometry,
        // and the image returns if the loop goes away.
        ZStack {
            if !fullscreenMotionActive {
                Artwork(url: player.current?.thumbnailUrl, size: Art.player, corner: 10)
                    .id(player.current?.videoId)
                .transition(
                    reduceMotion
                        ? .opacity
                        : .asymmetric(
                            insertion: trackChangeTransition(insertion: true),
                            removal: trackChangeTransition(insertion: false)
                        )
                )
            }
        }
        .animation(
            reduceMotion ? .easeInOut(duration: 0.25) : .spring(response: 0.62, dampingFraction: 0.8),
            value: player.current?.videoId
        )
        .animation(reduceMotion ? .easeInOut(duration: 0.25) : .easeInOut(duration: 0.45), value: fullscreenMotionActive)
    }

    /// Slides the artwork along the skip direction while it leans back, blurs and
    /// desaturates — a page-turn rather than a crossfade.
    /// A clean crossfade with a tiny scale settle. A DJ does not fly covers
    /// across the screen; the next record simply lands in place.
    private func trackChangeTransition(insertion: Bool) -> AnyTransition {
        .opacity.combined(with: .scale(scale: reduceMotion ? 1 : (insertion ? 0.985 : 1.01)))
    }

    private var artworkTile: some View {
        Color.clear
            .aspectRatio(ProductionStyleValues.artworkAspectRatio, contentMode: .fit)
            .overlay {
                artworkImage
            }
            .shadow(
                color: ProductionStyleValues.artworkShadowColor,
                radius: ProductionStyleValues.artworkShadowRadius,
                y: ProductionStyleValues.artworkShadowY
            )
            .overlay {
                Color.black
                    .opacity(0.22 * autoMixProgress)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottom) {
                if autoMixActive {
                    AutoMixBadge(incoming: autoMixPending, fadeDuration: autoMixFadeDuration, reduceMotion: reduceMotion, tint: autoMixTint)
                        .padding(.bottom, 16)
                        .transition(reduceMotion ? .opacity : AnyTransition(.blurReplace).combined(with: .scale(scale: 0.85)).combined(with: .offset(y: 14)))
                }
            }
            .animation(
                reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.8),
                value: autoMixActive
            )
            .overlay {
                if !reduceMotion {
                    SmartShuffleGlow(trigger: smartShuffleTrigger)
                }
            }
            .overlay(alignment: .top) {
                if let notice = smartShuffleNotice {
                    SmartShuffleBadge(notice: notice, tint: adaptiveChromeTint)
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

    @ViewBuilder
    private var lyricPreview: some View {
        if ProductionStyleValues.showsLyricPreview,
           case let .synced(lines, _)? = player.lyrics, !lines.isEmpty {
            ProgressReader { progress in
                let index = lines.activeIndex(Int64(progress.position * 1_000))
                if lines.indices.contains(index) {
                    Button { pane = .lyrics } label: {
                        let cfg = lyricStyle.value
                        let renderStyle = LyricRenderStyle(cfg: cfg, tint: activeTint, surfaceIsDark: true)
                        let line = lines[index]
                        let vocal = renderStyle.isVocal(line)
                        let horizontalAlignment: HorizontalAlignment = switch cfg.alignment {
                        case .center: .center
                        case .trailing: .trailing
                        case .leading: .leading
                        }
                        let textAlignment: TextAlignment = switch cfg.alignment {
                        case .center: .center
                        case .trailing: .trailing
                        case .leading: .leading
                        }
                        let baseFontSize = LyricsFontSize(rawValue: lyricsFontSizeRaw) ?? .medium
                        let previewSize = baseFontSize.syncedBaseSize * cfg.textSize * lyricPreviewDynamicScale * 0.565
                        let frameAlignment = Alignment(horizontal: horizontalAlignment, vertical: .center)

                        ZStack(alignment: frameAlignment) {
                            Text(renderStyle.decorated(line.text))
                                .font(renderStyle.font(size: previewSize, isActive: true, vocal: vocal))
                                .foregroundStyle(renderStyle.fill(isActive: true, isPast: false, vocal: vocal))
                                .lineLimit(2)
                                .multilineTextAlignment(textAlignment)
                                .tracking(cfg.typography.tracking)
                                .frame(maxWidth: .infinity, alignment: frameAlignment)
                                .id(index)
                                .transition(.asymmetric(
                                    insertion: .offset(y: 20).combined(with: .opacity),
                                    removal: .offset(y: -20).combined(with: .opacity)
                                ))
                        }
                        .frame(maxWidth: .infinity, alignment: frameAlignment)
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
                            .foregroundStyle(adaptiveChromeTint)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        SubtitleLine(text: song.artistLine, explicit: song.isExplicit == true, font: .callout, tint: adaptiveChromeTint.opacity(0.72))
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard song.albumId != nil || !song.artist.isEmpty else { return }
                        Haptics.selection()
                        activeSheet = .songLinks(song)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(song.albumId != nil || song.artistId != nil ? .isButton : [])
                    .accessibilityHint(song.albumId != nil || song.artistId != nil ? Text("Opens album and artist links") : Text(""))
                    .accessibilityIdentifier("now-playing-title")
                    .id(song.videoId)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: AnyTransition(.blurReplace)
                                    .combined(with: .offset(x: 30 * trackDirection))
                                    .combined(with: .offset(y: 8)),
                                removal: AnyTransition(.blurReplace)
                                    .combined(with: .offset(x: -24 * trackDirection))
                                    .combined(with: .offset(y: -4))
                            )
                    )

                    PlayerCheckButton(song: song, inactiveTint: adaptiveChromeTint) {
                        activeSheet = .addToPlaylist(song)
                    }
                }
                .animation(
                    reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.86),
                    value: song.videoId
                )

                if let watch = watchEngine.watchPlaybackSnapshot, watch.isPlaying, let track = watch.track {
                    watchPlayingChip(track)
                }

                if let incoming = autoMixPending {
                    AutoMixNextLine(song: incoming, reduceMotion: reduceMotion)
                }

                if djSession.isActive, djSession.isSessionPick(song) {
                    djStatusChip
                }

                if authManager.isAuthenticated, socialCenter.isInLiveSocialSession {
                    activeSocialSessionChip
                }

                playerErrorLabel
            }
        }
    }

    /// Clearly tells the user that the paired Apple Watch is playing music
    /// itself (independent on-watch playback), with the song it is playing.
    private func watchPlayingChip(_ track: LCWTrackSnapshot) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "applewatch.radiowaves.left.and.right")
                .font(.caption.weight(.semibold))
            VStack(alignment: .leading, spacing: 0) {
                Text("Playing on Apple Watch")
                    .font(.caption.weight(.semibold))
                Text(track.title)
                    .font(.caption2)
                    .foregroundStyle(adaptiveChromeTint.opacity(0.78))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(adaptiveChromeTint)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .liquidGlass(in: Capsule(), tint: activeTint.opacity(0.2))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("now-playing-apple-watch")
    }

    private var isPreparingCleanMusic: Bool {
        guard cleanMusic.configuration.enabled, let song = player.current else { return false }
        return cleanMusic.state.isPreparing(trackID: song.videoId)
    }

    private func playerDock(tight: Bool) -> some View {
        VStack(spacing: 0) {
            if player.isBuffering && !player.isPlaying {
                if isPreparingCleanMusic {
                    CleanMusicPreparingLabel(tint: activeTint)
                        .transition(.opacity)
                } else {
                    PlayerSeekLoadingBar(tint: activeTint, chromeTint: adaptiveChromeTint)
                        .transition(.opacity)
                }
            } else {
                PlayerSeekBar(
                    scrub: $scrub,
                    tint: activeTint,
                    chromeTint: adaptiveChromeTint,
                    repeatSection: player.repeatSection,
                    repeatSectionEnabled: player.repeatSectionEnabled
                )
                .transition(.opacity)
            }
            transportRow(tight: tight)
                .padding(.top, tight ? 10 : 26)
            bottomRow
                .padding(.top, tight ? 16 : 34)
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
                    ShuffleModeIcon(mode: player.shuffleMode, isShuffled: player.shuffled, size: 22, inactiveTint: adaptiveChromeTint.opacity(0.72))
                    Circle()
                        .fill(activeTint)
                        .frame(width: 4, height: 4)
                        .opacity(player.shuffled ? 1 : 0)
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlayerPressButtonStyle())
            .accessibilityLabel("Shuffle")
            .accessibilityValue(Text(player.shuffled ? player.shuffleMode.title : String(localized: "Off")))
            .accessibilityIdentifier("now-playing-shuffle")

            Spacer(minLength: 8)

            transportButton("backward.fill", size: tight ? 30 : 34, label: "Previous track", id: "now-playing-previous-track") {
                trackDirection = -1
                player.previous()
            }

            Spacer(minLength: 8)

            playPauseButton(iconSize: tight ? 36 : 42)

            Spacer(minLength: 8)

            transportButton("forward.fill", size: tight ? 30 : 34, label: "Next track", id: "now-playing-next-track") {
                trackDirection = 1
                player.next()
            }

            Spacer(minLength: 8)

            transportButton(player.repeatMode == .one ? "repeat.1" : "repeat", size: 22,
                            label: "Repeat", id: "now-playing-repeat",
                            tint: player.repeatMode == .off ? adaptiveChromeTint.opacity(0.85) : activeTint,
                            value: player.repeatMode.rawValue) {
                player.repeatMode = player.repeatMode.next
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var bottomRow: some View {
        HStack(spacing: 0) {
            lyricsButton
                .frame(maxWidth: .infinity)
            airPlayButton
                .frame(maxWidth: .infinity)
            if djSession.isActive {
                djDockButton
                    .frame(maxWidth: .infinity)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
            queueButton
                .frame(maxWidth: .infinity)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: djSession.isActive)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
    }

    private var lyricsButton: some View {
        Button {
            Haptics.selection()
            pane = pane == .lyrics ? .cover : .lyrics
        } label: {
            Image(systemName: pane == .lyrics ? "quote.bubble.fill" : "quote.bubble")
                .font(.system(size: 18 * ProductionStyleValues.controlSizeScale, weight: ProductionStyleValues.controlSymbolWeight))
                .foregroundStyle(adaptiveChromeTint.opacity(pane == .lyrics ? 1 : 0.88))
                .contentTransition(.symbolEffect(.replace))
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
            activeSheet = .queue
        } label: {
            Image(systemName: "list.bullet")
                .font(.system(size: 18 * ProductionStyleValues.controlSizeScale, weight: ProductionStyleValues.controlSymbolWeight))
                .foregroundStyle(adaptiveChromeTint.opacity(0.88))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel("Queue")
        .accessibilityHint("Shows the queue")
        .accessibilityIdentifier("now-playing-queue")
    }

    private var djDockButton: some View {
        Button {
            Haptics.selection()
            activeSheet = .djConfig
        } label: {
            Image(internalSymbol: .dj)
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 18 * ProductionStyleValues.controlSizeScale, weight: ProductionStyleValues.controlSymbolWeight))
                .foregroundStyle(adaptiveChromeTint.opacity(0.88))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel("DJ")
        .accessibilityHint("Opens the DJ controls")
        .accessibilityIdentifier("now-playing-dj")
    }

    private var airPlayButton: some View {
        Button {
            Haptics.selection()
            activeSheet = .mediaOutput
        } label: {
            Group {
                if let outputSymbol {
                    Image(internalSymbol: outputSymbol)
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(adaptiveChromeTint.opacity(0.92))
                } else {
                    AirPlayButton(activeTint: UIColor(activeTint), glyphTint: UIColor(adaptiveChromeTint.opacity(0.88)))
                        .frame(width: 28, height: 28)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .onAppear { refreshOutputSymbol() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { _ in
            refreshOutputSymbol()
        }
        .accessibilityValue(outputSymbol == .bluetooth ? Text("Bluetooth") : (outputSymbol == .carPlay ? Text("CarPlay") : Text("")))
        .accessibilityLabel("AirPlay")
        .accessibilityHint("Chooses where this song plays")
        .accessibilityIdentifier("now-playing-airplay")
    }

    private func refreshOutputSymbol() {
        let ports = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType)
        let next: InternalSymbol?
        if ports.contains(.carAudio) {
            next = .carPlay
        } else if ports.contains(where: { $0 == .bluetoothA2DP || $0 == .bluetoothLE || $0 == .bluetoothHFP }) {
            next = .bluetooth
        } else {
            next = nil
        }
        if next != outputSymbol { outputSymbol = next }
    }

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

    private func shareURL(for song: Song) -> URL? {
        guard !song.isLocalTrack else { return nil }
        return URL(string: "https://music.youtube.com/watch?v=\(song.videoId)")
    }

    private var crossfadeMenuTitle: String {
        player.transitionProfile.crossfades
            ? String(format: String(localized: "Crossfade · %.1f s"), player.transitionProfile.crossfadeDuration)
            : String(localized: "Crossfade · Off")
    }

    private var sleepIsOn: Bool { player.sleepAt != nil || player.sleepAtSongEnd }


    private func openMusicBrainzRecording(_ song: Song) {
        PlayerTransitionCoordinator.shared.close()
        Task(priority: .userInitiated) {
            guard let engine = MusicBrainzRuntime.shared.engine,
                  let resolution = try? await engine.resolver.resolveSong(song, priority: .userInitiated) else { return }
            SiriNavigator.shared.open(tab: .search, [.musicBrainz(.recording(id: resolution.recording.id, title: resolution.recording.title))])
        }
    }

    private func openMusicBrainzRecordingCredits(_ song: Song) {
        PlayerTransitionCoordinator.shared.close()
        Task(priority: .userInitiated) {
            guard let engine = MusicBrainzRuntime.shared.engine,
                  let resolution = try? await engine.resolver.resolveSong(song, priority: .userInitiated) else { return }
            SiriNavigator.shared.open(tab: .search, [.musicBrainz(.recordingCredits(id: resolution.recording.id, title: resolution.recording.title))])
        }
    }

    private func openMusicBrainzArtistDiscography(_ artist: String) {
        PlayerTransitionCoordinator.shared.close()
        Task(priority: .userInitiated) {
            guard let engine = MusicBrainzRuntime.shared.engine,
                  let resolution = try? await engine.resolver.resolveArtist(name: artist, priority: .userInitiated) else { return }
            SiriNavigator.shared.open(tab: .search, [.musicBrainz(.artistDiscography(artistID: resolution.artist.id, name: resolution.artist.name))])
        }
    }

    private var optionsMenu: some View {
        Menu {
            Section("Player View") {
                djMenuButton
                Button {
                    activeSheet = .queue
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
                    if let song = player.current {
                        SongOfflineMenuItems(song: song) {
                            activeSheet = .editInfo(song.videoId)
                        }
                        Divider()
                        if let albumId = song.albumId {
                            Button {
                                linkCover = PlayerRouteCoverItem(route: .collection(browseId: albumId, title: song.albumName))
                            } label: {
                                Label("View Album", systemImage: "square.stack")
                            }
                        }
                        if let artistId = song.artistId {
                            Button {
                                linkCover = PlayerRouteCoverItem(route: .artist(browseId: artistId))
                            } label: {
                                Label("View Artist", systemImage: "person")
                            }
                        }
                        Button {
                            activeSheet = .credits(song)
                        } label: {
                            Label("View Credits", systemImage: "text.quote")
                        }
                        if musicBrainzRuntime.isEnabled {
                            Button {
                                openMusicBrainzRecording(song)
                            } label: {
                                Label("Recording Details", systemImage: "info.circle")
                            }
                            Button {
                                openMusicBrainzRecordingCredits(song)
                            } label: {
                                Label("Recording Credits", systemImage: "person.2")
                            }
                            Button {
                                openMusicBrainzArtistDiscography(song.artist)
                            } label: {
                                Label("Artist Discography", systemImage: "music.note.list")
                            }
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
                    Menu {
                        Toggle(isOn: Binding(
                            get: { player.transitionProfile.automatic },
                            set: { player.setAutomaticTransitions($0) }
                        )) {
                            Label("AutoMix", systemImage: "wand.and.stars")
                        }
                        .disabled(player.transitionProfile.crossfades && !player.transitionProfile.automatic)
                        Button {
                            activeSheet = .transitionStudio
                        } label: {
                            Label("AutoMix Studio…", systemImage: "arrow.triangle.merge")
                        }
                        Button {
                            activeSheet = .crossfade
                        } label: {
                            Label(crossfadeMenuTitle, systemImage: "waveform.path")
                        }
                        .disabled(player.transitionProfile.automatic && !player.transitionProfile.crossfades)
                    } label: {
                        Label("Transitions", systemImage: "arrow.triangle.merge")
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

                if FeatureFlags.isEnabled(FeatureFlags.socialFeatures), authManager.isAuthenticated {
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
                        Label("Social", internalSymbol: .social)
                    }
                }

                Menu {
                    Button {
                        activeSheet = .trackInfo
                    } label: {
                        Label("Track Info & Quality", systemImage: "waveform.path.ecg")
                    }
                    if FeatureFlags.isEnabled(FeatureFlags.explainLyrics), let song = player.current, player.lyrics != nil {
                        Button {
                            activeSheet = .explainLyrics(song)
                        } label: {
                            Label("Explain Lyrics", internalSymbol: .explainLyrics)
                        }
                        .accessibilityIdentifier("now-playing-explain-lyrics")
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
                .foregroundStyle(adaptiveChromeTint)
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

    private var djStatusChip: some View {
        Button {
            Haptics.selection()
            activeSheet = .djConfig
        } label: {
            HStack(spacing: 6) {
                if voiceCoordinator.voiceState == .speaking {
                    AXSpeakingVoiceView(style: .compact)
                        .frame(width: 12)
                } else if djSession.isGenerating {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(adaptiveChromeTint)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .bold))
                }
                Text(djSession.isActive ? djSession.direction.title : String(localized: "DJ is starting"))
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(adaptiveChromeTint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(adaptiveChromeTint.opacity(0.14), in: Capsule())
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
            .foregroundStyle(adaptiveChromeTint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(adaptiveChromeTint.opacity(0.14), in: Capsule())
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
                    if isPreparingCleanMusic {
                        CleanMusicPreparingSpinner(tint: adaptiveChromeTint, size: iconSize * 0.82)
                    } else {
                        ProgressView().tint(adaptiveChromeTint)
                    }
                } else {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: iconSize, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .foregroundStyle(adaptiveChromeTint)
            .frame(width: iconSize + 20, height: iconSize + 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
        .accessibilityValue(player.isBuffering && !player.isPlaying
            ? Text(isPreparingCleanMusic ? "Preparing Clean Music" : "Loading")
            : Text(""))
        .accessibilityIdentifier("now-playing-play-pause")
    }

    private func transportButton(
        _ symbol: String, size: CGFloat, label: LocalizedStringKey, id: String,
        tint: Color? = nil, value: String = "", action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint ?? adaptiveChromeTint)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel(label)
        .accessibilityValue(Text(value))
        .accessibilityIdentifier(id)
    }
}

/// The pose the artwork takes while a track swap is in flight: it travels with the
/// skip direction, leans away around the vertical axis, blurs and washes out.
/// `progress` is 0 at rest and 1 fully transitioned out; `insertion` flips the travel
/// side so the new cover always arrives from the direction the old one left towards.
private struct TrackChangePose: ViewModifier {
    var progress: Double
    var direction: Double
    var insertion: Bool

    func body(content: Content) -> some View {
        let signed = direction * (insertion ? 1 : -1)
        content
            .offset(x: 88 * signed * progress, y: 10 * progress)
            .scaleEffect(1 - 0.1 * progress)
            .rotation3DEffect(
                .degrees(-7 * signed * progress),
                axis: (x: 0.35, y: 1, z: 0),
                anchor: .center,
                perspective: 0.6
            )
            .blur(radius: 12 * progress)
            .saturation(1 - 0.25 * progress)
            .opacity(1 - progress)
    }
}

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
    var tint: Color = .white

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
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .liquidGlass(in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(notice.text)
    }
}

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

/// Frosted scrim at the bottom of fullscreen motion artwork. Only the lower
/// half is blurred, so the artwork above stays untouched while controls remain
/// legible.
private struct MotionArtworkBottomScrim: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [.clear, .black.opacity(0.12)],
                startPoint: .top,
                endPoint: .bottom
            )
            Rectangle()
                .fill(.ultraThinMaterial)
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.45),
                            .init(color: .black.opacity(0.9), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
        }
        .accessibilityHidden(true)
    }
}
