import OpenSocialKit
import OpenTuneCore
import SwiftUI

struct MacSocialMusicDropView: View {
    @EnvironmentObject private var socialCenter: MacSocialCenter
    @EnvironmentObject private var player: MacPlayer
    @EnvironmentObject private var library: MacLibrary

    @State private var selectedPeerForPlaylist: NearbyPeer?
    @State private var dropNote = ""

    private var musicDrop: MusicDropService { socialCenter.ecosystem.musicDropService }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacSpacing.lg) {
                MacSocialHeader(
                    title: "Music Drop",
                    subtitle: "Share songs, playlists, and session invites with nearby OpenTune listeners over local network."
                ) {
                    Button(musicDrop.isBrowsing ? "Stop Browsing" : "Start Browsing") {
                        if musicDrop.isBrowsing {
                            musicDrop.stopBrowsing()
                        } else {
                            musicDrop.startBrowsing()
                        }
                    }
                    .buttonStyle(MacGlassButtonStyle(prominent: !musicDrop.isBrowsing))
                }

                discoverabilityCard

                if !musicDrop.pendingIncomingTransfers.isEmpty {
                    incomingApprovalsSection
                }

                nearbyPeersSection

                if !musicDrop.activeOutgoingTransfers.isEmpty {
                    activeOutgoingSection
                }

                transferHistorySection
            }
            .padding(.horizontal, MacSpacing.lg)
            .padding(.top, MacSpacing.lg)
            .padding(.bottom, 100)
        }
        .sheet(item: $selectedPeerForPlaylist) { peer in
            sendPlaylistSheet(to: peer)
        }
    }

    // MARK: - Discoverability

    private var discoverabilityCard: some View {
        HStack(spacing: MacSpacing.md) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Discoverability")
                    .font(MacType.cardTitle)
                Text("Choose who can discover this Mac for Music Drop transfers. Drops are delivered through your OpenTune account, so they arrive even when the other listener is not nearby.")
                    .font(.caption)
                    .foregroundStyle(MacTheme.subtle)
            }
            Spacer()
            Picker("Discoverability", selection: Binding(
                get: { musicDrop.discoverability },
                set: { mode in
                    musicDrop.setDiscoverability(mode)
                    Task { await socialCenter.persistLocalPreferences() }
                }
            )) {
                Text("Off").tag(MusicDropDiscoverability.off)
                Text("Friends Only").tag(MusicDropDiscoverability.friendsOnly)
                Text("Everyone Nearby").tag(MusicDropDiscoverability.everyoneNearby)
            }
            .pickerStyle(.segmented)
            .frame(width: 340)
        }
        .padding(MacSpacing.md)
        .macGlassCard(cornerRadius: MacRadius.md)
    }

    // MARK: - Incoming Approvals

    private var incomingApprovalsSection: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            Text("Incoming Music Drop")
                .font(MacType.sectionHeading)

            ForEach(musicDrop.pendingIncomingTransfers) { transfer in
                HStack(spacing: MacSpacing.md) {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .font(.title2)
                        .foregroundStyle(MacTheme.accent)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(transfer.peer.displayName) wants to share")
                            .font(MacType.cardTitle)
                        Text(transferSummary(transfer))
                            .font(.subheadline)
                            .foregroundStyle(MacTheme.subtle)
                        if let note = transfer.payload.note, !note.isEmpty {
                            Text("\"\(note)\"")
                                .font(.caption)
                                .foregroundStyle(MacTheme.textAccent)
                        }
                    }

                    Spacer()

                    Button("Accept") {
                        Task {
                            do {
                                _ = try await musicDrop.acceptTransfer(transfer.id)
                            } catch {
                                socialCenter.presentError(error)
                            }
                        }
                    }
                    .buttonStyle(MacGlassButtonStyle(prominent: true))

                    Button("Decline", role: .destructive) {
                        Task { await musicDrop.declineTransfer(transfer.id) }
                    }
                    .buttonStyle(MacGlassButtonStyle())
                }
                .padding(MacSpacing.md)
                .macGlassCard(cornerRadius: MacRadius.md, tint: MacTheme.accent.opacity(0.14))
            }
        }
    }

    // MARK: - Nearby Peers

    private var nearbyPeersSection: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            HStack {
                Text("Nearby Devices (\(musicDrop.nearbyPeers.count))")
                    .font(MacType.sectionHeading)
                if musicDrop.isBrowsing {
                    ProgressView().controlSize(.small)
                }
                Spacer()
            }

            if musicDrop.nearbyPeers.isEmpty {
                ContentUnavailableView(
                    musicDrop.isBrowsing ? "Searching Nearby…" : "Browsing Paused",
                    systemImage: "dot.radiowaves.left.and.right",
                    description: Text(
                        musicDrop.isBrowsing
                            ? "Nearby OpenTune devices with Music Drop enabled will appear here."
                            : "Click Start Browsing to discover nearby OpenTune listeners."
                    )
                )
                .frame(maxWidth: .infinity, minHeight: 160)
                .macGlassCard(cornerRadius: MacRadius.md)
            } else {
                LazyVStack(spacing: MacSpacing.xs) {
                    ForEach(musicDrop.nearbyPeers) { peer in
                        HStack(spacing: MacSpacing.sm) {
                            MacSocialAvatarView(url: nil, name: peer.displayName, size: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(peer.displayName)
                                    .font(MacType.songTitle)
                                if let username = peer.username {
                                    Text("@\(username)")
                                        .font(.caption)
                                        .foregroundStyle(MacTheme.subtle)
                                }
                            }
                            Spacer()

                            if let current = player.current {
                                Button("Send Now Playing") {
                                    Task {
                                        do {
                                            _ = try await musicDrop.sendSong(current.asSocialTrackRef, to: peer)
                                            socialCenter.showStatusBanner("Sent \"\(current.title)\" to \(peer.displayName)")
                                        } catch {
                                            socialCenter.presentError(error)
                                        }
                                    }
                                }
                                .buttonStyle(MacGlassButtonStyle(prominent: true))
                            }

                            Button("Send Playlist…") {
                                dropNote = ""
                                selectedPeerForPlaylist = peer
                            }
                            .buttonStyle(MacGlassButtonStyle())
                        }
                        .padding(MacSpacing.sm)
                        .macGlassCard(cornerRadius: MacRadius.md)
                    }
                }
            }
        }
    }

    // MARK: - Outgoing & History

    private var activeOutgoingSection: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            Text("Sending")
                .font(MacType.sectionHeading)

            ForEach(musicDrop.activeOutgoingTransfers) { transfer in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("To \(transfer.peer.displayName)")
                            .font(MacType.songTitle)
                        Text("\(transferSummary(transfer)) · \(transfer.state.rawValue)")
                            .font(.caption)
                            .foregroundStyle(MacTheme.subtle)
                    }
                    Spacer()
                    Button("Cancel") {
                        Task { await musicDrop.cancelTransfer(transfer.id) }
                    }
                    .buttonStyle(MacGlassButtonStyle())
                }
                .padding(MacSpacing.sm)
                .macGlassCard(cornerRadius: MacRadius.sm)
            }
        }
    }

    private var transferHistorySection: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            Text("Transfer History")
                .font(MacType.sectionHeading)

            if musicDrop.transferHistory.isEmpty {
                Text("No Music Drop transfers yet.")
                    .font(.caption)
                    .foregroundStyle(MacTheme.subtle)
                    .padding(MacSpacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .macGlassCard(cornerRadius: MacRadius.md)
            } else {
                LazyVStack(spacing: MacSpacing.xs) {
                    ForEach(musicDrop.transferHistory) { transfer in
                        HStack {
                            Image(systemName: transfer.direction == .incoming ? "arrow.down.circle" : "arrow.up.circle")
                                .foregroundStyle(MacTheme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(transfer.direction == .incoming ? "From" : "To") \(transfer.peer.displayName)")
                                    .font(MacType.songTitle)
                                Text(transferSummary(transfer))
                                    .font(.caption)
                                    .foregroundStyle(MacTheme.subtle)
                            }
                            Spacer()
                            Text(transfer.state.rawValue.capitalized)
                                .font(.caption)
                                .foregroundStyle(transfer.state == .completed ? MacTheme.success : MacTheme.subtle)
                        }
                        .padding(MacSpacing.sm)
                        .macGlassCard(cornerRadius: MacRadius.sm)
                    }
                }
            }
        }
    }

    // MARK: - Sheet & Helpers

    private func sendPlaylistSheet(to peer: NearbyPeer) -> some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            HStack {
                Text("Send Playlist to \(peer.displayName)")
                    .font(MacType.sectionHeading)
                Spacer()
                Button("Close") { selectedPeerForPlaylist = nil }
            }

            TextField("Optional note…", text: $dropNote)
                .textFieldStyle(.roundedBorder)

            if library.playlists.isEmpty {
                ContentUnavailableView("No Local Playlists", systemImage: "music.note.list")
            } else {
                ScrollView {
                    VStack(spacing: MacSpacing.xs) {
                        ForEach(library.playlists) { playlist in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(playlist.name).font(MacType.songTitle)
                                    Text("\(playlist.songs.count) songs").font(.caption).foregroundStyle(MacTheme.subtle)
                                }
                                Spacer()
                                Button("Send") {
                                    Task {
                                        do {
                                            _ = try await musicDrop.sendPlaylist(
                                                title: playlist.name,
                                                tracks: playlist.songs.map(\.asSocialTrackRef),
                                                to: peer,
                                                note: dropNote.isEmpty ? nil : dropNote
                                            )
                                            socialCenter.showStatusBanner("Sent \"\(playlist.name)\" to \(peer.displayName)")
                                            selectedPeerForPlaylist = nil
                                        } catch {
                                            socialCenter.presentError(error)
                                        }
                                    }
                                }
                                .buttonStyle(MacGlassButtonStyle(prominent: true))
                            }
                            .padding(MacSpacing.sm)
                            .macGlassCard(cornerRadius: MacRadius.sm)
                        }
                    }
                }
            }
        }
        .padding(MacSpacing.lg)
        .frame(width: 420, height: 380)
    }

    private func transferSummary(_ transfer: MusicDropTransfer) -> String {
        switch transfer.payload.kind {
        case .track:
            if let track = transfer.payload.track {
                return "\(track.title) — \(track.artist)"
            }
            return "Track"
        case .playlist:
            return "\(transfer.payload.playlistTitle ?? "Playlist") (\(transfer.payload.tracks.count) tracks)"
        case .sessionInvite:
            return "Shared Playlist Invitation"
        }
    }
}
