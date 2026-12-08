import OpenSocialKit
import OpenTuneCore
import SwiftUI

struct SocialMusicDropView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var socialCenter: SocialCenter

    @State private var selectedPeerForSend: NearbyPeer?
    @State private var errorMessage: String?
    @State private var statusMessage: String?

    private var musicDrop: MusicDropService { socialCenter.ecosystem.musicDropService }

    var body: some View {
        List {
            if let errorMessage {
                Section {
                    SocialErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            if let statusMessage {
                Section {
                    Label(statusMessage, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.textAccent)
                }
            }

            Section {
                Picker("Discoverability", selection: Binding(
                    get: { musicDrop.discoverability },
                    set: { musicDrop.setDiscoverability($0) }
                )) {
                    Text("Off").tag(MusicDropDiscoverability.off)
                    Text("Friends Only").tag(MusicDropDiscoverability.friendsOnly)
                    Text("Everyone").tag(MusicDropDiscoverability.everyoneNearby)
                }
                .pickerStyle(.segmented)

                Toggle("Scan for Nearby Listeners", isOn: Binding(
                    get: { musicDrop.isBrowsing },
                    set: { active in
                        if active { musicDrop.startBrowsing() }
                        else { musicDrop.stopBrowsing() }
                    }
                ))
            } header: {
                Text("Visibility & Discovery")
            } footer: {
                Text("Music Drop delivers song metadata, playlists, and session invites through Listenify's backend, so they arrive even when the other listener is not nearby. Nearby scanning only finds people around you. Incoming drops always require your explicit approval.")
            }

            Section("Nearby Listeners (\(musicDrop.nearbyPeers.count))") {
                if musicDrop.nearbyPeers.isEmpty {
                    ContentUnavailableView {
                        Label(musicDrop.isBrowsing ? "Looking for Nearby Listeners…" : "Not Scanning", systemImage: "dot.radiowaves.left.and.right")
                    } description: {
                        Text(musicDrop.isBrowsing
                             ? "Ask a friend nearby to open Music Drop and set Discoverability to Friends Only or Everyone. They can also sign their Listenify ID in and receive drops over the internet."
                             : "Turn on Scan for Nearby Listeners to discover devices around you.")
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(musicDrop.nearbyPeers) { peer in
                        HStack(spacing: AppSpacing.sm) {
                            SocialAvatarView(url: nil, initials: peer.displayName, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(peer.displayName).font(.body.weight(.medium))
                                if let username = peer.username {
                                    Text("@\(username)").font(.caption).foregroundStyle(AppTheme.subtle)
                                }
                            }
                            Spacer()
                            Button("Send…") {
                                selectedPeerForSend = peer
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }
            }

            if !musicDrop.activeOutgoingTransfers.isEmpty {
                Section("Sending") {
                    ForEach(musicDrop.activeOutgoingTransfers) { transfer in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("To \(transfer.peer.displayName)").font(.subheadline.weight(.medium))
                                Spacer()
                                Text(transfer.state.rawValue.capitalized)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            ProgressView(value: transfer.progress)
                        }
                    }
                }
            }

            if !musicDrop.transferHistory.isEmpty {
                Section("Recent Transfers") {
                    ForEach(musicDrop.transferHistory) { transfer in
                        HStack {
                            Image(systemName: transfer.direction == .incoming ? "arrow.down.circle" : "arrow.up.circle")
                                .foregroundStyle(AppTheme.textAccent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(transferSummary(transfer))
                                    .font(.subheadline.weight(.medium))
                                Text("\(transfer.peer.displayName) · \(transfer.state.rawValue.capitalized)")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Music Drop")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selectedPeerForSend) { peer in
            sendToPeerSheet(peer)
        }
        .sheet(item: Binding(
            get: { musicDrop.pendingIncomingTransfer },
            set: { _ in }
        )) { incoming in
            incomingApprovalSheet(incoming)
        }
    }

    private func sendToPeerSheet(_ peer: NearbyPeer) -> some View {
        NavigationStack {
            List {
                if let current = player.current {
                    Section("Now Playing") {
                        Button {
                            sendSong(current, to: peer)
                        } label: {
                            Label("Send \"\(current.title)\"", systemImage: "music.note")
                        }
                    }
                }

                if let active = socialCenter.activeSharedSession {
                    Section("Active Shared Playlist") {
                        Button {
                            sendSessionInvite(active, to: peer)
                        } label: {
                            Label("Invite to \"\(active.title)\"", systemImage: "waveform")
                        }
                    }
                }

                if !library.playlists.isEmpty {
                    Section("Local Playlists") {
                        ForEach(library.playlists) { playlist in
                            Button {
                                sendPlaylist(playlist, to: peer)
                            } label: {
                                Label("\(playlist.name) (\(playlist.songs.count) songs)", systemImage: "music.note.list")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Send to \(peer.displayName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { selectedPeerForSend = nil }
                }
            }
        }
    }

    private func incomingApprovalSheet(_ transfer: MusicDropTransfer) -> some View {
        NavigationStack {
            VStack(spacing: AppSpacing.lg) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 48))
                    .foregroundStyle(AppTheme.textAccent)

                VStack(spacing: AppSpacing.xs) {
                    Text("Incoming Music Drop")
                        .font(.title3.bold())
                    Text("From \(transfer.peer.displayName)")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                    Text(transferSummary(transfer))
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }

                HStack(spacing: AppSpacing.md) {
                    Button("Decline", role: .destructive) {
                        Task { await musicDrop.declineTransfer(transfer.id) }
                    }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)

                    Button("Accept") {
                        Task {
                            do {
                                _ = try await musicDrop.acceptTransfer(transfer.id)
                                statusMessage = "Accepted Music Drop from \(transfer.peer.displayName)."
                            } catch {
                                errorMessage = SocialErrorMessage.localized(error)
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(AppSpacing.lg)
            .presentationDetents([.medium])
        }
    }

    private func sendSong(_ song: Song, to peer: NearbyPeer) {
        selectedPeerForSend = nil
        Task {
            do {
                _ = try await musicDrop.sendSong(song.toSocialTrackRef(), to: peer)
                statusMessage = "Sent \"\(song.title)\" to \(peer.displayName)."
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func sendPlaylist(_ playlist: LocalPlaylist, to peer: NearbyPeer) {
        selectedPeerForSend = nil
        Task {
            do {
                _ = try await musicDrop.sendPlaylist(
                    title: playlist.name,
                    tracks: playlist.songs.map { $0.toSocialTrackRef() },
                    to: peer
                )
                statusMessage = "Sent \"\(playlist.name)\" to \(peer.displayName)."
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func sendSessionInvite(_ session: SharedPlaylistSession, to peer: NearbyPeer) {
        selectedPeerForSend = nil
        let invite = SocialInvitation(
            kind: .listeningSession,
            targetId: session.id,
            targetTitle: session.title,
            inviterUserId: socialCenter.currentUser?.uid ?? ""
        )
        Task {
            do {
                _ = try await musicDrop.sendInvitation(invite, joinCode: session.joinCode, to: peer)
                statusMessage = "Sent Shared Playlist invite to \(peer.displayName)."
            } catch {
                errorMessage = SocialErrorMessage.localized(error)
            }
        }
    }

    private func transferSummary(_ transfer: MusicDropTransfer) -> String {
        switch transfer.payload.kind {
        case .track:
            if let t = transfer.payload.track { return "\(t.title) — \(t.artist)" }
            return "Track"
        case .playlist:
            return transfer.payload.playlistTitle ?? "Playlist (\(transfer.payload.tracks.count) tracks)"
        case .sessionInvite:
            return "Shared Playlist Invite"
        }
    }
}
