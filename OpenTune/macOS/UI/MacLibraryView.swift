import OpenTuneCore
import SwiftUI

struct MacLibraryView: View {
    @EnvironmentObject private var library: MacLibrary
    @EnvironmentObject private var player: MacPlayer

    let selectedSection: MacLibrarySection
    var onSelectPlaylist: (LocalPlaylist) -> Void

    @State private var filterText = ""
    @State private var sortOrder: LibrarySortOrder = .defaultOrder
    @State private var showNewPlaylistSheet = false

    enum LibrarySortOrder: String, CaseIterable, Identifiable {
        case defaultOrder = "Default"
        case title = "Title"
        case artist = "Artist"

        var id: String { rawValue }
    }

    private let playlistColumns = [
        GridItem(.adaptive(minimum: 170, maximum: 210), spacing: MacSpacing.md)
    ]

    private var baseSongs: [Song] {
        switch selectedSection {
        case .songs: return library.allSongs
        case .liked: return library.liked
        case .downloads: return library.downloads.map(\.song)
        case .recentlyPlayed: return library.recent
        case .playlists: return []
        }
    }

    private var filteredSongs: [Song] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = q.isEmpty
            ? baseSongs
            : baseSongs.filter {
                $0.title.localizedCaseInsensitiveContains(q)
                    || $0.artist.localizedCaseInsensitiveContains(q)
                    || ($0.albumName?.localizedCaseInsensitiveContains(q) ?? false)
            }

        switch sortOrder {
        case .defaultOrder:
            return filtered
        case .title:
            return filtered.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .artist:
            return filtered.sorted { $0.artist.localizedCaseInsensitiveCompare($1.artist) == .orderedAscending }
        }
    }

    private var filteredPlaylists: [LocalPlaylist] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let list = q.isEmpty
            ? library.playlists
            : library.playlists.filter { $0.name.localizedCaseInsensitiveContains(q) }

        switch sortOrder {
        case .defaultOrder, .artist:
            return list
        case .title:
            return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacSpacing.lg) {
                headerBar
                filterBar

                if selectedSection == .playlists {
                    playlistsContent
                } else {
                    songsContent
                }
            }
            .padding(.horizontal, MacSpacing.lg)
            .padding(.top, MacSpacing.lg)
            .padding(.bottom, 100)
        }
        .navigationTitle(selectedSection.rawValue)
        .sheet(isPresented: $showNewPlaylistSheet) {
            MacNewPlaylistSheet { name, description in
                let created = library.createPlaylist(name: name, description: description)
                if let playlist = library.playlists.first(where: { $0.id == created }) {
                    onSelectPlaylist(playlist)
                }
            }
        }
    }

    // MARK: - Header & Filter

    private var headerBar: some View {
        HStack(alignment: .center, spacing: MacSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(selectedSection.rawValue)
                    .font(MacType.pageTitle)
                Text(subtitleText)
                    .font(MacType.artist)
                    .foregroundStyle(MacTheme.subtle)
            }

            Spacer()

            if selectedSection == .playlists {
                Button {
                    showNewPlaylistSheet = true
                } label: {
                    Label("New Playlist", systemImage: "plus")
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
            } else if !filteredSongs.isEmpty {
                GlassEffectContainer(spacing: MacSpacing.xs) {
                    HStack(spacing: MacSpacing.xs) {
                        Button {
                            player.playAll(filteredSongs)
                        } label: {
                            Label("Play All", systemImage: "play.fill")
                        }
                        .buttonStyle(MacGlassButtonStyle(prominent: true))

                        Button {
                            MacShuffleModePresenter.shared.activate(for: player, songs: filteredSongs)
                        } label: {
                            Label("Shuffle", systemImage: "shuffle")
                        }
                        .buttonStyle(MacGlassButtonStyle())
                    }
                }
            }
        }
    }

    private var subtitleText: String {
        if selectedSection == .playlists {
            let count = filteredPlaylists.count
            return "\(count) \(count == 1 ? "playlist" : "playlists")"
        }
        let count = filteredSongs.count
        return "\(count) \(count == 1 ? "song" : "songs")"
    }

    private var filterBar: some View {
        HStack(spacing: MacSpacing.sm) {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .foregroundStyle(MacTheme.subtle)
                TextField("Filter \(selectedSection.rawValue.lowercased())…", text: $filterText)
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
            .padding(.vertical, 7)
            .macGlassCard(cornerRadius: MacRadius.sm, interactive: true)
            .frame(maxWidth: 320)

            Spacer()

            Picker("Sort", selection: $sortOrder) {
                ForEach(LibrarySortOrder.allCases) { order in
                    Text(order.rawValue).tag(order)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 130)
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var playlistsContent: some View {
        if filteredPlaylists.isEmpty {
            ContentUnavailableView {
                Label("No Playlists", systemImage: "music.note.list")
            } description: {
                Text(filterText.isEmpty ? "Create a playlist to organize your favorite tracks." : "No playlists match \"\(filterText)\".")
            } actions: {
                if filterText.isEmpty {
                    Button("Create Playlist") {
                        showNewPlaylistSheet = true
                    }
                    .buttonStyle(MacGlassButtonStyle(prominent: true))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 280)
        } else {
            LazyVGrid(columns: playlistColumns, spacing: MacSpacing.md) {
                ForEach(filteredPlaylists) { playlist in
                    MacPlaylistGridCard(
                        playlist: playlist,
                        onOpen: { onSelectPlaylist(playlist) },
                        onPlay: {
                            if !playlist.songs.isEmpty {
                                player.playAll(playlist.songs)
                            }
                        }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var songsContent: some View {
        if filteredSongs.isEmpty {
            ContentUnavailableView(
                "No \(selectedSection.rawValue)",
                systemImage: selectedSection.systemImage,
                description: Text(filterText.isEmpty ? "Songs you add or play will appear here." : "No songs match \"\(filterText)\".")
            )
            .frame(maxWidth: .infinity, minHeight: 280)
        } else {
            LazyVStack(spacing: 2) {
                ForEach(Array(filteredSongs.enumerated()), id: \.offset) { idx, song in
                    MacSongRow(song: song, index: idx) {
                        player.playAll(filteredSongs, startingAt: idx)
                    }
                }
            }
            .padding(MacSpacing.xs)
            .macGlassCard(cornerRadius: MacRadius.md)
        }
    }
}

// MARK: - New Playlist Sheet

struct MacNewPlaylistSheet: View {
    @Environment(\.dismiss) private var dismiss

    var onCreate: (String, String?) -> Void

    @State private var name = ""
    @State private var description = ""

    var body: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            Text("New Playlist")
                .font(MacType.sectionHeading)

            VStack(alignment: .leading, spacing: MacSpacing.xs) {
                Text("Name")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(MacTheme.subtle)
                TextField("My Playlist", text: $name)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: MacSpacing.xs) {
                Text("Description (Optional)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(MacTheme.subtle)
                TextField("Add a description…", text: $description)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Create") {
                    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let trimmedDesc = description.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmedName.isEmpty else { return }
                    onCreate(trimmedName, trimmedDesc.isEmpty ? nil : trimmedDesc)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(MacGlassButtonStyle(prominent: true))
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(MacSpacing.lg)
        .frame(width: 380)
    }
}
