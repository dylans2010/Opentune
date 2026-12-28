import SwiftUI

/// Everything the Library tab can push. Registered once, at the Library root.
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

    var body: some View {
        List {
            if app.library.tracks.isEmpty && !app.library.isLoading {
                LWEmptyState(
                    symbol: "square.stack",
                    title: "No Music Yet",
                    message: app.isReachable
                        ? "Sync your library from Listenify on your iPhone."
                        : "Your iPhone is not reachable. Your synced music appears here."
                )
                .listRowBackground(Color.clear)
            } else {
                Section {
                    row("Songs", symbol: "music.note", detail: "\(app.library.tracks.count)", destination: .songs)
                    row("Albums", symbol: "square.stack", detail: "\(albumCount)", destination: .albums)
                    row("Artists", symbol: "music.mic", detail: "\(artistCount)", destination: .artists)
                    row("Playlists", symbol: "list.bullet", detail: "\(app.library.playlists.count)", destination: .playlists)
                }
                Section {
                    row("Favourites", symbol: "heart.fill", detail: "\(favouriteCount)", destination: .favourites)
                    row("Recently Played", symbol: "clock.arrow.circlepath", detail: "", destination: .recent)
                }
            }
        }
        .listStyle(.carousel)
        .navigationTitle("Library")
        .navigationDestination(for: LWLibraryDestination.self) { destination in
            switch destination {
            case .playlists:
                LWPlaylistsView()
            case .albums:
                LWAlbumsView()
            case .artists:
                LWArtistsView()
            case .songs:
                LWSongsView()
            case .favourites:
                LWFavoriteSongsView()
            case .recent:
                LWRecentlyPlayedView()
            case .playlist(let id):
                LWPlaylistDetailView(id: id)
            case .album(let name, let artist):
                LWAlbumDetailView(album: name, artist: artist)
            case .artist(let name):
                LWArtistDetailView(artist: name)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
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

    private func row(_ title: String, symbol: String, detail: String, destination: LWLibraryDestination) -> some View {
        NavigationLink(value: destination) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 13))
                    .foregroundStyle(LWPalette.accent)
                    .frame(width: 20)
                Text(title)
                    .font(.system(.footnote, design: .rounded).weight(.medium))
                Spacer(minLength: 0)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.system(.caption2, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                }
            }
        }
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

    var body: some View {
        List {
            if app.library.playlists.isEmpty {
                LWEmptyState(
                    symbol: "list.bullet.rectangle",
                    title: "No Playlists",
                    message: "Playlists you sync appear here."
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(app.library.playlists) { playlist in
                    NavigationLink(value: LWLibraryDestination.playlist(id: playlist.id)) {
                        HStack(spacing: 8) {
                            LWArtworkView(artworkID: playlist.artworkID, size: 32, cornerRadius: 6)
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
        .navigationTitle("Playlists")
    }
}

struct LWPlaylistDetailView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    let id: String

    var body: some View {
        let playlist = app.library.playlists.first { $0.id == id }
        let tracks = app.library.tracks.filter { $0.playlists.contains(id) }
        let songIDs = tracks.map { $0.track.id }
        List {
            Section {
                HStack(spacing: 8) {
                    LWArtworkView(artworkID: playlist?.artworkID, size: 44, cornerRadius: 9)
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

                LWPrimaryButton(title: "Play Playlist", systemImage: "play.fill") {
                    app.playPlaylist(id: id, songIDs: songIDs)
                }
                .listRowBackground(Color.clear)
            }
            Section {
                if tracks.isEmpty {
                    Text("No synced songs in this playlist yet.")
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                } else {
                    ForEach(tracks) { item in
                        LWTrackRow(track: item.track, queueSongIDs: songIDs)
                    }
                }
            }
        }
        .listStyle(.carousel)
        .navigationTitle(playlist?.name ?? "Playlist")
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
