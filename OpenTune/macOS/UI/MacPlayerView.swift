import AppKit
import OpenTuneCore
import SwiftUI

struct MacBlurredArtworkBackdrop: View {
    let artworkURL: String?
    var animated: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var image: NSImage?
    @State private var animateDrift = false

    private var shouldAnimate: Bool {
        animated && !reduceMotion
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                MacTheme.background

                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(
                            width: proxy.size.width * (shouldAnimate ? 1.24 : 1.12),
                            height: proxy.size.height * (shouldAnimate ? 1.24 : 1.12)
                        )
                        .offset(
                            x: shouldAnimate ? (animateDrift ? 18 : -18) : 0,
                            y: shouldAnimate ? (animateDrift ? -14 : 14) : 0
                        )
                        .blur(radius: 64)
                        .saturation(1.25)
                        .opacity(colorScheme == .dark ? 0.55 : 0.35)
                        .transition(.opacity.animation(.easeInOut(duration: 0.4)))
                } else {
                    LinearGradient(
                        colors: [
                            MacTheme.accent.opacity(0.22),
                            MacTheme.background,
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }

                Circle()
                    .fill(MacTheme.accent.opacity(colorScheme == .dark ? 0.20 : 0.13))
                    .frame(width: max(proxy.size.width, proxy.size.height) * 0.54, height: max(proxy.size.width, proxy.size.height) * 0.54)
                    .blur(radius: 72)
                    .offset(x: proxy.size.width * 0.30, y: -proxy.size.height * 0.30)

                Circle()
                    .fill(Color.white.opacity(colorScheme == .dark ? 0.055 : 0.16))
                    .frame(width: max(proxy.size.width, proxy.size.height) * 0.44, height: max(proxy.size.width, proxy.size.height) * 0.44)
                    .blur(radius: 88)
                    .offset(x: -proxy.size.width * 0.34, y: proxy.size.height * 0.30)

                Rectangle()
                    .fill(
                        colorScheme == .dark
                            ? Color.black.opacity(0.32)
                            : Color.white.opacity(0.20)
                    )

                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.black.opacity(colorScheme == .dark ? 0.20 : 0.02),
                                .clear,
                                Color.black.opacity(colorScheme == .dark ? 0.28 : 0.05),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .task(id: artworkURL ?? "") {
            guard let url = artworkURL.artworkAt(Art.header) else {
                image = nil
                return
            }
            let fetched = await MacArtworkCache.shared.image(for: url, maxPixelSize: Art.header)
            if !Task.isCancelled {
                image = fetched
            }
        }
        .onAppear {
            updateDriftAnimation()
        }
        .onChange(of: shouldAnimate) { _, _ in
            updateDriftAnimation()
        }
    }

    private func updateDriftAnimation() {
        if shouldAnimate {
            withAnimation(.easeInOut(duration: 12).repeatForever(autoreverses: true)) {
                animateDrift = true
            }
        } else {
            animateDrift = false
        }
    }
}

struct MacPlayerView: View {
    enum SidePanel: String, CaseIterable, Identifiable {
        case lyrics = "Lyrics"
        case queue = "Queue"

        var id: String { rawValue }
    }

    private enum CompactTab: String, Hashable {
        case player
        case lyrics
        case queue
    }

    private static let compactBreakpoint: CGFloat = 800
    private static let toolbarChromeHeight: CGFloat = 52

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: MacLibrary
    @EnvironmentObject private var player: MacPlayer
    @EnvironmentObject private var settings: MacSettingsStore
    @EnvironmentObject private var socialCenter: MacSocialCenter

    @AppStorage("playerWindow.showSidePanel") private var showSidePanel = true
    @AppStorage("playerWindow.sidePanel") private var selectedPanel: SidePanel = .lyrics
    @AppStorage("playerWindow.alwaysOnTop") private var alwaysOnTop = false

    @State private var viewportSize = CGSize(width: 920, height: 660)
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    @State private var shareMode: MacSocialShareMode?

