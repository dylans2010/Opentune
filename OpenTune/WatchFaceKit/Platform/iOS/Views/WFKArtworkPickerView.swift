import SwiftUI
import WatchFaceKitCore
import PhotosUI
import OpenTuneCore

/// Stage B: chooses the music source for the face. Uses the existing library,
/// SearchKit and artwork cache; custom photos come from PhotosPicker.
struct WFKArtworkPickerView: View {
    @ObservedObject var engine: WFKCreationEngine

    @State private var picker: PickerKind?
    @State private var searchText = ""
    @State private var searchResults: [Song] = []
    @State private var isSearching = false
    @State private var photoItem: PhotosPickerItem?
    @State private var photoError: String?
    @State private var selectionError: String?

    private let integration = WFKAppIntegration.shared

    enum PickerKind: String, Identifiable {
        case song
        case album
        case artist
        case playlist

        var id: String { rawValue }

        var title: String {
            switch self {
            case .song: return "Choose a Song"
            case .album: return "Choose an Album"
            case .artist: return "Choose an Artist"
            case .playlist: return "Choose a Playlist"
            }
        }
    }

    private var supportedKinds: [WFKArtworkSourceKind] {
        engine.template.artworkCapabilities.supportedSourceKinds.filter { $0 != .none && $0 != .customImage }
    }

    private var automaticKinds: [WFKArtworkSourceKind] {
        supportedKinds.filter { !$0.needsSelection }
    }

