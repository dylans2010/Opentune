import OpenTuneCore
import SwiftUI

struct MacHomeView: View {
    @EnvironmentObject private var library: MacLibrary
    @EnvironmentObject private var player: MacPlayer

    var onSelectPlaylist: (LocalPlaylist) -> Void
    var onOpenSearch: () -> Void

    private let cardColumns = [
        GridItem(.adaptive(minimum: 170, maximum: 210), spacing: MacSpacing.md)
    ]

    private let quickPickColumns = [
        GridItem(.adaptive(minimum: 250, maximum: 340), spacing: MacSpacing.sm)
    ]

    private var quickPicks: [Song] {
        var seen = Set<String>()
        var result: [Song] = []
        for song in library.recent + library.liked + library.allSongs {
            if seen.insert(song.videoId).inserted {
                result.append(song)
            }
            if result.count >= 12 { break }
        }
        return result
    }

    private var recentlyPlayed: [Song] {
        Array(library.recent.prefix(12))
    }

    private struct DerivedMix: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let icon: String
        let songs: [Song]
    }

    private var derivedMixes: [DerivedMix] {
        var mixes: [DerivedMix] = []
        if !library.liked.isEmpty {
            mixes.append(DerivedMix(
                id: "mix.liked",
                title: "Liked Favorites",
                subtitle: "\(library.liked.count) liked songs",
                icon: "heart.fill",
                songs: library.liked
            ))
        }
        if !library.recent.isEmpty {
            mixes.append(DerivedMix(
                id: "mix.recent",
                title: "On Repeat",
                subtitle: "From your recent listening",
                icon: "clock.arrow.circlepath",
                songs: library.recent
            ))
        }
        if !library.downloads.isEmpty {
            mixes.append(DerivedMix(
                id: "mix.offline",
                title: "Offline Mix",
                subtitle: "\(library.downloads.count) downloaded tracks",
                icon: "arrow.down.circle.fill",
                songs: library.downloads.map(\.song)
            ))
        }
        return mixes
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacSpacing.xl) {
                headerSection

                if quickPicks.isEmpty && library.playlists.isEmpty {
                    emptyHomeState
                } else {
                    if !quickPicks.isEmpty {
                        quickPicksSection
                    }

                    if !recentlyPlayed.isEmpty {
                        recentlyPlayedSection
                    }

                    if !library.playlists.isEmpty {
                        playlistsSection
                    }

                    if !derivedMixes.isEmpty {
                        mixesSection
                    }
                }
            }
            .padding(.horizontal, MacSpacing.lg)
            .padding(.top, MacSpacing.lg)
            .padding(.bottom, 100)
        }
        .navigationTitle("Home")
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(greetingTitle)
                    .font(MacType.pageTitle)
                    .foregroundStyle(MacTheme.primaryText)
                Text("Your library, mixes, and recent listening")
                    .font(MacType.artist)
                    .foregroundStyle(MacTheme.subtle)
            }
            Spacer()
        }
    }

    private var greetingTitle: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Good Morning"
        case 12..<17: return "Good Afternoon"
        default: return "Good Evening"
        }
    }

    private var emptyHomeState: some View {
        VStack(spacing: MacSpacing.md) {
            Image(systemName: "music.note.house")
                .font(.system(size: 44))
                .foregroundStyle(MacTheme.accent)
            Text("Start Listening")
                .font(MacType.sectionHeading)
            Text("Search for songs, artists, or albums, or sync your library from your iPhone.")
                .font(MacType.artist)
                .foregroundStyle(MacTheme.subtle)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            Button("Search Music") {
                onOpenSearch()
            }
            .buttonStyle(MacGlassButtonStyle(prominent: true))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, MacSpacing.xxl)
        .macGlassCard(cornerRadius: MacRadius.lg)
    }

    // MARK: - Quick Picks

    private var quickPicksSection: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            HStack {
                Text("Quick Picks")
                    .font(MacType.sectionHeading)
                Spacer()
                Button {
                    player.playAll(quickPicks)
                } label: {
                    Label("Play All", systemImage: "play.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(MacGlassButtonStyle())
            }

            LazyVGrid(columns: quickPickColumns, spacing: MacSpacing.xs) {
                ForEach(quickPicks, id: \.videoId) { song in
                    MacQuickPickCard(song: song) {
                        if let idx = quickPicks.firstIndex(where: { $0.videoId == song.videoId }) {
                            player.playAll(quickPicks, startingAt: idx)
                        } else {
                            player.play(song)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Recently Played

    private var recentlyPlayedSection: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            Text("Recently Played")
                .font(MacType.sectionHeading)

            LazyVGrid(columns: cardColumns, spacing: MacSpacing.md) {
                ForEach(recentlyPlayed, id: \.videoId) { song in
                    MacSongGridCard(song: song) {
                        if let idx = recentlyPlayed.firstIndex(where: { $0.videoId == song.videoId }) {
                            player.playAll(recentlyPlayed, startingAt: idx)
                        } else {
                            player.play(song)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Playlists

    private var playlistsSection: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            Text("Your Playlists")
                .font(MacType.sectionHeading)

            LazyVGrid(columns: cardColumns, spacing: MacSpacing.md) {
                ForEach(library.playlists) { playlist in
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

    // MARK: - Personalized Mixes

    private var mixesSection: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            Text("Personalized Mixes")
                .font(MacType.sectionHeading)

            LazyVGrid(columns: cardColumns, spacing: MacSpacing.md) {
                ForEach(derivedMixes) { mix in
                    MacMixCard(
                        title: mix.title,
                        subtitle: mix.subtitle,
                        icon: mix.icon,
                        coverURL: mix.songs.first?.thumbnailUrl,
                        onPlay: {
                            MacShuffleModePresenter.shared.activate(for: player, songs: mix.songs)
                        }
                    )
                }
            }
        }
    }
}

// MARK: - Supporting Cards

private struct MacQuickPickCard: View {
    @EnvironmentObject private var library: MacLibrary
    @EnvironmentObject private var player: MacPlayer

    let song: Song
    let onPlay: () -> Void

    @State private var isHovered = false
    @State private var artworkPalette: (url: URL, color: Color)?

    private var artworkURL: URL? { song.thumbnailUrl.artworkAt(Art.row) }

    private var artworkTint: Color? {
        guard artworkPalette?.url == artworkURL else { return nil }
        return artworkPalette?.color
    }

    private var isCurrent: Bool {
        player.currentSong?.videoId == song.videoId
    }

    var body: some View {
        HStack(spacing: MacSpacing.sm) {
            ZStack {
                MacArtworkImage(url: song.thumbnailUrl, size: 50, cornerRadius: MacRadius.xs)
                if isHovered || (isCurrent && player.isPlaying) {
                    RoundedRectangle(cornerRadius: MacRadius.xs, style: .continuous)
                        .fill(Color.black.opacity(0.45))
                    if isCurrent && player.isPlaying && !isHovered {
                        MacLiveEqualizerView(isAnimating: true, color: .white, barWidth: 2.5, maxHeight: 14)
                    } else {
                        Image(systemName: isCurrent && player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .frame(width: 50, height: 50)

            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(MacType.songTitle)
                    .foregroundStyle(MacTheme.primaryText)
                    .lineLimit(1)
                Text(song.artist)
                    .font(MacType.artist)
                    .foregroundStyle(MacTheme.subtle)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if isHovered {
                Button {
                    library.toggleLike(song)
                } label: {
                    Image(systemName: library.isLiked(song) ? "heart.fill" : "heart")
                        .font(.subheadline)
                        .foregroundStyle(library.isLiked(song) ? MacTheme.primaryText : MacTheme.subtle)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(MacSpacing.xs)
        .background(
            (artworkTint ?? .gray).opacity(artworkTint == nil ? 0.10 : 0.36),
            in: RoundedRectangle(cornerRadius: MacRadius.sm, style: .continuous)
        )
        .macGlassCard(cornerRadius: MacRadius.sm, tint: artworkTint?.opacity(0.46), interactive: true)
        .task(id: artworkURL) {
            guard let url = artworkURL, let rgb = await MacArtworkCache.shared.tint(for: url),
                  !Task.isCancelled else { return }
            artworkPalette = (url, Color(red: rgb.x, green: rgb.y, blue: rgb.z))
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture {
            if isCurrent {
                player.togglePlayPause()
            } else {
                onPlay()
            }
        }
        .contextMenu {
            Button("Play Now") { onPlay() }
            Button("Play Next") { player.playNext(song) }
            Button("Add to Queue") { player.enqueue(song) }
            Divider()
            Button(library.isLiked(song) ? "Unlike" : "Like") { library.toggleLike(song) }
            if !library.isDownloaded(song) {
                Button("Download") { library.download(song) }
            }
        }
    }
}

private struct MacSongGridCard: View {
    @EnvironmentObject private var library: MacLibrary
    @EnvironmentObject private var player: MacPlayer

    let song: Song
    let onPlay: () -> Void

    @State private var isHovered = false

    private var isCurrent: Bool {
        player.currentSong?.videoId == song.videoId
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacSpacing.xs) {
            ZStack(alignment: .bottomTrailing) {
                MacArtworkImage(url: song.thumbnailUrl, size: 170, cornerRadius: MacRadius.md)
                    .frame(maxWidth: .infinity)

                if isHovered || isCurrent {
                    Button(action: {
                        if isCurrent {
                            player.togglePlayPause()
                        } else {
                            onPlay()
                        }
                    }) {
                        Image(systemName: isCurrent && player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(MacTheme.accent, in: Circle())
                            .shadow(radius: 6)
                    }
                    .buttonStyle(.plain)
                    .padding(MacSpacing.xs)
                    .transition(.scale.combined(with: .opacity))
                }
            }

            Text(song.title)
                .font(MacType.songTitle)
                .foregroundStyle(isCurrent ? MacTheme.textAccent : MacTheme.primaryText)
                .lineLimit(1)

            Text(song.artist)
                .font(MacType.artist)
                .foregroundStyle(MacTheme.subtle)
                .lineLimit(1)
        }
        .padding(MacSpacing.sm)
        .macGlassCard(cornerRadius: MacRadius.md, interactive: true)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
        .onTapGesture(count: 2) {
            onPlay()
        }
        .contextMenu {
            Button("Play Now") { onPlay() }
            Button("Play Next") { player.playNext(song) }
            Button("Add to Queue") { player.enqueue(song) }
            Divider()
            Button(library.isLiked(song) ? "Unlike" : "Like") { library.toggleLike(song) }
            if !library.isDownloaded(song) {
                Button("Download") { library.download(song) }
            }
        }
    }
}

struct MacPlaylistGridCard: View {
    let playlist: LocalPlaylist
    let onOpen: () -> Void
    let onPlay: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: MacSpacing.xs) {
            ZStack(alignment: .bottomTrailing) {
                MacPlaylistCollageArtwork(covers: playlist.covers, size: 170, cornerRadius: MacRadius.md)
                    .frame(maxWidth: .infinity)

                if isHovered && !playlist.songs.isEmpty {
                    Button(action: onPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(MacTheme.accent, in: Circle())
                            .shadow(radius: 6)
                    }
                    .buttonStyle(.plain)
                    .padding(MacSpacing.xs)
                    .transition(.scale.combined(with: .opacity))
                }
            }

            Text(playlist.name)
                .font(MacType.songTitle)
                .foregroundStyle(MacTheme.primaryText)
                .lineLimit(1)

            Text("\(playlist.songs.count) \(playlist.songs.count == 1 ? "song" : "songs")")
                .font(MacType.artist)
                .foregroundStyle(MacTheme.subtle)
                .lineLimit(1)
        }
        .padding(MacSpacing.sm)
        .macGlassCard(cornerRadius: MacRadius.md, interactive: true)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
        .onTapGesture(perform: onOpen)
        .contextMenu {
            Button("Open Playlist", action: onOpen)
            if !playlist.songs.isEmpty {
                Button("Play All", action: onPlay)
            }
        }
    }
}

struct MacPlaylistCollageArtwork: View {
    let covers: [String]
    var size: CGFloat = 170
    var cornerRadius: CGFloat = MacRadius.md

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            if covers.count >= 4 {
                let half = size / 2
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        MacArtworkImage(url: covers[0], size: half, cornerRadius: 0)
                        MacArtworkImage(url: covers[1], size: half, cornerRadius: 0)
                    }
                    HStack(spacing: 0) {
                        MacArtworkImage(url: covers[2], size: half, cornerRadius: 0)
                        MacArtworkImage(url: covers[3], size: half, cornerRadius: 0)
                    }
                }
                .frame(width: size, height: size)
                .clipShape(shape)
            } else if let first = covers.first {
                MacArtworkImage(url: first, size: size, cornerRadius: cornerRadius)
            } else {
                ZStack {
                    shape.fill(MacTheme.elevatedSurface)
                    Image(systemName: "music.note.list")
                        .font(.system(size: size * 0.28, weight: .medium))
                        .foregroundStyle(MacTheme.subtle)
                }
                .frame(width: size, height: size)
            }
        }
        .overlay(shape.stroke(MacTheme.hairline.opacity(0.5), lineWidth: 0.5))
    }
}

private struct MacMixCard: View {
    let title: String
    let subtitle: String
    let icon: String
    let coverURL: String?
    let onPlay: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: MacSpacing.xs) {
            ZStack(alignment: .bottomTrailing) {
                ZStack(alignment: .topLeading) {
                    MacArtworkImage(url: coverURL, size: 170, cornerRadius: MacRadius.md)
                        .opacity(0.85)

                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(8)
                        .background(MacTheme.intelligenceGradient, in: Circle())
                        .padding(MacSpacing.xs)
                }

                if isHovered {
                    Button(action: onPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(MacTheme.accent, in: Circle())
                            .shadow(radius: 6)
                    }
                    .buttonStyle(.plain)
                    .padding(MacSpacing.xs)
                    .transition(.scale.combined(with: .opacity))
                }
            }

            Text(title)
                .font(MacType.songTitle)
                .foregroundStyle(MacTheme.primaryText)
                .lineLimit(1)

            Text(subtitle)
                .font(MacType.artist)
                .foregroundStyle(MacTheme.subtle)
                .lineLimit(1)
        }
        .padding(MacSpacing.sm)
        .macGlassCard(cornerRadius: MacRadius.md, interactive: true)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
        .onTapGesture(perform: onPlay)
    }
}
