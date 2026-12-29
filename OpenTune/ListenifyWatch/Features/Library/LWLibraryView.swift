import SwiftUI

/// Everything the Library tab can push. Registered once, at the app root.
enum LWLibraryDestination: Hashable {
    case playlists
    case albums
    case artists
    case songs
    case favourites
    case recent
    case playlist(id: String)
    case album(name: String, artist: String)
    case artist(name: String)
}

struct LWLibraryView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    private var libraryTint: Color {
        LWArtworkStore.shared.color(for: app.library.tracks.first?.track.artworkID)
    }

    var body: some View {
        LWAdaptiveScrollView(tint: libraryTint) {
            VStack(alignment: .leading, spacing: 7) {
                LWScreenTitle(title: "Library", tint: libraryTint, alpha: 0.65)
                    .padding(.horizontal, 4)
                if app.library.tracks.isEmpty && !app.library.isLoading {
                    LWEmptyState(
                        symbol: "square.stack",
                        title: "No Music Yet",
                        message: app.isReachable
                            ? "Sync your library from Listenify on your iPhone."
                            : "Your iPhone is not reachable. Your synced music appears here."
                    )
                    .padding(.top, 12)
                } else {
                    VStack(spacing: 7) {
                        colorRow("Songs", symbol: "music.note", detail: "\(app.library.tracks.count)", destination: .songs, tint: libraryTint, artworkIDs: songArtworkIDs)
                        colorRow("Albums", symbol: "square.stack", detail: "\(albumCount)", destination: .albums, tint: albumTint, artworkIDs: albumArtworkIDs)
                        colorRow("Artists", symbol: "music.mic", detail: "\(artistCount)", destination: .artists, tint: Color(red: 0.84, green: 0.36, blue: 0.64), artworkIDs: artistArtworkIDs)
                        colorRow("Playlists", symbol: "list.bullet", detail: "\(app.library.playlists.count)", destination: .playlists, tint: playlistTint, artworkIDs: playlistArtworkIDs)
                        colorRow("Favourites", symbol: "heart.fill", detail: "\(favouriteCount)", destination: .favourites, tint: Color(red: 0.94, green: 0.28, blue: 0.42), artworkIDs: favouriteArtworkIDs)
                        colorRow("Recently Played", symbol: "clock.arrow.circlepath", detail: "", destination: .recent, tint: Color(red: 0.92, green: 0.58, blue: 0.22), artworkIDs: recentArtworkIDs)
                    }
                    .padding(.horizontal, 2)
                    .padding(.vertical, 4)
                }
            }
        }
        .background(LWGradientBackground(tint: libraryTint))
        .navigationTitle("")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 6) {
                    NavigationLink(value: LWPage.search) {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel("Search library")
                    Button {
                        LWHaptics.tap()
                        app.requestSync()
                    } label: {
                        Image(systemName: app.library.isLoading ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
                    }
                    .accessibilityLabel("Sync library")
                }
            }
        }
    }

    private var albumTint: Color {
        let album = app.library.tracks.first?.track.album
        let track = app.library.tracks.first { $0.track.album == album } ?? app.library.tracks.first
        return LWArtworkStore.shared.color(for: track?.track.artworkID)
    }

    private var playlistTint: Color {
        guard let playlist = app.library.playlists.first else { return Color(red: 0.52, green: 0.36, blue: 0.92) }
        let track = app.library.tracks.first { $0.playlists.contains(playlist.id) }
        return LWArtworkStore.shared.color(for: track?.track.artworkID ?? playlist.artworkID)
    }

    private var songArtworkIDs: [String?] {
        Array(app.library.tracks.prefix(4).map { $0.track.artworkID })
    }

    private var favouriteArtworkIDs: [String?] {
        Array(app.library.tracks.filter(\.favorite).prefix(4).map { $0.track.artworkID })
    }

    private var recentArtworkIDs: [String?] {
        let recent = app.library.recentlyPlayed
        let source = recent.isEmpty ? app.library.tracks : recent
        return Array(source.prefix(4).map { $0.track.artworkID })
    }

    private var albumArtworkIDs: [String?] {
        var seen = Set<String>()
        var result: [String?] = []
        for item in app.library.tracks {
            let key = "\(item.track.album)|\(item.track.artist)"
            if seen.insert(key).inserted {
                result.append(item.track.artworkID)
                if result.count == 4 { break }
            }
        }
        return result
    }

    private var artistArtworkIDs: [String?] {
        var seen = Set<String>()
        var result: [String?] = []
        for item in app.library.tracks {
            if seen.insert(item.track.artist).inserted {
                result.append(item.track.artworkID)
                if result.count == 4 { break }
            }
        }
        return result
    }

    private var playlistArtworkIDs: [String?] {
        var result: [String?] = []
        for playlist in app.library.playlists.prefix(4) {
            if let first = app.library.tracks.first(where: { $0.playlists.contains(playlist.id) }) {
                result.append(first.track.artworkID)
            } else {
                result.append(playlist.artworkID)
            }
        }
        return result
    }

    private func colorRow(_ title: String, symbol: String, detail: String, destination: LWLibraryDestination, tint: Color, artworkIDs: [String?]) -> some View {
        NavigationLink(value: destination) {
            LWColorCard(tint: tint, cornerRadius: 16) {
                HStack(spacing: 9) {
                    LWArtworkMosaic(artworkIDs: artworkIDs, size: 30, cornerRadius: 8, fallbackSymbol: symbol)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(.white.opacity(0.28), lineWidth: 0.7)
                        )
                    Text(title)
                        .font(.system(.footnote, design: .rounded).weight(.bold))
                        .foregroundStyle(.white)
                    Spacer(minLength: 0)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.system(.caption, design: .rounded).weight(.semibold))
                            .foregroundStyle(.white.opacity(0.80))
                    }
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(detail.isEmpty ? title : "\(title), \(detail)")
    }

    private var albumCount: Int {
        Set(app.library.tracks.map { "\($0.track.album)|\($0.track.artist)" }).count
    }

    private var artistCount: Int {
        Set(app.library.tracks.map(\.track.artist)).count
    }

    private var favouriteCount: Int {
        app.library.tracks.filter(\.favorite).count
    }
}

