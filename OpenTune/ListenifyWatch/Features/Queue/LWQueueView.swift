import SwiftUI

struct LWQueueView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    var body: some View {
        let snapshot = app.playback.queue
        List {
            Section {
                if let current = app.playback.snapshot?.track {
                    HStack(spacing: 8) {
                        LWArtworkView(artworkID: current.artworkID, size: 34, cornerRadius: 7)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Now Playing")
                                .font(.system(.caption2, design: .rounded))
                                .foregroundStyle(LWPalette.secondaryText)
                            Text(current.title)
                                .font(.system(.footnote, design: .rounded).weight(.semibold))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: app.playback.isPlaying ? "waveform" : "pause.fill")
                            .font(.caption2)
                            .foregroundStyle(LWPalette.accent)
                    }
                    .listRowBackground(Color.clear)
                } else {
                    Text("Nothing Playing")
                        .font(.system(.footnote, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                        .listRowBackground(Color.clear)
                }
            }

            if let snapshot, !snapshot.upcoming.isEmpty {
                Section {
                    ForEach(Array(snapshot.upcoming.enumerated()), id: \.element.id) { index, track in
                        Button {
                            LWHaptics.tap()
                            app.playSong(songID: track.id, queueIDs: app.playback.localQueueSongIDs)
                        } label: {
                            HStack(spacing: 8) {
                                Text("\(index + 1)")
                                    .font(.system(.caption2, design: .rounded).monospacedDigit())
                                    .foregroundStyle(LWPalette.secondaryText)
                                    .frame(width: 14, alignment: .trailing)
                                LWArtworkView(artworkID: track.artworkID, size: 28, cornerRadius: 6)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(track.title)
                                        .font(.system(.footnote, design: .rounded).weight(.medium))
                                        .lineLimit(1)
                                    Text(track.artist)
                                        .font(.system(.caption2, design: .rounded))
                                        .foregroundStyle(LWPalette.secondaryText)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                if snapshot.djSelections.contains(track.id) {
                                    Image(systemName: "waveform.path.ecg")
                                        .font(.caption2)
                                        .foregroundStyle(LWPalette.accent)
                                        .accessibilityLabel("Picked by the DJ")
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(track.title), \(track.artist)")
                        .accessibilityHint("Plays this song next")
                    }
                } header: {
                    Text("Up Next · \(snapshot.upcoming.count)")
                } footer: {
                    Text(app.playback.isIndependent
                        ? "This queue plays on this Apple Watch."
                        : "Move, reorder or clear songs in Listenify on your iPhone. Tapping a song here plays it.")
                        .font(.system(.caption2, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                }
            } else {
                LWEmptyState(
                    symbol: "list.bullet",
                    title: "Queue Is Empty",
                    message: "Upcoming songs from your iPhone appear here."
                )
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.carousel)
        .navigationTitle("Queue")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    app.refreshConnection()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Refresh queue")
            }
        }
    }
}
