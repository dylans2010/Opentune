import SwiftUI
import WatchKit

/// Full-screen Now Playing. The song cover fills the whole watch display, with
/// controls layered on dark scrims so text stays readable on bright art.
struct LWNowPlayingView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var cache = LWArtworkCache.shared

    @State private var tint: Color = LWPalette.background
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    @State private var crownValue: Double = 0.5

    private var screenSize: CGSize {
        let bounds = WKInterfaceDevice.current().screenBounds.size
        return bounds.width > 0 && bounds.height > 0 ? bounds : CGSize(width: 184, height: 224)
    }

    /// Uses the playing track artwork, or the synced library artwork when the
    /// playback snapshot has none (for example after Songwork artwork recovery).
    private var playbackArtworkID: String? {
        if let id = app.playback.snapshot?.track?.artworkID, !id.isEmpty { return id }
        if let trackID = app.playback.snapshot?.track?.id {
            return app.library.tracks.first(where: { $0.id == trackID })?.track.artworkID
        }
        return nil
    }

    var body: some View {
        GeometryReader { geometry in
            let _ = cache.updateToken
            ZStack {
                let fullSize = CGSize(
                    width: max(screenSize.width, geometry.size.width),
                    height: max(screenSize.height, geometry.size.height)
                )
                if let track = app.playback.snapshot?.track {
                    fullCover(artworkID: playbackArtworkID, size: fullSize)
                    scrims.frame(width: fullSize.width, height: fullSize.height)
                    content(track: track)
                        .frame(width: fullSize.width, height: fullSize.height)
                } else {
                    backdrop
                    emptyContent
                        .frame(width: fullSize.width, height: fullSize.height)
                }
            }
            .frame(width: fullSizeWidth(geometry), height: fullSizeHeight(geometry), alignment: .center)
        }
        .ignoresSafeArea()
        .background(LKSolariumBackdrop(tint: tint))
        .navigationTitle("")
        .task {
            app.playback.beginTicking()
            await loadTint()
            requestPlaybackArtwork()
        }
        .onDisappear { app.playback.endTicking() }
        .onChange(of: app.playback.snapshot?.track?.artworkID) { _ in
            requestPlaybackArtwork()
            Task { await loadTint() }
        }
        .onChange(of: app.playback.snapshot?.track?.id) { _ in
            requestPlaybackArtwork()
            Task { await loadTint() }
        }
        .onChange(of: app.playback.snapshot?.volume) { newValue in
            if let newValue, !isScrubbing { crownValue = newValue }
        }
    }

    private func fullSizeWidth(_ geometry: GeometryProxy) -> CGFloat {
        max(screenSize.width, geometry.size.width)
    }

    private func fullSizeHeight(_ geometry: GeometryProxy) -> CGFloat {
        max(screenSize.height, geometry.size.height)
    }

    // MARK: Full-bleed cover

    @ViewBuilder
    private func fullCover(artworkID: String?, size: CGSize) -> some View {
        if let artworkID, let bitmap = LWArtworkStore.shared.bitmap(for: artworkID, pixelSize: 600) {
            Image(decorative: bitmap.image, scale: 1)
                .resizable()
                .interpolation(.high)
                .antialiased(true)
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped()
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: artworkID)
        } else {
            ZStack {
                LKSolariumBackdrop(tint: tint)
                Image(systemName: "music.note")
                    .font(.system(size: 72, weight: .medium))
                    .foregroundStyle(.white.opacity(0.16))
            }
            .frame(width: size.width, height: size.height)
        }
    }

    private var backdrop: some View {
        LKSolariumBackdrop(tint: tint)
            .ignoresSafeArea()
    }

    private var scrims: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [.black.opacity(0.58), .black.opacity(0.18), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 74)
            Spacer(minLength: 0)
            LinearGradient(
                colors: [.clear, .black.opacity(0.52), .black.opacity(0.86)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 188)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: Content

    @ViewBuilder
    private func content(track: LCWTrackSnapshot) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            VStack(spacing: 4) {
                VStack(spacing: 0) {
                    Text(track.title)
                        .font(.system(.caption, design: .rounded).weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.7)
                    Text(track.artist)
                        .font(.system(size: 11, design: .rounded).weight(.medium))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                }
                .padding(.horizontal, 6)

                progressBar(track: track)
                transport
                secondaryControls

                if app.capabilities.supportsCrownVolume && !app.playback.isIndependent {
                    volumeControl
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .lkLiquidGlass(
                RoundedRectangle(cornerRadius: 24, style: .continuous),
                tint: Color.black.opacity(0.28),
                interactive: true
            )
            .padding(.horizontal, 4)
            .padding(.bottom, 4)
        }
    }

    private var emptyContent: some View {
        VStack(spacing: 10) {
            LWEmptyState(
                symbol: "music.note.list",
                title: "Nothing Playing",
                message: app.isReachable
                    ? "Start a song on your iPhone, or pick one in the Library."
                    : "Your iPhone is not reachable. Open Listenify on your iPhone to keep listening."
            )
            LWPrimaryButton(title: "Refresh", systemImage: "arrow.clockwise") {
                app.refreshConnection()
            }
        }
        .padding(.horizontal, 6)
    }

    private func progressBar(track: LCWTrackSnapshot) -> some View {
        let duration = max(app.playback.duration, track.duration, 1)
        let position = isScrubbing ? scrubValue : min(app.playback.position, duration)
        return VStack(spacing: 1) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.24))
                    Capsule()
                        .fill(Color.white)
                        .frame(width: max(0, geometry.size.width * CGFloat(min(1, position / duration))))
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            isScrubbing = true
                            let width = max(1, geometry.size.width)
                            scrubValue = min(duration, max(0, Double(value.location.x / width) * duration))
                        }
                        .onEnded { _ in
                            isScrubbing = false
                            app.playback.seek(to: scrubValue)
                            LWHaptics.scrubTick()
                        }
                )
            }
            .frame(height: 12)
            .accessibilityElement()
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(LWFormat.time(position)) of \(LWFormat.time(duration))")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: app.playback.seek(to: min(duration, app.playback.position + 10))
                case .decrement: app.playback.seek(to: max(0, app.playback.position - 10))
                @unknown default: break
                }
            }

            HStack {
                Text(LWFormat.time(position)).accessibilityHidden(true)
                Spacer()
                Text(LWFormat.signedTime(duration - position)).accessibilityHidden(true)
            }
            .font(.system(size: 9, design: .rounded).monospacedDigit())
            .foregroundStyle(.white.opacity(0.72))
        }
    }

    private var transport: some View {
        HStack(spacing: 18) {
            Button {
                LWHaptics.tap()
                app.playback.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous song")

            Button {
                LWHaptics.tap()
                app.playback.toggle()
            } label: {
                ZStack {
                    Circle().fill(Color.white).frame(width: 42, height: 42)
                    Image(systemName: app.playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.black)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(app.playback.isPlaying ? "Pause" : "Play")

            Button {
                LWHaptics.tap()
                app.playback.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next song")
        }
    }

    private var secondaryControls: some View {
        HStack(spacing: 15) {
            Button {
                LWHaptics.tap()
                app.playback.setShuffle(!(app.playback.snapshot?.shuffleEnabled ?? false))
            } label: {
                Image(systemName: "shuffle")
                    .foregroundStyle(isShuffling ? LWPalette.accent : Color.white.opacity(0.68))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Shuffle")
            .accessibilityValue(isShuffling ? "On" : "Off")

            Button {
                LWHaptics.tap()
                app.playback.setRepeat(nextRepeatMode)
            } label: {
                Image(systemName: repeatSymbol)
                    .foregroundStyle(isRepeating ? LWPalette.accent : Color.white.opacity(0.68))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Repeat")
            .accessibilityValue(repeatValueLabel)

            Button {
                LWHaptics.tap()
                app.playback.setLiked(!isLiked)
            } label: {
                Image(systemName: isLiked ? "heart.fill" : "heart")
                    .foregroundStyle(isLiked ? LWPalette.accent : Color.white.opacity(0.68))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isLiked ? "Remove from favourites" : "Add to favourites")

            NavigationLink {
                LWQueueView()
            } label: {
                Image(systemName: "list.bullet").foregroundStyle(Color.white.opacity(0.68))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Queue")

            NavigationLink {
                LWLyricsView()
            } label: {
                Image(systemName: "quote.bubble").foregroundStyle(Color.white.opacity(0.68))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Lyrics")
        }
        .font(.system(size: 13))
    }

    private var volumeControl: some View {
        HStack(spacing: 5) {
            Image(systemName: crownValue <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.72))
            Text("Crown")
                .font(.system(size: 9, design: .rounded))
                .foregroundStyle(.white.opacity(0.72))
            Spacer(minLength: 0)
            Text("\(Int((crownValue * 100).rounded()))%")
                .font(.system(size: 9, design: .rounded).monospacedDigit())
                .foregroundStyle(.white.opacity(0.72))
        }
        .padding(.horizontal, 4)
        .digitalCrownRotation($crownValue)
        .onChange(of: crownValue) { newValue in
            let clamped = min(max(newValue, 0), 1)
            if clamped != newValue { crownValue = clamped }
            app.playback.setVolume(clamped)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int((crownValue * 100).rounded())) percent")
    }

    // MARK: Helpers

    private var isShuffling: Bool { app.playback.snapshot?.shuffleEnabled == true }
    private var isLiked: Bool { app.playback.snapshot?.isLiked == true }

    private var isRepeating: Bool {
        (app.playback.snapshot?.repeatMode ?? .off) != .off
    }

    private var nextRepeatMode: LCWRepeatMode {
        switch app.playback.snapshot?.repeatMode ?? .off {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    private var repeatSymbol: String {
        (app.playback.snapshot?.repeatMode ?? .off) == .one ? "repeat.1" : "repeat"
    }

    private var repeatValueLabel: String {
        switch app.playback.snapshot?.repeatMode ?? .off {
        case .off: return "Off"
        case .all: return "All"
        case .one: return "One"
        }
    }

    private func loadTint() async {
        tint = LWArtworkStore.shared.color(for: playbackArtworkID)
    }

    private func requestPlaybackArtwork() {
        if let artworkID = playbackArtworkID, !artworkID.isEmpty {
            cache.request(artworkID, pixelSize: 600)
        }
    }
}
