import SwiftUI

/// Home is a stack of artwork-coloured cards over a wash that takes its colour
/// from the current track (or the first pick when nothing is playing).
struct LWHomeView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    /// Prefer an offline track from the synced library so the Home card and
    /// artwork wash always have real album artwork behind them.
    private var featuredTrack: LCWTrackSnapshot? {
        if let playing = app.playback.snapshot?.track {
            if let match = app.library.tracks.first(where: { $0.track.id == playing.id })?.track {
                return match
            }
            if let art = playing.artworkID, !art.isEmpty { return playing }
        }
        return app.library.tracks.first(where: { $0.track.isAvailableOffline })?.track
            ?? app.library.tracks.first?.track
    }

    private var featuredID: String? {
        featuredTrack?.artworkID
    }

    private var featuredTint: Color {
        LWArtworkStore.shared.color(for: featuredID)
    }

    var body: some View {
        LWAdaptiveScrollView(tint: featuredTint) {
            LazyVStack(alignment: .leading, spacing: 8) {
                LWScreenTitle(title: "Listenify", tint: featuredTint, alpha: 0.65)
                    .padding(.horizontal, 4)
                if !app.isReachable, app.isPaired {
                    LWRemoteStateBanner(isReachable: false, isIndependent: app.playback.isIndependent)
                        .padding(.horizontal, 4)
                }

                continueListening
                quickPicks
                recentlyPlayed
                favouritePlaylists
                djAndRadio
                downloadsShortcut
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 12)
        }
        .background(LWGradientBackground(tint: featuredTint))
        .navigationTitle("")
        .task { await refreshIfNeeded() }
    }

    // MARK: Sections

    @ViewBuilder
    private var continueListening: some View {
        if let track = featuredTrack {
            let tint = LWArtworkStore.shared.color(for: track.artworkID)
            VStack(alignment: .leading, spacing: 6) {
                LWSectionHeader(title: "Continue Listening")
                Button {
                    LWHaptics.tap()
                    app.playback.toggle()
                } label: {
                    LWColorCard(tint: tint, cornerRadius: 18) {
                        HStack(spacing: 8) {
                            LWArtworkView(artworkID: track.artworkID, size: 48, cornerRadius: 11)
                                .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(track.title)
                                    .font(.system(.footnote, design: .rounded).weight(.bold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.72)
                                    .foregroundStyle(.white)
                                Text(track.artist)
                                    .font(.system(.caption2, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.80))
                                    .lineLimit(1)
                            }
                            .layoutPriority(1)
                            Spacer(minLength: 0)
                            ZStack {
                                Circle().fill(.white.opacity(0.24))
                                    .frame(width: 30, height: 30)
                                Image(systemName: app.playback.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding(9)
                    }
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
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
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
                let tint = playlistTint(playlist)
                Button {
                    LWHaptics.tap()
                    let songIDs = app.library.tracks
                        .filter { $0.playlists.contains(playlist.id) }
                        .map { $0.track.id }
                    app.playPlaylist(id: playlist.id, songIDs: songIDs)
                } label: {
                    LWColorCard(tint: tint, cornerRadius: 15) {
                        HStack(spacing: 8) {
                            LWArtworkView(artworkID: playlist.artworkID ?? firstArtwork(in: playlist.id), size: 36, cornerRadius: 8)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(playlist.name)
                                    .font(.system(.footnote, design: .rounded).weight(.semibold))
                                    .lineLimit(1)
                                    .foregroundStyle(.white)
                                Text("\(playlist.trackCount) songs")
                                    .font(.system(.caption2, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.75))
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "play.fill")
                                .font(.caption2)
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                    }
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
                title: "DJ",
                symbol: "waveform.path.ecg",
                isOn: app.playback.snapshot?.djEnabled == true,
                detail: app.playback.snapshot?.djEnabled == true ? "On" : "Off",
                tint: featuredTint
            )
            LWModeTile(
                title: "Radio",
                symbol: "dot.radiowaves.left.and.right",
                isOn: false,
                detail: app.capabilities.supportsRadio ? "Ready" : "On iPhone",
                tint: Color(red: 0.92, green: 0.36, blue: 0.58)
            )
        }
    }

    @ViewBuilder
    private var downloadsShortcut: some View {
        let report = app.syncStorageReport
        LWSectionHeader(title: "Offline Music")
        LWColorCard(tint: app.library.tracks.isEmpty ? LWPalette.neutralArtwork : Color(red: 0.20, green: 0.62, blue: 0.58), cornerRadius: 15) {
            HStack(spacing: 8) {
                LWProgressRing(progress: app.progressFraction ?? (app.engine.syncState == .synchronized ? 1 : 0), size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.phaseTitle)
                        .font(.system(.footnote, design: .rounded).weight(.semibold))
                        .foregroundStyle(.white)
                    Text("\(LWFormat.bytes(report.audioBytes)) on this watch")
                        .font(.system(.caption2, design: .rounded))
                        .foregroundStyle(.white.opacity(0.75))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
        }
    }

    // MARK: Data

    private func firstArtwork(in playlistID: String) -> String? {
        app.library.tracks.first { $0.playlists.contains(playlistID) }?.track.artworkID
    }

    private func playlistTint(_ playlist: LCWPlaylistSummary) -> Color {
        LWArtworkStore.shared.color(for: playlist.artworkID ?? firstArtwork(in: playlist.id))
    }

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

    private func refreshIfNeeded() async {
        if app.library.lastUpdated == nil, !app.library.isLoading {
            app.requestSync()
        }
    }
}

// MARK: - Tiles

/// A Quick Pick card painted with its own album artwork colour.
private struct LWQuickPickTile: View {
    @EnvironmentObject private var app: LWAppCoordinator
    let track: LCWTrackSnapshot

    var body: some View {
        let tint = LWArtworkStore.shared.color(for: track.artworkID)
        Button {
            LWHaptics.tap()
            app.playSong(songID: track.id)
        } label: {
            LWColorCard(tint: tint, cornerRadius: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    LWArtworkView(artworkID: track.artworkID, size: 42, cornerRadius: 9)
                        .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
                    Spacer(minLength: 0)
                    Text(track.title)
                        .font(.system(.caption, design: .rounded).weight(.bold))
                        .lineLimit(2)
                        .foregroundStyle(.white)
                    Text(track.artist)
                        .font(.system(size: 9, design: .rounded))
                        .lineLimit(1)
                        .foregroundStyle(.white.opacity(0.78))
                }
                .padding(7)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 112)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(track.title), \(track.artist)")
        .accessibilityHint("Plays this song")
    }
}

private struct LWModeTile: View {
    let title: String
    let symbol: String
    let isOn: Bool
    let detail: String
    let tint: Color

    var body: some View {
        LWColorCard(tint: tint, cornerRadius: 12) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.9))
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.system(.caption2, design: .rounded).weight(.semibold))
                        .foregroundStyle(.white)
                    Text(detail)
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(.white.opacity(0.75))
                }
                Spacer(minLength: 0)
            }
            .padding(8)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(detail)")
    }
}
