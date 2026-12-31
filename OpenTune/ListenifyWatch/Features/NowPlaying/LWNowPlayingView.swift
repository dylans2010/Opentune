import SwiftUI

extension Notification.Name {
    /// Posted by the Now Playing back button so the root paged tabs return to
    /// Home when Now Playing is showing as a tab rather than a pushed page.
    static let lwNowPlayingBack = Notification.Name("lw.nowPlaying.back")
}

/// Now Playing screen. It always reads live playback state and never restores
/// a cached track or queue.
struct LWNowPlayingView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    var body: some View {
        // Observe the playback manager itself: `app.playback` is a nested
        // ObservableObject, so changes to its snapshot must refresh this view
        // or on-watch playback never appears while the screen is open.
        LWNowPlayingContent(playback: app.playback)
    }
}

private struct LWNowPlayingContent: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var playback: LWPlaybackManager
    @ObservedObject private var cache = LWArtworkCache.shared

    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    @State private var showVolume = false
    @State private var crownValue: Double = 1
    @State private var lastAudibleVolume: Double = 0.8

    private var playbackArtworkID: String? {
        if let id = playback.snapshot?.track?.artworkID, !id.isEmpty { return id }
        if let trackID = playback.snapshot?.track?.id {
            return app.library.tracks.first(where: { $0.id == trackID })?.track.artworkID
        }
        return nil
    }

    private var duration: Double {
        max(playback.duration, playback.currentTrack?.duration ?? 0, 1)
    }

    private var elapsed: Double {
        if isScrubbing { return min(scrubValue, duration) }
        return min(max(0, playback.position), duration)
    }

    private var progress: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, elapsed / duration))
    }

    var body: some View {
        ZStack {
            backdrop

            VStack(spacing: 4) {
                topBar

                if let track = playback.snapshot?.track {
                    artwork
                    trackInfo(track)
                    if showVolume {
                        volumePanel
                    } else {
                        transport
                    }
                } else {
                    emptyState
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .ignoresSafeArea(edges: .bottom)
        .task {
            playback.beginTicking()
            requestPlaybackArtwork()
            crownValue = playback.effectiveVolume
        }
        .onDisappear { playback.endTicking() }
        .onChange(of: playback.snapshot?.track?.artworkID) { _ in
            requestPlaybackArtwork()
        }
        .onChange(of: playback.snapshot?.track?.id) { _ in
            requestPlaybackArtwork()
            showVolume = false
        }
        .onChange(of: playback.effectiveVolume) { newValue in
            if abs(crownValue - newValue) > 0.005 { crownValue = newValue }
        }
        .accessibilityIdentifier("watch-now-playing-screen")
    }

    // MARK: Backdrop

    /// Dark full-screen wash with a soft glow taken from the current artwork.
    @ViewBuilder
    private var backdrop: some View {
        ZStack {
            Color.black
            if let artworkID = playbackArtworkID,
               let bitmap = LWArtworkStore.shared.bitmap(for: artworkID) {
                let _ = cache.updateToken
                Image(decorative: bitmap.image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 360, height: 360)
                    .blur(radius: 34)
                    .opacity(0.58)
            } else {
                RadialGradient(
                    colors: [LWPalette.neutralArtwork.opacity(0.55), .clear],
                    center: .center,
                    startRadius: 10,
                    endRadius: 190
                )
            }
            LinearGradient(
                colors: [Color.black.opacity(0.28), Color.black.opacity(0.5), Color.black.opacity(0.86)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 4) {
            glassCircleButton(systemImage: "chevron.left", size: 32, accessibility: "Back") {
                LWHaptics.tap()
                dismiss()
                NotificationCenter.default.post(name: .lwNowPlayingBack, object: nil)
            }

            Spacer(minLength: 0)

            Text(playback.snapshot?.track == nil ? "Now Playing" : LWFormat.time(elapsed))
                .font(.system(.footnote, design: .rounded).weight(.semibold))
                .foregroundStyle(.white)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityLabel(playback.snapshot?.track == nil ? "Now Playing" : "Elapsed time")
                .accessibilityValue(LWFormat.time(elapsed))

            Spacer(minLength: 0)

            if playback.snapshot?.track != nil {
                Button {
                    LWHaptics.tap()
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showVolume.toggle()
                    }
                    if showVolume {
                        crownValue = playback.effectiveVolume
                    }
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        Circle()
                            .fill(Color.white.opacity(0.14))
                            .frame(width: 32, height: 32)
                            .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.6))
                        Image(systemName: volumeSymbol)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                        Image(systemName: "ellipsis")
                            .font(.system(size: 6, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 12, height: 12)
                            .background(Color.black.opacity(0.72), in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.4))
                            .offset(x: 1, y: 1)
                    }
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Volume")
                .accessibilityValue("\(Int((playback.effectiveVolume * 100).rounded())) percent")
                .accessibilityIdentifier("watch-now-playing-volume")
            } else {
                Color.clear.frame(width: 32, height: 32)
            }
        }
        .padding(.top, 2)
    }

    private var volumeSymbol: String {
        let volume = playback.effectiveVolume
        if volume <= 0.001 { return "speaker.slash.fill" }
        if volume < 0.4 { return "speaker.wave.1.fill" }
        return "speaker.wave.2.fill"
    }

    private func glassCircleButton(
        systemImage: String,
        size: CGFloat,
        accessibility: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Color.white.opacity(0.14), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.6))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibility)
    }

    // MARK: Artwork and labels

    @ViewBuilder
    private var artwork: some View {
        if let artworkID = playbackArtworkID, !artworkID.isEmpty {
            let _ = cache.updateToken
            LWArtworkView(artworkID: artworkID, size: 112, cornerRadius: 26)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: playback.isPlaying ? "waveform" : "music.note")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(
                            LinearGradient(
                                colors: [Color(red: 0.46, green: 0.36, blue: 1.0), Color(red: 0.24, green: 0.52, blue: 1.0)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(.white.opacity(0.25), lineWidth: 0.5)
                        )
                        .offset(x: 5, y: 5)
                        .accessibilityHidden(true)
                }
                .shadow(color: .black.opacity(0.4), radius: 10, y: 5)
        } else {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LWPalette.card)
                .frame(width: 112, height: 112)
                .overlay {
                    Image(systemName: "music.note")
                        .font(.system(size: 36))
                        .foregroundStyle(LWPalette.secondaryText)
                }
                .shadow(color: .black.opacity(0.4), radius: 10, y: 5)
        }
    }

    private func trackInfo(_ track: LCWTrackSnapshot) -> some View {
        VStack(spacing: 1) {
            Text(track.title)
                .font(.system(.title3, design: .rounded).weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.62)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(track.artist)
                .font(.system(.footnote, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.62))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if playback.isIndependent {
                watchPlayingBadge
                    .padding(.top, 1)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Clear status so the wearer can see the music is playing on this Apple
    /// Watch itself, not on the paired iPhone.
    private var watchPlayingBadge: some View {
        HStack(spacing: 3) {
            Image(systemName: playback.isPlaying ? "applewatch.radiowaves.left.and.right" : "applewatch")
                .font(.system(size: 8, weight: .semibold))
            Text(playback.isPlaying ? "Playing on Apple Watch" : "Paused on Apple Watch")
                .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(LWPalette.accent.opacity(playback.isPlaying ? 0.82 : 0.35), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("watch-now-playing-badge")
    }

    // MARK: Transport

    private var transport: some View {
        HStack(spacing: 12) {
            glassCircleButton(systemImage: "backward.fill", size: 42, accessibility: "Previous song") {
                LWHaptics.tap()
                playback.previous()
            }

            playRingButton

            glassCircleButton(systemImage: "forward.fill", size: 42, accessibility: "Next song") {
                LWHaptics.tap()
                playback.next()
            }
        }
        .padding(.top, 1)
    }

    private var playRingButton: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.18), lineWidth: 3.5)
            Circle()
                .trim(from: 0, to: max(0.001, progress))
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.95), Color.white.opacity(0.7)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            Circle()
                .fill(Color.black.opacity(0.28))
            Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(.white)
                .offset(x: playback.isPlaying ? 0 : 1.5)
        }
        .frame(width: 64, height: 64)
        .overlay {
            GeometryReader { geometry in
                Color.clear
                    .contentShape(Circle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
                                let dx = value.location.x - center.x
                                let dy = value.location.y - center.y
                                var angle = atan2(dy, dx) + .pi / 2
                                if angle < 0 { angle += 2 * .pi }
                                let fraction = min(1, max(0, angle / (2 * .pi)))
                                isScrubbing = true
                                scrubValue = fraction * duration
                            }
                            .onEnded { _ in
                                guard isScrubbing else { return }
                                let target = scrubValue
                                isScrubbing = false
                                playback.seek(to: target)
                                LWHaptics.scrubTick()
                            }
                    )
            }
        }
        .frame(width: 66, height: 66)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
        .accessibilityValue("\(LWFormat.time(elapsed)) of \(LWFormat.time(duration))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                playback.seek(to: min(duration, elapsed + 10))
            case .decrement:
                playback.seek(to: max(0, elapsed - 10))
            @unknown default:
                break
            }
        }
        .overlay {
            // The centre tap target stays separate from the ring scrub gesture.
            Button {
                LWHaptics.tap()
                playback.toggle()
            } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(.clear)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        }
    }

    // MARK: Volume

    private var volumePanel: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    LWHaptics.tap()
                    let current = playback.effectiveVolume
                    if current <= 0.001 {
                        applyVolume(lastAudibleVolume)
                    } else {
                        lastAudibleVolume = current
                        applyVolume(0)
                    }
                } label: {
                    Image(systemName: volumeSymbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playback.effectiveVolume <= 0.001 ? "Unmute" : "Mute")

                Slider(
                    value: Binding(
                        get: { playback.effectiveVolume },
                        set: { applyVolume($0) }
                    ),
                    in: 0...1
                )
                .tint(LWPalette.accent)
                .accessibilityLabel("Volume")
                .accessibilityValue("\(Int((playback.effectiveVolume * 100).rounded())) percent")

                Text("\(Int((playback.effectiveVolume * 100).rounded()))%")
                    .font(.system(size: 9, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 30, alignment: .trailing)
            }

            Text("Turn the Digital Crown to adjust volume")
                .font(.system(size: 8, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 0.6)
        )
        .focusable()
        .digitalCrownRotation(
            $crownValue,
            from: 0,
            through: 1,
            by: 0.01,
            sensitivity: .low,
            isContinuous: false,
            isHapticFeedbackEnabled: true
        )
        .onChange(of: crownValue) { newValue in
            guard showVolume else { return }
            if abs(newValue - playback.effectiveVolume) > 0.005 {
                applyVolume(newValue)
            }
        }
        .accessibilityIdentifier("watch-now-playing-volume-panel")
    }

    private func applyVolume(_ value: Double) {
        let clamped = min(1, max(0, value))
        if abs(crownValue - clamped) > 0.005 { crownValue = clamped }
        if clamped > 0.01 { lastAudibleVolume = clamped }
        playback.setVolume(clamped)
    }

    // MARK: Empty state

    private var emptyState: some View {
        VStack(spacing: 8) {
            LWEmptyState(
                symbol: "music.note",
                title: "Nothing Playing",
                message: emptyMessage
            )
            LWPrimaryButton(title: "Refresh", systemImage: "arrow.clockwise") {
                app.refreshConnection()
                playback.refresh()
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 10)
    }

    private var emptyMessage: String {
        if playback.playbackMode == .independent {
            return "Pick a downloaded song in the Library to play it on this Apple Watch."
        }
        return app.isReachable
            ? "Start a song on your iPhone, or pick one in the Library."
            : "Open Listenify on your iPhone to keep listening."
    }

    private func requestPlaybackArtwork() {
        if let artworkID = playbackArtworkID, !artworkID.isEmpty {
            cache.request(artworkID, pixelSize: 200)
        }
    }
}
