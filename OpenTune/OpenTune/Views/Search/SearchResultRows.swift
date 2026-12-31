import OpenTuneCore
import SwiftUI

extension SearchEntity {
    var typeLine: String {
        switch kind {
        case .artist:
            return String(localized: "Artist")
        case .song:
            return artistName.isEmpty ? String(localized: "Song") : String(localized: "Song • \(artistName)")
        case .album:
            return artistName.isEmpty ? String(localized: "Album") : String(localized: "Album • \(artistName)")
        case .playlist:
            return String(localized: "Playlist")
        case .radioStation:
            return String(localized: "Radio Station")
        case .musicMetadata:
            return musicBrainzMatch.map { String(localized: "Music Metadata • \($0.entityType.title)") } ?? String(localized: "Music Metadata")
        }
    }

    var startsPlayback: Bool {
        switch payload {
        case .song, .radio: return true
        case .browse, .localPlaylist, .musicBrainz: return false
        }
    }

    var rowSubtitle: String {
        if let reference = localPlaylist { return songCount(reference.songCount) }
        return subtitle.isEmpty ? typeLine : subtitle
    }
}

@MainActor
enum SearchEntityOpener {
    static var playbackSource: PlaybackSource {
        .named(String(localized: "Search"), icon: "magnifyingglass")
    }

    static func open(_ entity: SearchEntity, session: SearchSession, player: Player, openRoute: ((Route) -> Void)?) {
        session.recordSelection(entity)
        switch entity.payload {
        case let .song(song):
            player.play(
                [song],
                source: playbackSource,
                playbackOrigin: .search(selectedTrack: song, query: session.trimmedText)
            )
        case let .browse(item):
            openRoute?(Route.of(browseId: item.browseId, title: item.title))
        case let .localPlaylist(reference):
            openRoute?(.playlist(id: reference.id))
        case let .radio(station):
            player.prepareForRadio()
            RadioPlaybackManager.shared.play(station)
            openRoute?(.radioStation(station))
        case let .musicBrainz(match):
            if let destination = match.destination {
                SiriNavigator.shared.open(tab: .search, [.musicBrainz(destination)])
            }
        }
    }
}

struct SearchEntityArtwork: View {
    let entity: SearchEntity
    var size: Int = Art.row
    var corner: CGFloat = AppRadius.sm

    var body: some View {
        if let reference = entity.localPlaylist {
            SearchLocalPlaylistCover(reference: reference, corner: corner)
        } else if let request = entity.itunesArtworkRequest {
            SearchITunesArtwork(request: request, size: size, corner: corner, circle: entity.kind == .artist)
        } else {
            SearchArtworkPlaceholder(
                symbol: entity.kind == .radioStation ? "dot.radiowaves.left.and.right" : "music.note",
                corner: corner,
                circle: entity.kind == .artist
            )
        }
    }
}

private struct SearchLocalPlaylistCover: View {
    @EnvironmentObject private var library: Library

    let reference: SearchLocalPlaylistReference
    let corner: CGFloat

    var body: some View {
        if let playlist = library.playlist(reference.id), !playlist.songs.isEmpty {
            SearchITunesMixCover(songs: playlist.songs, corner: corner)
        } else {
            SearchArtworkPlaceholder(symbol: "music.note.list", corner: corner)
        }
    }
}

struct SearchResultRow: View, Equatable {
    @PlayerHandle private var player
    @Environment(\.openRoute) private var openRoute
    @State private var itunesArtworkURL: String?

    let entity: SearchEntity
    let lyricSnippet: String?
    let session: SearchSession

    nonisolated static func == (lhs: SearchResultRow, rhs: SearchResultRow) -> Bool {
        lhs.entity == rhs.entity && lhs.lyricSnippet == rhs.lyricSnippet
    }

    var body: some View {
        Group {
            if let song = entity.song {
                // An empty override keeps SongRow on its local placeholder until
                // the iTunes cover resolves; the catalogue thumbnail is never used.
                SongRow(song: song, subtitle: lyricSnippet.map { "“\($0)”" }, artworkURLOverride: itunesArtworkURL ?? "") {
                    SearchEntityOpener.open(entity, session: session, player: player, openRoute: openRoute)
                }
            } else {
                Button {
                    Haptics.selection()
                    SearchEntityOpener.open(entity, session: session, player: player, openRoute: openRoute)
                } label: {
                    HStack(spacing: AppSpacing.sm) {
                        SearchEntityArtwork(entity: entity)
                            .frame(width: 50, height: 50)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entity.title)
                                .font(.body.weight(.medium))
                                .foregroundStyle(AppTheme.primaryText)
                                .lineLimit(1)
                            SubtitleLine(text: entity.rowSubtitle, explicit: entity.isExplicit)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward")
                            .foregroundStyle(AppTheme.subtle)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(entity.title), \(entity.rowSubtitle)")
            }
        }
        .task(id: entity.id) {
            guard entity.song != nil, let request = entity.itunesArtworkRequest else {
                itunesArtworkURL = nil
                return
            }
            // Show the provider cover at once, then upgrade to the resolved cover.
            if itunesArtworkURL == nil {
                itunesArtworkURL = request.fallbackURL
            }
            if let cached = await SearchITunesArtworkStore.shared.cachedURL(for: request) {
                itunesArtworkURL = cached
                return
            }
            let url = await SearchITunesArtworkStore.shared.resolve(request)
            guard !Task.isCancelled else { return }
            itunesArtworkURL = url
        }
    }
}

struct SearchCompactEntityRow: View, Equatable {
    @PlayerHandle private var player
    @Environment(\.openRoute) private var openRoute

    let entity: SearchEntity
    var artworkSize: CGFloat = 48
    let session: SearchSession

    nonisolated static func == (lhs: SearchCompactEntityRow, rhs: SearchCompactEntityRow) -> Bool {
        lhs.entity == rhs.entity && lhs.artworkSize == rhs.artworkSize
    }

    var body: some View {
        Button {
            Haptics.selection()
            SearchEntityOpener.open(entity, session: session, player: player, openRoute: openRoute)
        } label: {
            HStack(spacing: AppSpacing.sm) {
                SearchEntityArtwork(entity: entity)
                    .frame(width: artworkSize, height: artworkSize)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entity.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(1)
                    SubtitleLine(text: entity.typeLine, explicit: entity.isExplicit, font: .caption)
                }
                Spacer(minLength: 0)
                Image(systemName: entity.startsPlayback ? "play.circle.fill" : "chevron.forward")
                    .font(entity.startsPlayback ? .title3 : .body)
                    .foregroundStyle(entity.startsPlayback ? AppTheme.textAccent : AppTheme.subtle)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(entity.title), \(entity.typeLine)")
    }
}