    @State private var sleepDeadline: Date?
    @State private var sleepAtEndOfTrack = false
    @State private var sleepTask: Task<Void, Never>?

    private let playbackSpeeds: [Double] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]

    private var currentSong: Song? { player.current }

    private var displayedTime: Double {
        isScrubbing ? scrubValue : player.position
    }

    private var duration: Double {
        max(player.duration, 0)
    }

    private var hasActiveSleepTimer: Bool {
        sleepDeadline != nil || sleepAtEndOfTrack
    }

    private var isCompactLayout: Bool {
        viewportSize.width < Self.compactBreakpoint
    }

    private var contentSize: CGSize {
        CGSize(
            width: viewportSize.width,
            height: max(0, viewportSize.height - Self.toolbarChromeHeight)
        )
    }

    private var compactTab: Binding<CompactTab> {
        Binding(
            get: {
                guard showSidePanel else { return .player }
                return selectedPanel == .queue ? .queue : .lyrics
            },
            set: { tab in
                switch tab {
                case .player:
                    showSidePanel = false
                case .lyrics:
                    selectedPanel = .lyrics
                    showSidePanel = true
                case .queue:
                    selectedPanel = .queue
                    showSidePanel = true
                }
            }
        )
    }

    var body: some View {
        ZStack {
            MacBlurredArtworkBackdrop(
                artworkURL: currentSong?.thumbnailUrl,
                animated: settings.animatedBackground
            )

            if let song = currentSong {
                playerContent(song: song)
                    .padding(.horizontal, MacSpacing.lg)
                    .padding(.vertical, MacSpacing.md)
            } else {
                ContentUnavailableView(
                    "Nothing Playing",
                    systemImage: "music.note",
                    description: Text("Select a song from your library or search to start listening.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 340, minHeight: 460)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { newSize in
            viewportSize = newSize
        }
        .background {
            MacPlayerWindowConfigurator(alwaysOnTop: alwaysOnTop)
        }
        .navigationTitle("Now Playing")
        .toolbar {
            playerToolbar
        }
        .onChange(of: player.current?.videoId) { oldId, newId in
            if sleepAtEndOfTrack, oldId != nil, oldId != newId {
                sleepAtEndOfTrack = false
                player.pause()
            }
        }
        .onDisappear {
            sleepTask?.cancel()
        }
        .sheet(item: $shareMode) { mode in
            if let song = currentSong {
                MacSocialShareComposerSheet(item: .song(song), mode: mode)
            }
        }
    }

    @ViewBuilder
    private func playerContent(song: Song) -> some View {
        if isCompactLayout {
            if showSidePanel {
                sidePanelColumn
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                playerControlsColumn(song: song)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        } else {
            HStack(spacing: MacSpacing.xl) {
                playerControlsColumn(song: song)
                    .frame(maxWidth: showSidePanel ? 500 : 620, maxHeight: .infinity)

                if showSidePanel {
                    sidePanelColumn
                        .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity)
            .animation(.easeInOut(duration: 0.22), value: showSidePanel)
        }
    }

    @ToolbarContentBuilder
    private var playerToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if isCompactLayout {
                Picker("View", selection: compactTab) {
                    Text("Player").tag(CompactTab.player)
                    ForEach(SidePanel.allCases) { panel in
                        Text(panel.rawValue).tag(panel == .queue ? CompactTab.queue : .lyrics)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
            } else {
                if showSidePanel {
                    Picker("Panel", selection: $selectedPanel) {
                        ForEach(SidePanel.allCases) { panel in
                            Text(panel.rawValue).tag(panel)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showSidePanel.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(showSidePanel ? MacTheme.accent : MacTheme.subtle)
                }
                .help(showSidePanel ? "Hide Lyrics & Queue" : "Show Lyrics & Queue")
            }

            Button {
                alwaysOnTop.toggle()
            } label: {
                Image(systemName: alwaysOnTop ? "pin.fill" : "pin")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(alwaysOnTop ? MacTheme.accent : MacTheme.subtle)
            }
            .help(alwaysOnTop ? "Unpin — Stop Floating Above Other Windows" : "Keep Now Playing Above Other Windows")
        }
    }

    private var artworkEdge: CGFloat {
        let controlsWidth: CGFloat
        if isCompactLayout {
            controlsWidth = contentSize.width - 2 * MacSpacing.lg
        } else {
            controlsWidth = showSidePanel
                ? min(500, contentSize.width * 0.52)
                : min(620, contentSize.width * 0.72)
        }
        let reserved: CGFloat = isCompactLayout ? 321 : 356
        let horizontalPadding: CGFloat = isCompactLayout ? 36 : 64
        let fit = min(controlsWidth - horizontalPadding, contentSize.height - reserved)
        let minimumArtwork: CGFloat = isCompactLayout ? 84 : 116
        return min(max(fit, minimumArtwork), 360)
    }

    private var controlsColumnWidth: CGFloat {
        min(max(artworkEdge + 48, 320), max(292, contentSize.width - 2 * MacSpacing.lg))
    }

    private func playerControlsColumn(song: Song) -> some View {
        VStack(spacing: MacSpacing.md) {
            Spacer(minLength: 0)

            VStack(spacing: MacSpacing.md) {
                artworkHero(song: song)

                VStack(spacing: MacSpacing.sm) {
                    if !isCompactLayout {
                        playbackStatusPill
                    }
                    titleRow(song: song)
                    scrubberSection
                    transportSection
                    ViewThatFits(in: .horizontal) {
                        utilityRow
                        compactUtilityRow
                    }
                }
            }
            .padding(.horizontal, isCompactLayout ? MacSpacing.md : MacSpacing.lg)
            .padding(.vertical, MacSpacing.md)
            .frame(maxWidth: controlsColumnWidth)
            .macGlassCard(cornerRadius: 28, tint: MacTheme.accent.opacity(0.035))
            .shadow(color: Color.black.opacity(0.20), radius: 34, y: 18)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }

    private func artworkHero(song: Song) -> some View {
        let shape = RoundedRectangle(cornerRadius: MacRadius.xl, style: .continuous)

        return MacArtworkImage(
            url: song.thumbnailUrl,
            size: artworkEdge,
            cornerRadius: MacRadius.xl,
            pixelSize: Art.header
        )
        .overlay {
            shape.stroke(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.34),
                        Color.white.opacity(0.08),
                        Color.black.opacity(0.16),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1
            )
        }
        .overlay(alignment: .bottomTrailing) {
            if player.isPlaying {
                MacLiveEqualizerView(isAnimating: true, color: .white, barWidth: 2.5, maxHeight: 12)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.48), in: Capsule())
                    .padding(10)
            }
        }
        .shadow(color: MacTheme.accent.opacity(0.20), radius: 28, y: 10)
        .shadow(color: Color.black.opacity(0.34), radius: 24, y: 14)
    }

    private var playbackStatusPill: some View {
        HStack(spacing: 6) {
            MacLiveEqualizerView(isAnimating: player.isPlaying, color: MacTheme.accent, barWidth: 2.5, maxHeight: 11)
            Text(player.isLoading ? "Loading" : (player.isPlaying ? "Now Playing" : "Paused"))
                .font(.caption2.weight(.bold))
                .tracking(0.7)
                .textCase(.uppercase)
        }
        .foregroundStyle(player.isPlaying ? MacTheme.textAccent : MacTheme.subtle)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(MacTheme.accent.opacity(player.isPlaying ? 0.13 : 0.07), in: Capsule())
        .overlay(
            Capsule().stroke(MacTheme.accent.opacity(player.isPlaying ? 0.24 : 0.10), lineWidth: 0.8)
        )
    }

    private func titleRow(song: Song) -> some View {
        VStack(spacing: 4) {
            Text(song.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(MacTheme.primaryText)
                .multilineTextAlignment(.center)
                .lineLimit(2)

            HStack(spacing: 6) {
                Text(song.artist)
                    .font(.title3)
                    .foregroundStyle(MacTheme.subtle)
                    .lineLimit(1)

                if song.isExplicit == true {
                    Text("E")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(MacTheme.subtle)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(MacTheme.elevatedSurface.opacity(0.8), in: RoundedRectangle(cornerRadius: 3))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 42)
        .overlay(alignment: .trailing) {
            Button {
                library.toggleLike(song)
            } label: {
                let liked = library.isLiked(song)
                Image(systemName: liked ? "heart.fill" : "heart")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(liked ? MacTheme.accent : MacTheme.subtle)
                    .frame(width: 36, height: 36)
                    .macGlassCapsule(tint: liked ? MacTheme.accent.opacity(0.16) : nil, interactive: true)
            }
            .buttonStyle(.plain)
            .help(library.isLiked(song) ? "Unlike" : "Like")
        }
    }

    private var scrubberSection: some View {
        VStack(spacing: 4) {
            MacPlayerProgressBar(
                value: Binding(
                    get: { displayedTime },
                    set: { scrubValue = $0 }
                ),
                duration: max(duration, 1),
                tint: MacTheme.accent,
                onEditingChanged: { editing in
                    isScrubbing = editing
                    if !editing {
                        player.seek(to: scrubValue)
                    }
                }
            )

            HStack {
                Text(formatTime(displayedTime))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(MacTheme.subtle)

                Spacer()

                Text("-\(formatTime(max(0, duration - displayedTime)))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(MacTheme.subtle)
            }
        }
    }

    private var transportSection: some View {
        HStack(spacing: isCompactLayout ? MacSpacing.lg : MacSpacing.xl) {
            transportButton(
                "shuffle",
                diameter: 38,
                active: player.isShuffled,
                help: "Shuffle"
            ) {
                MacShuffleModePresenter.shared.activate(for: player)
            }

            transportButton(
                "backward.fill",
                diameter: 46,
                help: "Previous"
            ) {
                player.previous()
            }

            Button {
                player.toggle()
            } label: {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [
                                    MacTheme.accent.opacity(0.95),
                                    MacTheme.accent.opacity(0.72),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 70, height: 70)
                        .overlay(
                            Circle().stroke(Color.white.opacity(0.24), lineWidth: 1)
                        )
                        .shadow(color: MacTheme.accent.opacity(0.45), radius: 18, y: 8)

                    if player.isLoading {
                        ProgressView()
                            .controlSize(.regular)
                            .tint(.white)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: player.isPlaying ? 0 : 2)
                    }
                }
            }
            .buttonStyle(.plain)
            .help(player.isPlaying ? "Pause" : "Play")

            transportButton(
                "forward.fill",
                diameter: 46,
                help: "Next"
            ) {
                player.next()
            }

            transportButton(
                repeatIcon,
                diameter: 38,
                active: player.repeatMode != .off,
                help: "Repeat"
            ) {
                player.cycleRepeat()
            }
        }
    }

    private func transportButton(
        _ systemName: String,
        diameter: CGFloat,
        active: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: diameter * 0.40, weight: .semibold))
                .foregroundStyle(active ? MacTheme.accent : MacTheme.primaryText)
                .frame(width: diameter, height: diameter)
                .macGlassCapsule(tint: active ? MacTheme.accent.opacity(0.18) : nil, interactive: true)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var repeatIcon: String {
        switch player.repeatMode {
        case .off, .all: return "repeat"
        case .one: return "repeat.1"
        }
    }

    private var volumeControl: some View {
        HStack(spacing: 6) {
            Button {
                player.setVolume(player.volume > 0.01 ? 0 : 0.8)
            } label: {
                Image(systemName: volumeIcon)
                    .font(.subheadline)
                    .foregroundStyle(MacTheme.subtle)
                    .frame(width: 18)
            }
            .buttonStyle(.plain)

            Slider(
                value: Binding(
                    get: { Double(player.volume) },
                    set: { player.setVolume(Float($0)) }
                ),
                in: 0...1
            )
            .controlSize(.small)
            .tint(MacTheme.accent)
            .frame(minWidth: 60, maxWidth: 130)
        }
    }

    private var playbackSpeedMenu: some View {
        Menu {
            ForEach(playbackSpeeds, id: \.self) { speed in
                Button {
                    player.setPlaybackRate(Float(speed))
                    settings.playbackSpeed = speed
                } label: {
                    HStack {
                        Text(formatSpeed(speed))
                        if abs(Double(player.playbackRate) - speed) < 0.01 {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Text(formatSpeed(Double(player.playbackRate)))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(abs(Double(player.playbackRate) - 1.0) > 0.01 ? MacTheme.accent : MacTheme.subtle)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Playback Speed")
    }

    private var sleepTimerMenu: some View {
        Menu {
            Button("Off") {
                cancelSleepTimer()
            }
            Divider()
            ForEach([15, 30, 45, 60], id: \.self) { minutes in
                Button("\(minutes) minutes") {
                    startSleepTimer(minutes: minutes)
                }
            }
            Button("End of Track") {
                sleepTask?.cancel()
                sleepDeadline = nil
                sleepAtEndOfTrack = true
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: hasActiveSleepTimer ? "moon.zzz.fill" : "moon.zzz")
                    .font(.caption)
                if sleepAtEndOfTrack {
                    Text("End")
                        .font(.caption2)
                } else if let sleepDeadline {
                    Text(sleepDeadline, style: .timer)
                        .font(.caption2.monospacedDigit())
                }
            }
            .foregroundStyle(hasActiveSleepTimer ? MacTheme.accent : MacTheme.subtle)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Sleep Timer")
    }

    @ViewBuilder
    private var socialMenu: some View {
        if let song = currentSong {
            Menu {
                Button {
                    Task {
                        await socialCenter.quickStartSharedPlaylist(
                            title: song.title,
                            initialTrack: song.asSocialTrackRef,
                            initialQueue: player.queue.prefix(10).map(\.asSocialTrackRef)
                        )
                        dismiss()
                    }
                } label: {
                    Label("Start Shared Playlists", systemImage: "waveform.badge.plus")
                }

                Button {
                    Task {
                        await socialCenter.quickStartSharePlay(
                            title: song.title,
                            initialTrack: song.asSocialTrackRef
                        )
                    }
                } label: {
                    Label("SharePlay", systemImage: "shareplay")
                }

                Divider()

                Button {
                    shareMode = .musicDrop
                } label: {
                    Label("Music Drop…", systemImage: "dot.radiowaves.left.and.right")
                }

                Button {
                    shareMode = .messages
                } label: {
                    Label("Send in Messages…", systemImage: "bubble.left.and.bubble.right")
                }

                Button {
                    let shareText = "\(song.title) — \(song.artist)\nhttps://music.youtube.com/watch?v=\(song.videoId)"
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(shareText, forType: .string)
                    socialCenter.showStatusBanner("Song link copied to clipboard")
                } label: {
                    Label("Share Song", systemImage: "square.and.arrow.up")
                }
            } label: {
                Image(systemName: "person.2")
                    .font(.caption)
                    .foregroundStyle(socialCenter.hasActiveSharedSession ? MacTheme.accent : MacTheme.subtle)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Social & Sharing")
        }
    }

    private var utilityRow: some View {
        HStack(spacing: MacSpacing.md) {
            volumeControl
            playbackSpeedMenu
            sleepTimerMenu
            socialMenu
        }
        .padding(.horizontal, MacSpacing.sm)
        .padding(.vertical, 7)
        .macGlassCapsule()
    }

    private var compactUtilityRow: some View {
        HStack(spacing: MacSpacing.md) {
            Button {
                player.setVolume(player.volume > 0.01 ? 0 : 0.8)
            } label: {
                Image(systemName: volumeIcon)
                    .font(.subheadline)
                    .foregroundStyle(MacTheme.subtle)
                    .frame(width: 18)
            }
            .buttonStyle(.plain)
            .help("Mute / Unmute")

            playbackSpeedMenu
            sleepTimerMenu
            socialMenu
        }
        .padding(.horizontal, MacSpacing.sm)
        .padding(.vertical, 7)
        .macGlassCapsule()
    }

    private var sidePanelColumn: some View {
        Group {
            switch selectedPanel {
            case .lyrics:
                MacLyricsView()
            case .queue:
                MacQueueView()
            }
        }
        .macGlassCard(cornerRadius: MacRadius.xl)
    }

    private var volumeIcon: String {
        if player.volume <= 0.01 { return "speaker.slash.fill" }
        if player.volume < 0.4 { return "speaker.wave.1.fill" }
        if player.volume < 0.75 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private func startSleepTimer(minutes: Int) {
        sleepTask?.cancel()
        sleepAtEndOfTrack = false
        let deadline = Date().addingTimeInterval(TimeInterval(minutes * 60))
        sleepDeadline = deadline
        sleepTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(minutes * 60))
            guard !Task.isCancelled else { return }
            sleepDeadline = nil
            player.pause()
        }
    }

    private func cancelSleepTimer() {
        sleepTask?.cancel()
        sleepTask = nil
        sleepDeadline = nil
        sleepAtEndOfTrack = false
    }

    private func formatSpeed(_ speed: Double) -> String {
        if speed == floor(speed) {
            return String(format: "%.1fx", speed)
        }
        return String(format: "%.2gx", speed)
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct MacPlayerProgressBar: View {
    @Binding var value: Double
    var duration: Double
    var tint: Color
    var onEditingChanged: (Bool) -> Void

    @State private var isDragging = false

    private var upperBound: Double {
        max(duration, 1)
    }

    private var progress: Double {
        min(max(value / upperBound, 0), 1)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let knobDiameter: CGFloat = isDragging ? 15 : 11
            let knobTravel = max(width - knobDiameter, 1)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.12))

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.78), tint],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(7, width * progress))
            }
            .frame(height: isDragging ? 8 : 6)
            .overlay(alignment: .leading) {
                Circle()
                    .fill(.white)
                    .frame(width: knobDiameter, height: knobDiameter)
                    .shadow(color: Color.black.opacity(0.22), radius: 3, y: 1)
                    .offset(x: knobTravel * progress)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let began = !isDragging
                        isDragging = true
                        updateValue(at: drag.location.x, width: width)
                        if began {
                            onEditingChanged(true)
                        }
                    }
                    .onEnded { drag in
                        updateValue(at: drag.location.x, width: width)
                        isDragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: 24)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityHint("Adjusts where playback resumes")
        .accessibilityAdjustableAction { direction in
            let delta = max(5, upperBound * 0.05)
            switch direction {
            case .increment:
                value = min(upperBound, value + delta)
                onEditingChanged(false)
            case .decrement:
                value = max(0, value - delta)
                onEditingChanged(false)
            @unknown default:
                break
            }
        }
    }

    private func updateValue(at location: CGFloat, width: CGFloat) {
        let ratio = min(max(location / max(width, 1), 0), 1)
        value = ratio * upperBound
    }
}

private struct MacPlayerWindowConfigurator: NSViewRepresentable {
    var alwaysOnTop: Bool

    final class TrackerView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?(window)
        }
    }

    func makeNSView(context: Context) -> TrackerView {
        let view = TrackerView()
        view.onWindowChange = { [alwaysOnTop] window in
            apply(alwaysOnTop: alwaysOnTop, to: window)
        }
        return view
    }

    func updateNSView(_ nsView: TrackerView, context: Context) {
        nsView.onWindowChange = { [alwaysOnTop] window in
            apply(alwaysOnTop: alwaysOnTop, to: window)
        }
        apply(alwaysOnTop: alwaysOnTop, to: nsView.window)
    }

    private func apply(alwaysOnTop: Bool, to window: NSWindow?) {
        guard let window else { return }
        window.isMovableByWindowBackground = true
        window.level = alwaysOnTop ? .floating : .normal
        window.standardWindowButton(.closeButton)?.isEnabled = true
        window.standardWindowButton(.miniaturizeButton)?.isEnabled = true
        window.standardWindowButton(.zoomButton)?.isEnabled = true
    }
}