// MARK: - Collections

struct LWPlaylistsView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @State private var showCreate = false

    private func playlistArtworkIDs(for playlist: LCWPlaylistSummary) -> [String?] {
        let tracks = app.library.tracks.filter { $0.playlists.contains(playlist.id) }.prefix(4)
        if tracks.isEmpty { return [playlist.artworkID] }
        return tracks.map { $0.track.artworkID }
    }

    var body: some View {
        List {
            Section {
                LWScreenTitle(title: "Playlists", tint: LWPalette.neutralArtwork, alpha: 0.55, compact: true)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                Button {
                    LWHaptics.tap()
                    showCreate = true
                } label: {
                    Label("New Playlist", systemImage: "plus.circle.fill")
                        .font(.system(.footnote, design: .rounded).weight(.semibold))
                }
                .listRowBackground(Color.clear)
                .accessibilityLabel("Create playlist")
            }
            if app.library.playlists.isEmpty {
                LWEmptyState(
                    symbol: "list.bullet.rectangle",
                    title: "No Playlists",
                    message: "Create one here on your watch, or sync playlists from your iPhone."
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(app.library.playlists) { playlist in
                    NavigationLink(value: LWLibraryDestination.playlist(id: playlist.id)) {
                        HStack(spacing: 8) {
                            LWArtworkMosaic(
                                artworkIDs: playlistArtworkIDs(for: playlist),
                                size: 32,
                                cornerRadius: 7,
                                fallbackSymbol: "list.bullet"
                            )
                            VStack(alignment: .leading, spacing: 0) {
                                Text(playlist.name)
                                    .font(.system(.footnote, design: .rounded).weight(.medium))
                                    .lineLimit(1)
                                Text("\(playlist.trackCount) songs")
                                    .font(.system(.caption2, design: .rounded))
                                    .foregroundStyle(LWPalette.secondaryText)
                            }
                        }
                    }
                    .accessibilityLabel("\(playlist.name), \(playlist.trackCount) songs")
                }
            }
        }
        .listStyle(.carousel)
        .navigationTitle("")
        .sheet(isPresented: $showCreate) {
            NavigationStack {
                LWPlaylistEditorView(playlistID: nil)
            }
        }
    }
}

