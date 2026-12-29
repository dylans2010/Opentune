import SwiftUI

/// Simple Now Playing screen. It always reads live playback state and never
/// restores a cached track or queue.
struct LWNowPlayingView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @ObservedObject private var cache = LWArtworkCache.shared

    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0

    private var playbackArtworkID: String? {
        if let id = app.playback.snapshot?.track?.artworkID, !id.isEmpty { return id }
        if let trackID = app.playback.snapshot?.track?.id {
            return app.library.tracks.first(where: { $0.id == trackID })?.track.artworkID
        }
        return nil
    }

    var body: some View {
        Group {
            if let track = app.playback.snapshot?.track {
                VStack(spacing: 6) {
                    artwork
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
                        app.playback.refresh()
                    }
                }
                .padding(.horizontal, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Now Playing")
        .task {
            app.playback.beginTicking()
            requestPlaybackArtwork()
        }
        .onDisappear { app.playback.endTicking() }
        .onChange(of: app.playback.snapshot?.track?.artworkID) { _ in
            requestPlaybackArtwork()
        }
        .onChange(of: app.playback.snapshot?.track?.id) { _ in
            requestPlaybackArtwork()
        }
    }

    private var emptyMessage: String {
        if app.playback.playbackMode == .independent {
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
        let duration = max(app.playback.duration, track.duration, 1)
        let position = isScrubbing ? scrubValue : min(app.playback.position, duration)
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
                            app.playback.seek(to: scrubValue)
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
                app.playback.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous song")

            Button {
                LWHaptics.tap()
                app.playback.toggle()
            } label: {
                ZStack {
                    Circle().fill(Color.white).frame(width: 38, height: 38)
                    Image(systemName: app.playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .bold))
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
