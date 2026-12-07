import OpenTuneCore
import SwiftUI

struct MacPlaylistDetailView: View {
    @EnvironmentObject private var library: MacLibrary
    @EnvironmentObject private var player: MacPlayer
    @EnvironmentObject private var socialCenter: MacSocialCenter

    let playlist: LocalPlaylist

    @State private var filterText = ""
    @State private var isSelecting = false
    @State private var selectedSongIds: Set<String> = []
    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var showDeleteConfirm = false
    @State private var shareMode: MacSocialShareMode?
    @State private var confirmRemovePlaylistDownloads = false

    private var currentPlaylist: LocalPlaylist {
        library.playlists.first(where: { $0.id == playlist.id }) ?? playlist
    }

    private var playlistDownloaded: Bool {
        !currentPlaylist.songs.isEmpty && currentPlaylist.songs.allSatisfy { library.isDownloaded($0) }
    }

    private var filteredSongs: [Song] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return currentPlaylist.songs }
        return currentPlaylist.songs.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.artist.localizedCaseInsensitiveContains(q)
        }
    }

    private var totalDurationText: String {
        let totalMs = currentPlaylist.songs.reduce(Int64(0)) { $0 + $1.durationMs }
        let totalSeconds = Int(totalMs / 1000)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        if hours > 0 {
            return "\(hours) hr \(minutes) min"
        }
        return "\(minutes) min"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacSpacing.lg) {
                playlistHeader

                if !currentPlaylist.songs.isEmpty {
                    toolbarRow
                }

                if isSelecting && !selectedSongIds.isEmpty {
                    batchActionBar
                }

                songsList
            }
            .padding(.horizontal, MacSpacing.lg)
            .padding(.top, MacSpacing.lg)
            .padding(.bottom, 100)
        }
        .navigationTitle(currentPlaylist.name)
        .alert("Rename Playlist", isPresented: $showRenameAlert) {
            TextField("Playlist Name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    library.renamePlaylist(currentPlaylist, to: trimmed)
                }
            }
        }
        .confirmationDialog(
            "Delete \"\(currentPlaylist.name)\"?",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete Playlist", role: .destructive) {
                library.deletePlaylist(currentPlaylist)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the playlist from your library. Your liked songs and downloads are kept.")
        }
        .sheet(item: $shareMode) { mode in
            MacSocialShareComposerSheet(item: .playlist(currentPlaylist), mode: mode)
        }
        .alert("Remove Downloaded Playlist?", isPresented: $confirmRemovePlaylistDownloads) {
            Button("Remove Downloads", role: .destructive) {
                library.removeDownloads(
                    forPlaylist: currentPlaylist.id,
                    excluding: player.current?.videoId
                )
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Downloaded songs from this playlist will be removed from this device. The playlist will remain in your library.")
        }
    }

    // MARK: - Header

    private var playlistHeader: some View {
        HStack(alignment: .bottom, spacing: MacSpacing.lg) {
            MacPlaylistCollageArtwork(covers: currentPlaylist.covers, size: 180, cornerRadius: MacRadius.lg)
                .shadow(color: Color.black.opacity(0.2), radius: 14, y: 6)

            VStack(alignment: .leading, spacing: MacSpacing.xs) {
                Text("PLAYLIST")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(MacTheme.textAccent)

                Text(currentPlaylist.name)
                    .font(MacType.pageTitle)
                    .lineLimit(2)

                if let description = currentPlaylist.description, !description.isEmpty {
                    Text(description)
                        .font(.subheadline)
                        .foregroundStyle(MacTheme.subtle)
                        .lineLimit(2)
                }

                Text("\(currentPlaylist.songs.count) \(currentPlaylist.songs.count == 1 ? "song" : "songs") • \(totalDurationText)")
                    .font(MacType.metadata)
                    .foregroundStyle(MacTheme.subtle)
                    .padding(.top, 2)

                GlassEffectContainer(spacing: MacSpacing.xs) {
                    HStack(spacing: MacSpacing.xs) {
                        Button {
                            player.playAll(currentPlaylist.songs)
                        } label: {
                            Label("Play", systemImage: "play.fill")
                        }
                        .buttonStyle(MacGlassButtonStyle(prominent: true))
                        .disabled(currentPlaylist.songs.isEmpty)

                        Button {
                            MacShuffleModePresenter.shared.activate(for: player, songs: currentPlaylist.songs)
                        } label: {
                            Label("Shuffle", systemImage: "shuffle")
                        }
                        .buttonStyle(MacGlassButtonStyle())
                        .disabled(currentPlaylist.songs.isEmpty)

                        Button {
                            if playlistDownloaded {
                                confirmRemovePlaylistDownloads = true
                            } else {
                                library.downloadAll(currentPlaylist.songs)
                            }
                        } label: {
                            Label(
                                playlistDownloaded ? "Downloaded" : "Download",
                                systemImage: playlistDownloaded ? "checkmark.circle.fill" : "arrow.down.circle"
                            )
                        }
                        .buttonStyle(MacGlassButtonStyle())
                        .disabled(currentPlaylist.songs.isEmpty)

                        Menu {
                            Button {
                                Task {
                                    await socialCenter.quickShareLocalPlaylist(currentPlaylist)
                                }
                            } label: {
                                Label("Share Playlist", systemImage: "square.and.arrow.up")
                            }

                            Button {
                                Task {
                                    let refs = currentPlaylist.songs.map(\.asSocialTrackRef)
                                    await socialCenter.quickStartSharedPlaylist(
                                        title: currentPlaylist.name,
                                        initialTrack: refs.first,
                                        initialQueue: Array(refs.dropFirst().prefix(25))
                                    )
                                }
                            } label: {
                                Label("Start Shared Playlists", systemImage: "waveform.badge.plus")
                            }

                            Button {
                                Task {
                                    await socialCenter.quickConvertToCollaborative(currentPlaylist)
                                }
                            } label: {
                                Label("Make Collaborative", systemImage: "person.2.badge.plus")
                            }

                            Divider()

                            Button {
                                shareMode = .messages
                            } label: {
                                Label("Send in Messages…", systemImage: "bubble.left.and.bubble.right")
                            }

                            Button {
                                shareMode = .musicDrop
                            } label: {
                                Label("Music Drop…", systemImage: "dot.radiowaves.left.and.right")
                            }

                            Button {
                                Task {
                                    await socialCenter.quickCreateBlend(title: "\(currentPlaylist.name) Blend")
                                }
                            } label: {
                                Label("Create Blend", systemImage: "circle.lefthalf.filled.righthalf.striped.horizontal")
                            }
                        } label: {
                            Label("Social", systemImage: "person.2")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .padding(.horizontal, MacSpacing.sm)
                        .padding(.vertical, 6)
                        .macGlassCapsule(interactive: true)
                        .disabled(currentPlaylist.songs.isEmpty)

                        Menu {
                            Button("Rename Playlist") {
                                renameText = currentPlaylist.name
                                showRenameAlert = true
                            }
                            Divider()
                            Button("Delete Playlist", role: .destructive) {
                                showDeleteConfirm = true
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .frame(width: 28, height: 28)
                        }
                        .menuStyle(.borderlessButton)
                        .frame(width: 34)
                    }
                }
                .padding(.top, MacSpacing.xs)
            }

            Spacer()
        }
    }

    // MARK: - Filter & Batch Toggle

    private var toolbarRow: some View {
        HStack(spacing: MacSpacing.sm) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(MacTheme.subtle)
                TextField("Filter playlist…", text: $filterText)
                    .textFieldStyle(.plain)
                if !filterText.isEmpty {
                    Button {
                        filterText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(MacTheme.subtle)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, MacSpacing.sm)
            .padding(.vertical, 6)
            .macGlassCard(cornerRadius: MacRadius.sm, interactive: true)
            .frame(maxWidth: 280)

            Spacer()

            if isSelecting {
                Button(selectedSongIds.count == filteredSongs.count ? "Deselect All" : "Select All") {
                    if selectedSongIds.count == filteredSongs.count {
                        selectedSongIds.removeAll()
                    } else {
                        selectedSongIds = Set(filteredSongs.map(\.videoId))
                    }
                }
                .buttonStyle(.plain)
                .font(.subheadline)
                .foregroundStyle(MacTheme.textAccent)
            }

            Button(isSelecting ? "Done" : "Select") {
                isSelecting.toggle()
                if !isSelecting {
                    selectedSongIds.removeAll()
                }
            }
            .buttonStyle(MacGlassButtonStyle())
        }
    }

    private var batchActionBar: some View {
        let selectedSongs = currentPlaylist.songs.filter { selectedSongIds.contains($0.videoId) }
        return HStack(spacing: MacSpacing.sm) {
            Text("\(selectedSongs.count) selected")
                .font(.subheadline.weight(.semibold))

            Spacer()

            Button {
                for song in selectedSongs.reversed() {
                    player.playNext(song)
                }
            } label: {
                Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            .buttonStyle(MacGlassButtonStyle())

            Button {
                for song in selectedSongs {
                    player.enqueue(song)
                }
            } label: {
                Label("Add to Queue", systemImage: "text.badge.plus")
            }
            .buttonStyle(MacGlassButtonStyle())

            Button {
                library.downloadAll(selectedSongs)
            } label: {
                Label("Download", systemImage: "arrow.down.circle")
            }
            .buttonStyle(MacGlassButtonStyle())

            Button(role: .destructive) {
                library.remove(selectedSongIds, from: currentPlaylist)
                selectedSongIds.removeAll()
            } label: {
                Label("Remove", systemImage: "trash")
            }
            .buttonStyle(MacGlassButtonStyle())
        }
        .padding(MacSpacing.sm)
        .macGlassCard(cornerRadius: MacRadius.md, tint: MacTheme.accent.opacity(0.12))
    }

    // MARK: - Songs List

    @ViewBuilder
    private var songsList: some View {
        if currentPlaylist.songs.isEmpty {
            ContentUnavailableView(
                "Playlist is Empty",
                systemImage: "music.note.list",
                description: Text("Right-click any song and choose Add to Playlist to add tracks here.")
            )
            .frame(maxWidth: .infinity, minHeight: 240)
        } else if filteredSongs.isEmpty {
            ContentUnavailableView(
                "No Matching Songs",
                systemImage: "magnifyingglass",
                description: Text("No tracks match \"\(filterText)\".")
            )
            .frame(maxWidth: .infinity, minHeight: 200)
        } else {
            LazyVStack(spacing: 2) {
                ForEach(Array(filteredSongs.enumerated()), id: \.offset) { idx, song in
                    HStack(spacing: MacSpacing.xs) {
                        if isSelecting {
                            Button {
                                toggleSelection(song.videoId)
                            } label: {
                                Image(systemName: selectedSongIds.contains(song.videoId) ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(selectedSongIds.contains(song.videoId) ? MacTheme.accent : MacTheme.subtle)
                            }
                            .buttonStyle(.plain)
                            .padding(.leading, MacSpacing.xs)
                        }

                        MacSongRow(
                            song: song,
                            index: idx,
                            onPlay: {
                                if isSelecting {
                                    toggleSelection(song.videoId)
                                } else {
                                    player.playAll(filteredSongs, startingAt: idx)
                                }
                            },
                            trailingAccessory: AnyView(
                                Button {
                                    library.remove([song.videoId], from: currentPlaylist.id)
                                } label: {
                                    Image(systemName: "minus.circle")
                                        .font(.subheadline)
                                        .foregroundStyle(MacTheme.subtle)
                                }
                                .buttonStyle(.plain)
                                .help("Remove from Playlist")
                            )
                        )
                    }
                }
            }
            .padding(MacSpacing.xs)
            .macGlassCard(cornerRadius: MacRadius.md)
        }
    }

    private func toggleSelection(_ videoId: String) {
        if selectedSongIds.contains(videoId) {
            selectedSongIds.remove(videoId)
        } else {
            selectedSongIds.insert(videoId)
        }
    }
}