struct LWPlaylistDetailView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    let id: String
    @State private var showEditor = false
    @State private var confirmDelete = false

    var body: some View {
        let playlist = app.library.playlists.first { $0.id == id }
        let tracks = app.library.tracks.filter { $0.playlists.contains(id) }
        let songIDs = tracks.map { $0.track.id }
        List {
            Section {
                HStack(spacing: 8) {
                    LWArtworkMosaic(
                        artworkIDs: tracks.isEmpty ? [playlist?.artworkID] : tracks.prefix(4).map { $0.track.artworkID },
                        size: 44,
                        cornerRadius: 10,
                        fallbackSymbol: "list.bullet"
                    )
                    VStack(alignment: .leading, spacing: 1) {
                        Text(playlist?.name ?? "Playlist")
                            .font(.system(.footnote, design: .rounded).weight(.semibold))
                            .lineLimit(2)
                        Text("\(tracks.count) songs")
                            .font(.system(.caption2, design: .rounded))
                            .foregroundStyle(LWPalette.secondaryText)
                    }
                    Spacer(minLength: 0)
                }
                .listRowBackground(Color.clear)

                LWPrimaryButton(title: "Play Playlist", systemImage: "play.fill", isDisabled: tracks.isEmpty) {
                    app.playPlaylist(id: id, songIDs: songIDs)
                }
                .listRowBackground(Color.clear)
            }
            Section {
                if tracks.isEmpty {
                    Text("No songs in this playlist yet. Add songs from your library.")
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                } else {
                    ForEach(tracks) { item in
                        LWTrackRow(track: item.track, queueSongIDs: songIDs)
                    }
                }
            }
            Section {
                Button {
                    LWHaptics.tap()
                    showEditor = true
                } label: {
                    Label("Edit Playlist", systemImage: "slider.horizontal.3")
                        .font(.system(.footnote, design: .rounded))
                }
                .listRowBackground(Color.clear)

                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("Delete Playlist", systemImage: "trash")
                        .font(.system(.footnote, design: .rounded))
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.carousel)
        .navigationTitle(playlist?.name ?? "Playlist")
        .sheet(isPresented: $showEditor) {
            NavigationStack {
                LWPlaylistEditorView(playlistID: id)
            }
        }
        .confirmationDialog("Delete this playlist?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Playlist", role: .destructive) {
                app.deletePlaylist(id: id)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The songs stay in your library.")
        }
    }
}

