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

                Rectangle()
                    .fill(
                        colorScheme == .dark
                            ? Color.black.opacity(0.38)
                            : Color.white.opacity(0.28)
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

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: MacLibrary
    @EnvironmentObject private var player: MacPlayer
    @EnvironmentObject private var settings: MacSettingsStore
    @EnvironmentObject private var socialCenter: MacSocialCenter

    @State private var selectedPanel: SidePanel = .lyrics
    @State private var showSidePanel = true
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    @State private var shareMode: MacSocialShareMode?

    // Local Sleep Timer state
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

    var body: some View {
        ZStack {
            MacBlurredArtworkBackdrop(
                artworkURL: currentSong?.thumbnailUrl,
                animated: settings.animatedBackground
            )

            VStack(spacing: 0) {
                topBar
                Divider()
                    .opacity(0.25)

                if let song = currentSong {
                    HStack(spacing: MacSpacing.xl) {
                        playerControlsColumn(song: song)
                            .frame(maxWidth: showSidePanel ? 420 : 520, maxHeight: .infinity)

                        if showSidePanel {
                            sidePanelColumn
                                .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .padding(MacSpacing.xl)
                    .animation(.easeInOut(duration: 0.22), value: showSidePanel)
                } else {
                    ContentUnavailableView(
                        "Nothing Playing",
                        systemImage: "music.note",
                        description: Text("Select a song from your library or search to start listening.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 760, minHeight: 540)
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

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: MacSpacing.md) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .macGlassCapsule(interactive: true)
            .help("Close Now Playing")

            Text("Now Playing")
                .font(MacType.cardTitle)
                .foregroundStyle(MacTheme.primaryText)

            Spacer()

            HStack(spacing: MacSpacing.xs) {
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
                        .frame(width: 30, height: 28)
                }
                .buttonStyle(.plain)
                .macGlassCapsule(interactive: true)
                .help(showSidePanel ? "Hide Lyrics & Queue" : "Show Lyrics & Queue")
            }
        }
        .padding(.horizontal, MacSpacing.lg)
        .padding(.vertical, MacSpacing.sm)
    }

    // MARK: - Left Column (Artwork + Controls)

    private func playerControlsColumn(song: Song) -> some View {
        VStack(spacing: MacSpacing.lg) {
            Spacer(minLength: 0)

            MacArtworkImage(
                url: song.thumbnailUrl,
                size: showSidePanel ? 270 : 320,
                cornerRadius: MacRadius.lg,
                pixelSize: Art.header
            )
            .shadow(color: Color.black.opacity(0.32), radius: 24, y: 12)

            HStack(alignment: .center, spacing: MacSpacing.md) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(MacTheme.primaryText)
                        .lineLimit(2)

                    Text(song.artist)
                        .font(.title3)
                        .foregroundStyle(MacTheme.subtle)
                        .lineLimit(1)
                }

                Spacer()

                Button {
                    library.toggleLike(song)
                } label: {
                    let liked = library.isLiked(song)
                    Image(systemName: liked ? "heart.fill" : "heart")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(liked ? MacTheme.accent : MacTheme.subtle)
                        .padding(8)
                }
                .buttonStyle(.plain)
                .help(library.isLiked(song) ? "Unlike" : "Like")
            }
            .frame(maxWidth: 360)

            scrubberSection
                .frame(maxWidth: 360)

            transportSection

            utilityRow
                .frame(maxWidth: 360)

            Spacer(minLength: 0)
        }
    }

    private var scrubberSection: some View {
        VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { displayedTime },
                    set: { scrubValue = $0 }
                ),
                in: 0...max(duration, 1),
                onEditingChanged: { editing in
                    isScrubbing = editing
                    if !editing {
                        player.seek(to: scrubValue)
                    }
                }
            )
            .tint(MacTheme.accent)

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
        HStack(spacing: MacSpacing.lg) {
            Button {
                MacShuffleModePresenter.shared.activate(for: player)
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(player.isShuffled ? MacTheme.accent : MacTheme.subtle)
            }
            .buttonStyle(.plain)
            .help("Shuffle")

            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(MacTheme.primaryText)
            }
            .buttonStyle(.plain)
            .help("Previous")

            Button {
                player.toggle()
            } label: {
                if player.isLoading {
                    ProgressView()
                        .controlSize(.regular)
                        .frame(width: 54, height: 54)
                } else {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 54, weight: .semibold))
                        .foregroundStyle(MacTheme.primaryText)
                }
            }
            .buttonStyle(.plain)
            .help(player.isPlaying ? "Pause" : "Play")

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(MacTheme.primaryText)
            }
            .buttonStyle(.plain)
            .help("Next")

            Button {
                player.cycleRepeat()
            } label: {
                Image(systemName: repeatIcon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(player.repeatMode == .off ? MacTheme.subtle : MacTheme.accent)
            }
            .buttonStyle(.plain)
            .help("Repeat")
        }
    }

    private var repeatIcon: String {
        switch player.repeatMode {
        case .off, .all: return "repeat"
        case .one: return "repeat.1"
        }
    }

    private var utilityRow: some View {
        HStack(spacing: MacSpacing.md) {
            // Volume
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
            }

            // Playback Speed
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
                    .macGlassCapsule(interactive: true)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Playback Speed")

            // Sleep Timer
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
                .macGlassCapsule(interactive: true)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Sleep Timer")

            // Social Actions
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
                        .macGlassCapsule(interactive: true)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Social & Sharing")
            }
        }
    }

    // MARK: - Right Column (Lyrics / Queue)

    private var sidePanelColumn: some View {
        Group {
            switch selectedPanel {
            case .lyrics:
                MacLyricsView()
            case .queue:
                MacQueueView()
            }
        }
        .macGlassCard(cornerRadius: MacRadius.lg)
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