    private var selectionKinds: [WFKArtworkSourceKind] {
        supportedKinds.filter { $0.needsSelection && $0 != .customImage }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                currentArtwork

                if !engine.template.artworkCapabilities.supportsArtwork {
                    WFKNoticeBanner(
                        systemImage: "paintpalette",
                        title: "Colors instead of artwork",
                        message: "\(engine.template.displayName) is a color-led Listenify design. Use the Style tab to change its palette, or generate a Listenify color palette below."
                    )
                }

                if engine.isPreparingArtwork {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Preparing artwork for Apple Watch size…").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let message = selectionError ?? photoError ?? engine.artworkNotice {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                if !automaticKinds.isEmpty {
                    sectionTitle("From Your Music")
                    VStack(spacing: 0) {
                        ForEach(Array(automaticKinds.enumerated()), id: \.element) { index, kind in
                            Button {
                                applyAutomatic(kind)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: kind.symbol)
                                        .foregroundStyle(.tint)
                                        .frame(width: 26)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(kind.title).foregroundStyle(.primary)
                                        Text(automaticSubtitle(kind)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.vertical, 11)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if index < automaticKinds.count - 1 { Divider() }
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                if !selectionKinds.isEmpty {
                    sectionTitle("Pick Music")
                    VStack(spacing: 0) {
                        ForEach(Array(selectionKinds.enumerated()), id: \.element) { index, kind in
                            Button {
                                openPicker(for: kind)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: kind.symbol)
                                        .foregroundStyle(.tint)
                                        .frame(width: 26)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(selectionTitle(kind)).foregroundStyle(.primary)
                                        Text(selectionSubtitle(kind)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.vertical, 11)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if index < selectionKinds.count - 1 { Divider() }
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                if engine.template.artworkCapabilities.supportsCustomImage && engine.template.supports(option: .artworkSelection) {
                    sectionTitle("Your Image")
                    VStack(alignment: .leading, spacing: 8) {
                        PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
                            Label("Choose a Photo…", systemImage: "photo.on.rectangle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        Text("The photo stays on this iPhone and Apple Watch. It is resized to watch size and can be shared only as user-provided artwork.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                Text("Artwork is processed on this device. Album artwork is fetched through Listenify's existing artwork cache and is never redistributed in shared designs.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .sheet(item: $picker) { kind in
            NavigationStack {
                pickerSheet(kind)
            }
        }
        .onChange(of: photoItem) { _, item in
            loadPhoto(item)
        }
    }

    // MARK: Current artwork

    private var currentArtwork: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(.tertiarySystemFill))
                if let image = engine.artworkImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    Image(systemName: engine.draft.style.artwork.source.kind.symbol)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 52, height: 52)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(engine.draft.style.artwork.source.kind.title).font(.headline)
                Text(currentSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if engine.draft.style.artwork.source.kind != .none {
                Button("Remove") {
                    selectionError = nil
                    photoError = nil
                    engine.clearArtwork()
                }
                .font(.caption)
                .buttonStyle(.borderless)
            }
        }
        .padding(12)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var currentSubtitle: String {
        if engine.draft.style.artwork.source.kind == .generatedPalette {
            return "Palette generated by Listenify"
        }
        if let reference = engine.draft.style.artwork.reference {
            return reference.title
        }
        return "Nothing selected yet"
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .padding(.horizontal, 4)
    }

    private func automaticSubtitle(_ kind: WFKArtworkSourceKind) -> String {
        switch kind {
        case .nowPlaying: return "Use the song playing in Listenify right now"
        case .favoriteSongs: return "Artwork from your liked songs"
        case .recentlyPlayed: return "Artwork from your recently played music"
        case .mostPlayed: return "Artwork from your most played song"
        case .downloaded: return "Artwork from music downloaded on this iPhone"
        case .rewind: return "Artwork from your Rewind statistics"
        case .generatedPalette: return "Let Listenify create a color palette"
        default: return "Use music from your library"
        }
    }

    private func selectionTitle(_ kind: WFKArtworkSourceKind) -> String {
        switch kind {
        case .selectedSong: return "Selected Song"
        case .album: return "Album"
        case .artist: return "Artist"
        case .playlist: return "Playlist"
        default: return kind.title
        }
    }

    private func selectionSubtitle(_ kind: WFKArtworkSourceKind) -> String {
        switch kind {
        case .selectedSong: return "Search Listenify or pick from your library"
        case .album: return "Pick an album from your library"
        case .artist: return "Pick an artist from your library"
        case .playlist: return "Pick one of your playlists"
        default: return ""
        }
    }

    // MARK: Applying

    private func applyAutomatic(_ kind: WFKArtworkSourceKind) {
        selectionError = nil
        photoError = nil
        let source: WFKArtworkSource
        switch kind {
        case .nowPlaying: source = .nowPlaying
        case .favoriteSongs: source = .favoriteSongs
        case .recentlyPlayed: source = .recentlyPlayed
        case .mostPlayed: source = .mostPlayed
        case .downloaded: source = .downloadedMusic
        case .rewind: source = .rewind
        case .generatedPalette:
            let candidate = integration.generatedPaletteCandidate(seed: engine.draft.id)
            Task { await engine.applyArtwork(candidate) }
            return
        default:
            return
        }
        guard let candidate = integration.resolveCandidate(for: source) else {
            selectionError = "Nothing is available for \(kind.title) yet. Play or save some music first."
            return
        }
        Task { await engine.applyArtwork(candidate) }
    }

    private func openPicker(for kind: WFKArtworkSourceKind) {
        selectionError = nil
        switch kind {
        case .selectedSong: picker = .song
        case .album: picker = .album
        case .artist: picker = .artist
        case .playlist: picker = .playlist
        default: break
        }
    }

    private func applyResolved(_ source: WFKArtworkSource) {
        guard let candidate = integration.resolveCandidate(for: source) else {
            selectionError = "No artwork is available for that choice yet."
            picker = nil
            return
        }
        picker = nil
        Task { await engine.applyArtwork(candidate) }
    }

    private func chooseSong(_ song: Song) {
        let candidate = integration.candidate(
            for: song,
            source: .song(id: song.videoId),
            title: song.title
        )
        picker = nil
        Task { await engine.applyArtwork(candidate) }
    }

    private func loadPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        photoError = nil
        selectionError = nil
        Task { @MainActor in
            do {
                guard let data = try await item.loadTransferable(type: Data.self), !data.isEmpty else {
                    photoError = "The photo could not be loaded."
                    return
                }
                guard data.count <= 20 * 1024 * 1024 else {
                    photoError = "Choose a photo smaller than 20 MB."
                    return
                }
                let candidate = integration.candidateForCustomImage(data)
                await engine.applyArtwork(candidate)
                photoItem = nil
            } catch {
                photoError = "The photo could not be loaded."
            }
        }
    }

    // MARK: Pickers

    @ViewBuilder
    private func pickerSheet(_ kind: PickerKind) -> some View {
        switch kind {
        case .song:
            songPicker
        case .album:
            albumPicker
        case .artist:
            artistPicker
        case .playlist:
            playlistPicker
        }
    }

    private var songPicker: some View {
        List {
            Section {
                TextField("Search songs", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if isSearching {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Searching…").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Search uses Listenify's existing SearchKit. Results come from your library and connected sources.")
            }
            if !searchResults.isEmpty {
                Section("Search Results") {
                    ForEach(searchResults) { song in
                        songRow(song)
                    }
                }
            }
            Section("From Your Library") {
                if integration.librarySongs.isEmpty {
                    Text("Your library is empty. Like or save music first, or search above.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(integration.librarySongs.prefix(40))) { song in
                        songRow(song)
                    }
                }
            }
        }
        .navigationTitle("Choose a Song")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { picker = nil }
            }
        }
        .task(id: searchText) {
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if query.isEmpty {
                searchResults = []
                isSearching = false
                return
            }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            isSearching = true
            let results = await integration.searchSongs(matching: query)
            guard !Task.isCancelled else { return }
            searchResults = results
            isSearching = false
        }
    }

    private func songRow(_ song: Song) -> some View {
        Button {
            chooseSong(song)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).foregroundStyle(.primary).lineLimit(1)
                Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var albumPicker: some View {
        List {
            if albumItems.isEmpty {
                ContentUnavailableView("No Albums", systemImage: "square.stack", description: Text("Albums appear from music in your library."))
            } else {
                ForEach(albumItems) { album in
                    Button {
                        applyResolved(.album(id: album.id, name: album.name, artist: album.artist))
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(album.name).foregroundStyle(.primary).lineLimit(1)
                            Text(album.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("Choose an Album")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { picker = nil }
            }
        }
    }

    private var artistPicker: some View {
        List {
            if artistItems.isEmpty {
                ContentUnavailableView("No Artists", systemImage: "music.mic", description: Text("Artists appear from music in your library."))
            } else {
                ForEach(artistItems) { artist in
                    Button {
                        applyResolved(.artist(id: artist.id, name: artist.name))
                    } label: {
                        Text(artist.name).foregroundStyle(.primary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("Choose an Artist")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { picker = nil }
            }
        }
    }

    private var playlistPicker: some View {
        List {
            if integration.playlists.isEmpty {
                ContentUnavailableView("No Playlists", systemImage: "music.note.list", description: Text("Create a playlist in Listenify first."))
            } else {
                ForEach(integration.playlists) { playlist in
                    Button {
                        applyResolved(.playlist(id: playlist.id))
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(playlist.name).foregroundStyle(.primary).lineLimit(1)
                            Text("\(playlist.songs.count) songs").font(.caption).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("Choose a Playlist")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { picker = nil }
            }
        }
    }

    private var albumItems: [AlbumItem] {
        var seen = Set<String>()
        var result: [AlbumItem] = []
        for song in integration.librarySongs {
            guard let name = song.albumName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { continue }
            let key = "\(name)|\(song.artist)"
            guard seen.insert(key).inserted else { continue }
            result.append(AlbumItem(id: key, name: name, artist: song.artist))
        }
        return result
    }

    private var artistItems: [ArtistItem] {
        var seen = Set<String>()
        var result: [ArtistItem] = []
        for song in integration.librarySongs {
            let name = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, seen.insert(name).inserted else { continue }
            result.append(ArtistItem(id: name, name: name))
        }
        return result
    }
}

private struct AlbumItem: Identifiable {
    let id: String
    let name: String
    let artist: String
}

private struct ArtistItem: Identifiable {
    let id: String
    let name: String
}
