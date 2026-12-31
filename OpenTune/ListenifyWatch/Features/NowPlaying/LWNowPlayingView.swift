import SwiftUI

/// Simple Now Playing screen. It always reads live playback state and never
/// restores a cached track or queue.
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
    @ObservedObject var playback: LWPlaybackManager
    @ObservedObject private var cache = LWArtworkCache.shared

    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0

    private var playbackArtworkID: String? {
        if let id = playback.snapshot?.track?.artworkID, !id.isEmpty { return id }
        if let trackID = playback.snapshot?.track?.id {
            return app.library.tracks.first(where: { $0.id == trackID })?.track.artworkID
        }
        return nil
    }

    var body: some View {
        Group {
            if let track = playback.snapshot?.track {
                VStack(spacing: 6) {
                    artwork
                    if playback.isIndependent {
                        watchPlayingBadge
                    }
                    VStack(spacing: 1) {
                        Text(track.title)
                            .font(.system(.footnote, design: .rounded).weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.75)
                        Text(track.artist)
                            .font(.system(.caption2, design: .rounded))
                            .foregroundStyle(LWPalette.secondaryText)
                            .lineLimit(1)
                    }
                    progressBar(track: track)
                    transport
                }
                .padding(.horizontal, 6)
            } else {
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
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Now Playing")
        .task {
            playback.beginTicking()
            requestPlaybackArtwork()
        }
        .onDisappear { playback.endTicking() }
        .onChange(of: playback.snapshot?.track?.artworkID) { _ in
            requestPlaybackArtwork()
        }
        .onChange(of: playback.snapshot?.track?.id) { _ in
            requestPlaybackArtwork()
        }
    }

    /// Clear status so the wearer can see the music is playing on this Apple
    /// Watch itself, not on the paired iPhone.
    private var watchPlayingBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: playback.isPlaying ? "applewatch.radiowaves.left.and.right" : "applewatch")
                .font(.system(size: 10, weight: .semibold))
            Text(playback.isPlaying ? "Playing on Apple Watch" : "Paused on Apple Watch")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(LWPalette.accent.opacity(playback.isPlaying ? 0.85 : 0.35), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("watch-now-playing-badge")
    }

    private var emptyMessage: String {
        if playback.playbackMode == .independent {
            return "Pick a downloaded song in the Library to play it on this Apple Watch."
        }
        return app.isReachable
            ? "Start a song on your iPhone, or pick one in the Library."
            : "Open Listenify on your iPhone to keep listening."
    }

    @ViewBuilder
    private var artwork: some View {
        if let artworkID = playbackArtworkID, !artworkID.isEmpty {
            let _ = cache.updateToken
            LWArtworkView(artworkID: artworkID, size: 84, cornerRadius: 14)
                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
        } else {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LWPalette.card)
                .frame(width: 84, height: 84)
                .overlay {
                    Image(systemName: "music.note")
                        .font(.system(size: 30))
                        .foregroundStyle(LWPalette.secondaryText)
                }
        }
    }

    private func progressBar(track: LCWTrackSnapshot) -> some View {
        let duration = max(playback.duration, track.duration, 1)
        let position = isScrubbing ? scrubValue : min(playback.position, duration)
        return VStack(spacing: 2) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.22))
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
                            playback.seek(to: scrubValue)
                            LWHaptics.scrubTick()
                        }
                )
            }
            .frame(height: 10)
            .accessibilityElement()
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(LWFormat.time(position)) of \(LWFormat.time(duration))")

            HStack {
                Text(LWFormat.time(position))
                Spacer()
                Text(LWFormat.signedTime(duration - position))
            }
            .font(.system(size: 9, design: .rounded).monospacedDigit())
            .foregroundStyle(LWPalette.secondaryText)
            .accessibilityHidden(true)
        }
    }

    private var transport: some View {
        HStack(spacing: 18) {
            Button {
                LWHaptics.tap()
                playback.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous song")

            Button {
                LWHaptics.tap()
                playback.toggle()
            } label: {
                ZStack {
                    Circle().fill(Color.white).frame(width: 38, height: 38)
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.black)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")

            Button {
                LWHaptics.tap()
                playback.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next song")
        }
    }

    private func requestPlaybackArtwork() {
        if let artworkID = playbackArtworkID, !artworkID.isEmpty {
            cache.request(artworkID, pixelSize: 200)
        }
    }
}