/// Creates a playlist or edits an existing one right on the Apple Watch.
/// Works offline; changes queue for the iPhone when paired.
struct LWPlaylistEditorView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @Environment(\.dismiss) private var dismiss
    let playlistID: String?

    @State private var name = ""
    @State private var selected = Set<String>()
    @State private var loaded = false

    var body: some View {
        List {
            Section {
                TextField("Playlist name", text: $name)
                    .accessibilityLabel("Playlist name")
            }
            Section(songsHeader) {
                if app.library.tracks.isEmpty {
                    Text("No songs in your library yet.")
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                } else {
                    ForEach(app.library.tracks) { item in
                        Button {
                            LWHaptics.tap()
                            if selected.contains(item.id) {
                                selected.remove(item.id)
                            } else {
                                selected.insert(item.id)
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(item.id) ? LWPalette.accent : LWPalette.secondaryText)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(item.track.title)
                                        .font(.system(.footnote, design: .rounded).weight(.medium))
                                        .lineLimit(1)
                                    Text(item.track.artist)
                                        .font(.system(.caption2, design: .rounded))
                                        .foregroundStyle(LWPalette.secondaryText)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(item.track.title), \(selected.contains(item.id) ? "selected" : "not selected")")
                    }
                }
            }
            Section {
                Button {
                    LWHaptics.success()
                    save()
                    dismiss()
                } label: {
                    Text(playlistID == nil ? "Create Playlist" : "Save Playlist")
                        .font(.system(.footnote, design: .rounded).weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
                .disabled(trimmedName.isEmpty)
                .accessibilityLabel(playlistID == nil ? "Create playlist" : "Save playlist")
            }
        }
        .listStyle(.carousel)
        .navigationTitle(playlistID == nil ? "New Playlist" : "Edit Playlist")
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let playlistID {
                name = app.library.playlists.first(where: { $0.id == playlistID })?.name ?? ""
                selected = Set(app.library.tracks.filter { $0.playlists.contains(playlistID) }.map(\.id))
            }
        }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var songsHeader: String {
        "Songs · \(selected.count) selected"
    }

    private func save() {
        let orderedIDs = app.library.tracks.map(\.id).filter { selected.contains($0) }
        if let playlistID {
            let oldName = app.library.playlists.first(where: { $0.id == playlistID })?.name
            if oldName != trimmedName {
                app.renamePlaylist(id: playlistID, name: trimmedName)
            }
            let oldIDs = Set(app.library.tracks.filter { $0.playlists.contains(playlistID) }.map(\.id))
            for id in oldIDs.subtracting(orderedIDs) {
                app.removeSong(songID: id, fromPlaylist: playlistID)
            }
            for id in orderedIDs where !oldIDs.contains(id) {
                app.addSong(songID: id, toPlaylist: playlistID)
            }
        } else {
            app.createPlaylist(name: trimmedName, songIDs: orderedIDs)
        }
    }
}

struct LWAlbumsView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    var body: some View {
        let groups = albumGroups
        List {
            if groups.isEmpty {
                LWEmptyState(symbol: "square.stack", title: "No Albums", message: "Synced albums appear here.")
                    .listRowBackground(Color.clear)
            } else {
                ForEach(groups, id: \.key) { group in
                    NavigationLink(value: LWLibraryDestination.album(name: group.album, artist: group.artist)) {
                        HStack(spacing: 8) {
                            LWArtworkView(artworkID: group.artworkID, size: 32, cornerRadius: 6)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(group.album)
                                    .font(.system(.footnote, design: .rounded).weight(.medium))
                                    .lineLimit(1)
                                Text(group.artist)
                                    .font(.system(.caption2, design: .rounded))
                                    .foregroundStyle(LWPalette.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .accessibilityLabel("\(group.album), \(group.artist)")
                }
            }
        }
        .listStyle(.carousel)
        .navigationTitle("Albums")
    }

    private var albumGroups: [LWAlbumGroup] {
        var seen: [String: LWAlbumGroup] = [:]
        for item in app.library.tracks {
            let key = "\(item.track.album)|\(item.track.artist)"
            if seen[key] == nil {
                seen[key] = LWAlbumGroup(
                    key: key,
                    album: item.track.album,
                    artist: item.track.artist,
                    artworkID: item.track.artworkID,
                    count: 1
                )
            } else {
                seen[key]?.count += 1
            }
        }
        return seen.values.sorted { ($0.album.lowercased()) < ($1.album.lowercased()) }
    }
}

struct LWAlbumGroup: Identifiable, Equatable {
    var key: String
    var album: String
    var artist: String
    var artworkID: String?
    var count: Int
    var id: String { key }
}

struct LWAlbumDetailView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    let album: String
    let artist: String

    private var tracks: [LCWLibraryTrack] {
        app.library.tracks.filter { $0.track.album == album && $0.track.artist == artist }
    }

    private var songIDs: [String] { tracks.map { $0.track.id } }

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    LWArtworkView(artworkID: tracks.first?.track.artworkID, size: 46, cornerRadius: 9)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(album)
                            .font(.system(.footnote, design: .rounded).weight(.semibold))
                            .lineLimit(2)
                        Text(artist)
                            .font(.system(.caption2, design: .rounded))
                            .foregroundStyle(LWPalette.secondaryText)
                    }
                    Spacer(minLength: 0)
                }
                .listRowBackground(Color.clear)

                if !tracks.isEmpty {
                    LWPrimaryButton(title: "Play Album", systemImage: "play.fill") {
                        app.playCollection(songIDs: songIDs)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            Section {
                if tracks.isEmpty {
                    Text("This album is not synced to this watch.")
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                } else {
                    ForEach(tracks) { item in
                        LWTrackRow(track: item.track, queueSongIDs: songIDs)
                    }
                }
            } footer: {
                Text("Downloaded songs play on this Apple Watch; others play on your iPhone.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }
        }
        .listStyle(.carousel)
        .navigationTitle(album)
    }
}

struct LWArtistsView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    private var artists: [String] {
        Set(app.library.tracks.map(\.track.artist))
            .filter { !$0.isEmpty }
            .sorted { $0.lowercased() < $1.lowercased() }
    }

    var body: some View {
        List {
            if artists.isEmpty {
                LWEmptyState(symbol: "music.mic", title: "No Artists", message: "Synced artists appear here.")
                    .listRowBackground(Color.clear)
            } else {
                ForEach(artists, id: \.self) { artist in
                    NavigationLink(value: LWLibraryDestination.artist(name: artist)) {
                        Text(artist)
                            .font(.system(.footnote, design: .rounded).weight(.medium))
                    }
                    .accessibilityLabel(artist)
                }
            }
        }
        .listStyle(.carousel)
        .navigationTitle("Artists")
    }
}

struct LWArtistDetailView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    let artist: String

    private var tracks: [LCWLibraryTrack] {
        app.library.tracks.filter { $0.track.artist == artist }
    }

    private var songIDs: [String] { tracks.map { $0.track.id } }

    var body: some View {
        List {
            Section {
                Text(artist)
                    .font(.system(.headline, design: .rounded).weight(.semibold))
                    .listRowBackground(Color.clear)
                if !tracks.isEmpty {
                    LWPrimaryButton(title: "Play Artist", systemImage: "play.fill") {
                        app.playCollection(songIDs: songIDs)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            Section {
                ForEach(tracks) { item in
                    LWTrackRow(track: item.track, queueSongIDs: songIDs)
                }
            }
        }
        .listStyle(.carousel)
        .navigationTitle(artist)
    }
}

struct LWSongsView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    var body: some View {
        List {
            ForEach(app.library.tracks) { item in
                LWTrackRow(track: item.track)
            }
        }
        .listStyle(.carousel)
        .navigationTitle("Songs")
    }
}

struct LWFavoriteSongsView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    private var favourites: [LCWLibraryTrack] {
        app.library.tracks.filter(\.favorite)
    }

    var body: some View {
        Group {
            if favourites.isEmpty {
                LWEmptyState(symbol: "heart", title: "No Favourites", message: "Songs you like on any Listenify device appear here.")
            } else {
                List {
                    ForEach(favourites) { item in
                        LWTrackRow(track: item.track)
                    }
                }
                .listStyle(.carousel)
            }
        }
        .navigationTitle("Favourites")
    }
}

struct LWRecentlyPlayedView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    private var recent: [LCWLibraryTrack] {
        app.library.tracks
            .filter { $0.lastPlayedAt != nil }
            .sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
    }

    var body: some View {
        Group {
            if recent.isEmpty {
                LWEmptyState(symbol: "clock", title: "Nothing Played Yet", message: "Songs you play appear here.")
            } else {
                List {
                    ForEach(recent) { item in
                        LWTrackRow(track: item.track)
                    }
                }
                .listStyle(.carousel)
            }
        }
        .navigationTitle("Recently Played")
    }
}
