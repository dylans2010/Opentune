import OpenTuneCore
import SwiftUI

// Shared mix views: the mix cover/card and the mix-list / track-collection
// detail sheets used by Search, Home, Library and Offline Mix. (The Discover
// tab itself is gone — its sections now live in SearchView's browse state.)

struct MixCover: View {
    let songs: [Song]
    var corner: CGFloat = AppRadius.sm

    private var thumbnails: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for song in songs {
            guard let url = song.thumbnailUrl, !url.isEmpty, seen.insert(url).inserted else { continue }
            out.append(url)
            if out.count == 4 { break }
        }
        return out
    }

    var body: some View {
        let thumbs = thumbnails
        Group {
            if thumbs.count >= 2 {
                MosaicGridLayout {
                    ForEach(0..<4, id: \.self) { i in
                        Artwork(url: thumbs[i % thumbs.count], size: Art.row, corner: 0)
                    }
                }
            } else if let first = thumbs.first {
                Artwork(url: first, size: Art.card, corner: 0)
            } else {
                EmptyCoverFallback()
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

struct MixCard: View {
    let title: String
    let subtitle: String
    let songs: [Song]
    @ScaledMetric(relativeTo: .subheadline) private var width: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                MixCover(songs: songs, corner: AppRadius.md)
                    .frame(width: width, height: width)

                Text("\(songs.count)")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.65), in: Capsule())
                    .padding(AppSpacing.xs)
            }

            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.primaryText)
                .lineLimit(1)

            Text(subtitle)
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
                .lineLimit(2)
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(songs.count) songs. \(subtitle)")
    }
}

struct MixListSelection: Identifiable {
    let id = UUID()
    let title: String
    let mixes: [MixListEntry]
}

struct MixListEntry: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let songs: [Song]

    init(mix: IntelligentMix) {
        id = mix.id
        title = mix.title
        subtitle = mix.subtitle
        songs = mix.songs
    }

    init(collection: AutomaticCollection) {
        id = collection.id
        title = collection.title
        subtitle = collection.subtitle
        songs = collection.songs
    }
}

struct MixListView: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let mixes: [MixListEntry]

    var body: some View {
        NavigationStack {
            List(mixes) { mix in
                NavigationLink(value: mix) {
                    HStack(spacing: AppSpacing.sm) {
                        MixCover(songs: mix.songs)
                            .frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mix.title)
                                .font(.body.weight(.medium))
                                .foregroundStyle(AppTheme.primaryText)
                                .lineLimit(2)
                            Text(mix.subtitle)
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                                .lineLimit(1)
                        }
                    }
                }
                .listRowBackground(Color.clear)
            }
            .navigationDestination(for: MixListEntry.self) { mix in
                TrackCollectionDetailView(title: mix.title, subtitle: mix.subtitle, songs: mix.songs)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(AppTheme.background)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct TrackCollectionSelection: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String
    let songs: [Song]
}

struct TrackCollectionDetailView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss

    let title: String
    let subtitle: String
    let songs: [Song]

    @State private var saved = false
    @State private var searchText = ""

    private var durationText: String {
        let totalMs = songs.reduce(Int64(0)) { $0 + $1.durationMs }
        return totalMs > 0 ? formatTime(Double(totalMs) / 1000) : ""
    }

    private var visibleSongs: [Song] {
        guard !searchText.isEmpty else { return songs }
        return songs.filter {
            FuzzyMatcher.matches(query: searchText, in: [$0.title, $0.artist, $0.albumName ?? ""])
        }
    }

    var body: some View {
        List {
            DetailHeader(
                cover: { MixCover(songs: songs, corner: AppRadius.md) },
                title: title,
                subtitle: subtitle,
                countText: songCount(songs.count),
                durationText: durationText,
                isExplicit: false,
                showsDownload: true,
                allDownloaded: !songs.isEmpty && songs.allSatisfy { library.isDownloaded($0) },
                isEmpty: songs.isEmpty,
                onPlay: { player.play(songs, source: .named(title)) },
                onShuffle: { ShuffleModePresenter.shared.activate(for: player, songs: songs, source: .named(title)) },
                onDownload: { library.downloadAll(songs) }
            )
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if songs.isEmpty {
                EmptyState(
                    systemImage: "music.note.list",
                    title: "No songs yet",
                    message: "This collection doesn't have any songs."
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if visibleSongs.isEmpty && !searchText.isEmpty {
                EmptyState(
                    systemImage: "magnifyingglass",
                    title: "No matching songs",
                    message: "Try a different title or artist."
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            ForEach(visibleSongs.indexed) { entry in
                SongRow(song: entry.song, number: entry.index + 1) {
                    player.play(visibleSongs, from: entry.index, source: .named(title))
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .searchable(text: $searchText, prompt: Text("Search \(title)"))
        .playlistBackdrop(songs.first?.thumbnailUrl)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("Close")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    saveAsPlaylist()
                } label: {
                    Image(systemName: saved ? "checkmark" : "plus")
                }
                .disabled(saved || songs.isEmpty)
                .accessibilityLabel(saved ? "Saved to Playlists" : "Save as playlist")
            }
        }
    }

    private func saveAsPlaylist() {
        library.createPlaylist(title, songs: songs)
        Haptics.notification(.success)
        saved = true
    }
}
