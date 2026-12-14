import OpenShare
import OpenTuneCore
import SwiftUI

/// label and copyright published with the track, its contributors, and the
struct SongCreditsView: View {
    @Environment(\.dismiss) private var dismiss

    let song: Song

    @State private var published: SongCredits.PublishedCredits?
    @State private var isLoadingPublished = false
    @State private var musicBrainzFields: [String: String] = [:]
    @State private var musicBrainzRecordingID: String?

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

                if FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents), !musicBrainzFields.isEmpty {
                    Section {
                        ForEach(Array(musicBrainzFields.keys.sorted()), id: \.self) { key in
                            LabeledContent(musicBrainzFieldTitle(key), value: musicBrainzFields[key] ?? "")
                        }
                        if let musicBrainzRecordingID {
                            Button {
                                SiriNavigator.shared.open(tab: .search, [.musicBrainz(.recording(id: musicBrainzRecordingID, title: song.title))])
                                dismiss()
                            } label: {
                                Label("Open Recording Details", systemImage: "info.circle")
                            }
                            Button {
                                SiriNavigator.shared.open(tab: .search, [.musicBrainz(.recordingCredits(id: musicBrainzRecordingID, title: song.title))])
                                dismiss()
                            } label: {
                                Label("Open Recording Relationships", systemImage: "person.2")
                            }
                        }
                    } header: {
                        Text("Additional Music Metadata")
                    } footer: {
                        Text("Supplementary metadata is matched by confidence and does not replace the playback source.")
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

    private func musicBrainzFieldTitle(_ key: String) -> String {
        switch key {
        case "musicbrainz.recording.id": "Music metadata ID"
        case "musicbrainz.recording.title": "Cataloged Title"
        case "musicbrainz.firstReleaseDate": "First Release"
        case "musicbrainz.isrc": "ISRC"
        case "musicbrainz.tags": "Tags"
        case "musicbrainz.credits": "Verified Relationships"
        default: key.replacingOccurrences(of: "musicbrainz.", with: "").capitalized
        }
    }

    private func loadPublishedCredits() async {
        guard !song.isLocalTrack else { return }
        isLoadingPublished = true
        defer { isLoadingPublished = false }
        published = await SongCreditsResolver.shared.publishedCredits(videoId: song.videoId)
        guard FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents),
              let engine = MusicBrainzRuntime.shared.engine else { return }
        if let enrichment = await engine.enrichment.enrich(song: song, priority: .userInitiated) {
            musicBrainzFields = enrichment.fields
            musicBrainzRecordingID = enrichment.fields["musicbrainz.recording.id"]
        } else if let stored = await engine.store.enrichment(id: "song:\(song.videoId)") {
            musicBrainzFields = stored.fields
            musicBrainzRecordingID = stored.fields["musicbrainz.recording.id"]
        }
    }
}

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
