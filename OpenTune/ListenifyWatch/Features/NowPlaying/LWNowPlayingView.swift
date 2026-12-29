import SwiftUI

struct LWNowPlayingView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var tint: Color = LWPalette.background
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    @State private var crownValue: Double = 0.5

    var body: some View {
        ZStack {
            backdrop
            content
        }
        .background(LWPalette.background)
        .navigationTitle("")
        .task {
            app.playback.beginTicking()
            await loadTint()
        }
        .onDisappear { app.playback.endTicking() }
        .onChange(of: app.playback.snapshot?.track?.artworkID) { _ in
            Task { await loadTint() }
        }
        .onChange(of: app.playback.snapshot?.volume) { newValue in
            if let newValue, !isScrubbing { crownValue = newValue }
        }
    }

    // MARK: Background

    private var backdrop: some View {
        LinearGradient(
            colors: [tint.opacity(0.85), tint.opacity(0.32), LWPalette.background],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: tint)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if let track = app.playback.snapshot?.track {
            VStack(spacing: 5) {
                HStack(spacing: 4) {
                    LWScreenTitle(title: "Now Playing", tint: tint, alpha: 0.85, compact: true)
                    Spacer(minLength: 0)
                    LWRemoteStateBanner(isReachable: app.isReachable, isIndependent: app.playback.isIndependent)
                }
                .padding(.horizontal, 2)

                LWArtworkView(artworkID: track.artworkID, size: 96, cornerRadius: 16)
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: track.artworkID)

                VStack(spacing: 1) {
                    Text(track.title)
                        .font(.system(.headline, design: .rounded).weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.75)
                    Text(track.artist)
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                        .lineLimit(1)
                }
                .padding(.horizontal, 4)

                progressBar(track: track)
                transport
                secondaryControls

                // During local playback the crown already drives system volume;
                // the companion volume control only makes sense for iPhone audio.
                if app.capabilities.supportsCrownVolume && !app.playback.isIndependent {
                    volumeControl
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 4)
        } else {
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
    }

    private func progressBar(track: LCWTrackSnapshot) -> some View {
        let duration = max(app.playback.duration, track.duration, 1)
        let position = isScrubbing ? scrubValue : min(app.playback.position, duration)
        return VStack(spacing: 2) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18))
                    Capsule()
                        .fill(LWPalette.accent)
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
            .foregroundStyle(LWPalette.secondaryText)
        }
    }

    private var transport: some View {
        HStack(spacing: 18) {
            Button {
                LWHaptics.tap()
                app.playback.previous()
            } label: {
                Image(systemName: "backward.fill").font(.system(size: 17))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous song")

            Button {
                LWHaptics.tap()
                app.playback.toggle()
            } label: {
                ZStack {
                    Circle().fill(Color.white.opacity(0.16)).frame(width: 46, height: 46)
                    Image(systemName: app.playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(app.playback.isPlaying ? "Pause" : "Play")

            Button {
                LWHaptics.tap()
                app.playback.next()
            } label: {
                Image(systemName: "forward.fill").font(.system(size: 17))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next song")
        }
        .foregroundStyle(.white)
    }

    private var secondaryControls: some View {
        HStack(spacing: 15) {
            Button {
                LWHaptics.tap()
                app.playback.setShuffle(!(app.playback.snapshot?.shuffleEnabled ?? false))
            } label: {
                Image(systemName: "shuffle")
                    .foregroundStyle(isShuffling ? LWPalette.accent : LWPalette.secondaryText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Shuffle")
            .accessibilityValue(isShuffling ? "On" : "Off")

            Button {
                LWHaptics.tap()
                app.playback.setRepeat(nextRepeatMode)
            } label: {
                Image(systemName: repeatSymbol)
                    .foregroundStyle(isRepeating ? LWPalette.accent : LWPalette.secondaryText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Repeat")
            .accessibilityValue(repeatValueLabel)

            Button {
                LWHaptics.tap()
                app.playback.setLiked(!isLiked)
            } label: {
                Image(systemName: isLiked ? "heart.fill" : "heart")
                    .foregroundStyle(isLiked ? LWPalette.accent : LWPalette.secondaryText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isLiked ? "Remove from favourites" : "Add to favourites")

            NavigationLink {
                LWQueueView()
            } label: {
                Image(systemName: "list.bullet").foregroundStyle(LWPalette.secondaryText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Queue")

            NavigationLink {
                LWLyricsView()
            } label: {
                Image(systemName: "quote.bubble").foregroundStyle(LWPalette.secondaryText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Lyrics")
        }
        .font(.system(size: 14))
    }

    /// Digital Crown volume. The crown only changes the volume the iPhone
    /// reports; the system volume is never changed from here.
    private var volumeControl: some View {
        HStack(spacing: 5) {
            Image(systemName: crownValue <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 10))
                .foregroundStyle(LWPalette.secondaryText)
            Text("Crown")
                .font(.system(size: 9, design: .rounded))
                .foregroundStyle(LWPalette.secondaryText)
            Spacer(minLength: 0)
            Text("\(Int((crownValue * 100).rounded()))%")
                .font(.system(size: 9, design: .rounded).monospacedDigit())
                .foregroundStyle(LWPalette.secondaryText)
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
        tint = LWArtworkStore.shared.color(for: app.playback.snapshot?.track?.artworkID)
    }
}
