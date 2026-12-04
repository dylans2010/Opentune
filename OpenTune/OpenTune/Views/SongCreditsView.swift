import OpenShare
import OpenTuneCore
import SwiftUI

/// Full credits for a song: every credited artist, the release details, the
/// label and copyright published with the track, its contributors, and the
/// source it came from.
///
/// Fields the source does not publish are omitted rather than filled in.
struct SongCreditsView: View {
    @Environment(\.dismiss) private var dismiss

    let song: Song

    @State private var published: SongCredits.PublishedCredits?
    @State private var isLoadingPublished = false

    private var artists: [String] { creditsValue.allArtists }

    private var creditsValue: SongCredits {
        SongCredits(
            videoId: song.videoId,
            title: song.title,
            artists: OpenShareTrackNormalizer.splitArtists(song.artist),
            featuredArtists: OpenShareTrackNormalizer.featuredArtists(in: song.title),
            album: song.albumName,
            releaseYear: song.releaseYear,
            releaseDate: published?.releasedOn,
            genre: song.genre,
            trackNumber: song.trackNumber,
            discNumber: song.discNumber,
            durationText: song.durationText,
            isExplicit: song.isExplicit,
            isLocalTrack: song.isLocalTrack,
            recordLabel: song.recordLabel ?? published?.recordLabel,
            copyright: song.copyright ?? published?.copyright,
            producers: published?.producers ?? [],
            writers: published?.writers ?? [],
            sourceName: song.isLocalTrack ? String(localized: "Imported File") : String(localized: "YouTube Music"),
            sourceURL: sourceURL,
            albumId: song.albumId,
            artistId: song.artistId
        )
    }

    private var sourceURL: URL? {
        guard !song.isLocalTrack else { return nil }
        return URL(string: "https://music.youtube.com/watch?v=\(song.videoId)")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    header
                }
                .listRowBackground(Color.clear)

                Section("Artists") {
                    ForEach(Array(creditsValue.allArtists.enumerated()), id: \.offset) { _, name in
                        Label {
                            Text(name)
                                .foregroundStyle(AppTheme.primaryText)
                        } icon: {
                            Image(systemName: "person")
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                }

                Section("Release") {
                    if let album = creditsValue.album, !album.isEmpty {
                        LabeledContent("Album", value: album)
                    }
                    if let year = creditsValue.releaseYear {
                        LabeledContent("Release Year", value: String(year))
                    }
                    if let date = creditsValue.releaseDate, !date.isEmpty {
                        LabeledContent("Released On", value: date)
                    }
                    if let genre = creditsValue.genre, !genre.isEmpty {
                        LabeledContent("Genre", value: genre)
                    }
                    if let track = creditsValue.trackNumber {
                        LabeledContent("Track", value: String(track))
                    }
                    if let disc = creditsValue.discNumber, disc > 1 {
                        LabeledContent("Disc", value: String(disc))
                    }
                    if let duration = creditsValue.durationText, !duration.isEmpty {
                        LabeledContent("Duration", value: duration)
                    }
                    if creditsValue.isExplicit == true {
                        LabeledContent("Content", value: String(localized: "Explicit"))
                    }
                }

                Section {
                    if let label = creditsValue.recordLabel, !label.isEmpty {
                        LabeledContent("Record Label", value: label)
                    }
                    if let copyright = creditsValue.copyright, !copyright.isEmpty {
                        LabeledContent("Copyright", value: copyright)
                    }
                    if isLoadingPublished {
                        HStack(spacing: AppSpacing.sm) {
                            ProgressView()
                            Text("Looking up published credits")
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                } header: {
                    Text("Label & Copyright")
                } footer: {
                    if !isLoadingPublished, creditsValue.recordLabel == nil, creditsValue.copyright == nil {
                        Text("The source doesn't publish label or copyright details for this song.")
                    }
                }

                if !creditsValue.producers.isEmpty || !creditsValue.writers.isEmpty {
                    Section("Contributors") {
                        if !creditsValue.producers.isEmpty {
                            LabeledContent("Producer", value: creditsValue.producers.joined(separator: ", "))
                        }
                        if !creditsValue.writers.isEmpty {
                            LabeledContent("Writer", value: creditsValue.writers.joined(separator: ", "))
                        }
                    }
                }

                Section("Source") {
                    LabeledContent("Source", value: creditsValue.sourceName)
                    if let url = creditsValue.sourceURL {
                        Link(destination: url) {
                            LabeledContent("Open in YouTube Music", value: "music.youtube.com")
                        }
                    }
                }

                Section {
                    LabeledContent("Video ID", value: creditsValue.videoId)
                    if let albumId = creditsValue.albumId, !albumId.isEmpty {
                        LabeledContent("Album ID", value: albumId)
                    }
                    if let artistId = creditsValue.artistId, !artistId.isEmpty {
                        LabeledContent("Artist ID", value: artistId)
                    }
                } header: {
                    Text("Identifiers")
                } footer: {
                    Text("Credits come from the song's saved metadata and the description published with the track. Anything the source doesn't publish is left out.")
                }
            }
            .navigationTitle("Credits")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: song.videoId) { await loadPublishedCredits() }
        }
        .presentationDetents([.medium, .large])
    }

    private var header: some View {
        HStack(spacing: AppSpacing.md) {
            Artwork(url: song.thumbnailUrl, size: 84, corner: AppRadius.md)
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                Text(song.title)
                    .font(.headline)
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(2)
                Text(artists.joined(separator: ", "))
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.subtle)
                    .lineLimit(3)
                if let album = song.albumName, !album.isEmpty {
                    Text(album)
                        .font(.caption)
                        .foregroundStyle(AppTheme.tertiaryText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func loadPublishedCredits() async {
        guard !song.isLocalTrack else { return }
        isLoadingPublished = true
        defer { isLoadingPublished = false }
        published = await SongCreditsResolver.shared.publishedCredits(videoId: song.videoId)
    }
}

/// Reads and memoises the credits YouTube publishes in a track description.
actor SongCreditsResolver {
    static let shared = SongCreditsResolver()

    private var cache: [String: SongCredits.PublishedCredits] = [:]
    private var order: [String] = []
    private static let capacity = 64

    func publishedCredits(videoId: String) async -> SongCredits.PublishedCredits? {
        if let cached = cache[videoId] {
            return cached.isEmpty ? nil : cached
        }
        let description = await Innertube.shared.videoDescription(videoId)
        let parsed = description.map(SongCredits.publishedCredits(from:)) ?? SongCredits.PublishedCredits()
        cache[videoId] = parsed
        order.removeAll { $0 == videoId }
        order.append(videoId)
        while order.count > Self.capacity {
            cache.removeValue(forKey: order.removeFirst())
        }
        return parsed.isEmpty ? nil : parsed
    }
}
