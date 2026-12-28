import SwiftUI

struct LWHomeView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if !app.isReachable {
                    LWRemoteStateBanner(isReachable: false, isIndependent: app.playback.isIndependent)
                }

                continueListening
                quickPicks
                recentlyPlayed
                favouritePlaylists
                djAndRadio
                downloadsShortcut
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 12)
        }
        .background(LWPalette.background)
        .navigationTitle("Listenify")
        .task { await refreshIfNeeded() }
    }

    // MARK: Sections

    @ViewBuilder
    private var continueListening: some View {
        if let track = app.playback.snapshot?.track {
            VStack(alignment: .leading, spacing: 6) {
                LWSectionHeader(title: "Continue Listening")
                Button {
                    LWHaptics.tap()
                    app.playback.toggle()
                } label: {
                    HStack(spacing: 9) {
                        LWArtworkView(artworkID: track.artworkID, size: 52, cornerRadius: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.system(.footnote, design: .rounded).weight(.semibold))
                                .lineLimit(2)
                            Text(track.artist)
                                .font(.system(.caption2, design: .rounded))
                                .foregroundStyle(LWPalette.secondaryText)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: app.playback.isPlaying ? "pause.fill" : "play.fill")
                            .font(.body)
                            .foregroundStyle(LWPalette.accent)
                    }
                    .padding(8)
                    .background(LWPalette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(track.title), \(track.artist)")
                .accessibilityHint(app.playback.isPlaying ? "Pauses playback" : "Resumes playback")
            }
        }
    }

    @ViewBuilder
    private var quickPicks: some View {
        let picks = quickPickTracks
        if !picks.isEmpty {
            LWSectionHeader(title: "Quick Picks")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(picks) { item in
                    LWQuickPickTile(track: item.track)
                }
            }
        }
    }

    @ViewBuilder
    private var recentlyPlayed: some View {
        let items = recentTracks
        if !items.isEmpty {
            LWSectionHeader(title: "Recently Played")
            ForEach(items) { item in
                LWTrackRow(track: item.track)
            }
        }
    }

    @ViewBuilder
    private var favouritePlaylists: some View {
        if !app.library.playlists.isEmpty {
            LWSectionHeader(title: "Your Playlists")
            ForEach(app.library.playlists.prefix(5)) { playlist in
                Button {
                    LWHaptics.tap()
                    app.send(command: .playPlaylist(id: playlist.id))
                } label: {
                    HStack(spacing: 8) {
                        LWArtworkView(artworkID: playlist.artworkID, size: 30, cornerRadius: 6)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(playlist.name)
                                .font(.system(.footnote, design: .rounded).weight(.medium))
                                .lineLimit(1)
                            Text("\(playlist.trackCount) songs")
                                .font(.system(.caption2, design: .rounded))
                                .foregroundStyle(LWPalette.secondaryText)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "play.fill")
                            .font(.caption2)
                            .foregroundStyle(LWPalette.secondaryText)
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(playlist.name), \(playlist.trackCount) songs")
                .accessibilityHint("Plays this playlist")
            }
        }
    }

    @ViewBuilder
    private var djAndRadio: some View {
        LWSectionHeader(title: "Listen Your Way")
        HStack(spacing: 6) {
            LWModeTile(
                title: "AX DJ",
                symbol: "waveform.path.ecg",
                isOn: app.playback.snapshot?.djEnabled == true,
                detail: app.playback.snapshot?.djEnabled == true ? "On" : "Off"
            )
            LWModeTile(
                title: "Radio",
                symbol: "dot.radiowaves.left.and.right",
                isOn: false,
                detail: app.capabilities.supportsRadio ? "Ready" : "On iPhone"
            )
        }
    }

    @ViewBuilder
    private var downloadsShortcut: some View {
        let report = app.sync.storageReport()
        LWSectionHeader(title: "Offline Music")
        HStack(spacing: 8) {
            LWProgressRing(progress: app.sync.progress, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.sync.phase == .idle ? "Ready to sync" : phaseTitle)
                    .font(.system(.footnote, design: .rounded).weight(.medium))
                Text("\(LWFormat.bytes(report.audioBytes)) on this watch")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(LWPalette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: Data

    private var quickPickTracks: [LCWLibraryTrack] {
        let played = app.library.tracks
            .filter { $0.playCount > 0 }
            .sorted { $0.playCount > $1.playCount }
        if played.count >= 4 { return Array(played.prefix(6)) }
        let fallback = app.library.tracks
            .filter { $0.addedAt != nil }
            .sorted { ($0.addedAt ?? .distantPast) > ($1.addedAt ?? .distantPast) }
        return Array((played + fallback).prefix(6))
    }

    private var recentTracks: [LCWLibraryTrack] {
        app.library.tracks
            .filter { $0.lastPlayedAt != nil }
            .sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
            .prefix(5)
            .map { $0 }
    }

    private var phaseTitle: String {
        switch app.sync.phase {
        case .preparing: return "Preparing"
        case .transferring: return "Syncing"
        case .verifying: return "Verifying"
        case .finished: return "Up to date"
        case .paused: return "Paused"
        case .failed: return "Sync failed"
        case .idle: return "Ready to sync"
        }
    }

    private func refreshIfNeeded() async {
        if app.library.lastUpdated == nil, !app.library.isLoading {
            app.requestSync()
        }
    }
}

// MARK: - Tiles

/// A Quick Pick tile coloured by its own album artwork.
private struct LWQuickPickTile: View {
    @EnvironmentObject private var app: LWAppCoordinator
    let track: LCWTrackSnapshot

    @State private var tint: Color = LWPalette.neutralArtwork

    var body: some View {
        Button {
            LWHaptics.tap()
            app.send(command: .playSong(id: track.id))
        } label: {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(
                    colors: [tint, tint.opacity(0.55)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                HStack(alignment: .bottom, spacing: 4) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title)
                            .font(.system(.caption, design: .rounded).weight(.semibold))
                            .lineLimit(2)
                            .foregroundStyle(.white)
                        Text(track.artist)
                            .font(.system(size: 9, design: .rounded))
                            .lineLimit(1)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    Spacer(minLength: 0)
                }
                .padding(6)
            }
            .frame(height: 62)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task(id: track.artworkID) {
            tint = LWArtworkStore.shared.color(for: track.artworkID)
        }
        .accessibilityLabel("\(track.title), \(track.artist)")
        .accessibilityHint("Plays this song")
    }
}

private struct LWModeTile: View {
    let title: String
    let symbol: String
    let isOn: Bool
    let detail: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.caption2)
                .foregroundStyle(isOn ? LWPalette.accent : LWPalette.secondaryText)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(.caption2, design: .rounded).weight(.semibold))
                Text(detail)
                    .font(.system(size: 9, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .padding(7)
        .frame(maxWidth: .infinity)
        .background(LWPalette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(detail)")
    }
}
