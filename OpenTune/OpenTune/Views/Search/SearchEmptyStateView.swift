import OpenTuneCore
import SwiftUI

struct SearchEmptyStateView: View {
    let session: SearchSession
    let isScrolledAway: Binding<Bool>
    let runSearch: (String) -> Void

    var body: some View {
        List {
            AdKitPlacementSlot(placement: .search, adType: .banner)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            AdKitPlacementSlot(placement: .discovery, adType: .sponsoredPlaylist)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            SearchSuggestedSection(runSearch: runSearch)
            SearchRecentsSection(session: session, runSearch: runSearch)
            SearchBrowseSection()
        }
        .searchListChrome(isScrolledAway: isScrolledAway)
    }
}

/// Predictive suggestions computed from real listening data: the artists the
/// listener plays most and the albums they return to. Tapping one runs a real
/// search so every result stays grounded in the catalogue.
private struct SearchSuggestedSection: View {
    @EnvironmentObject private var library: Library
    let runSearch: (String) -> Void

    private struct Suggestion: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let artworkRequest: SearchITunesArtworkRequest
        let query: String
    }

    private var suggestions: [Suggestion] {
        var artistPlays: [String: Int] = [:]
        for song in library.allLibrarySongs where !song.artist.isEmpty {
            artistPlays[song.artist, default: 0] += library.playCount(for: song.videoId)
        }
        let topArtists = artistPlays
            .filter { $0.value > 0 }
            .sorted { $0.value > $1.value }
            .prefix(4)
            .map { name, _ in
                Suggestion(
                    id: "artist-\(name)",
                    title: name,
                    subtitle: "Top artist",
                    artworkRequest: SearchITunesArtworkRequest(kind: .artist, title: name, artist: name),
                    query: name
                )
            }

        var albumPlays: [String: (plays: Int, album: String, artist: String)] = [:]
        for song in library.recent.prefix(60) {
            let album = song.albumName ?? ""
            guard !album.isEmpty else { continue }
            let key = song.albumId ?? album
            var entry = albumPlays[key] ?? (0, album, song.artist)
            entry.plays += 1
            if entry.artist.isEmpty { entry.artist = song.artist }
            albumPlays[key] = entry
        }
        let recentAlbums = albumPlays
            .sorted { $0.value.plays > $1.value.plays }
            .prefix(4)
            .map { key, entry in
                Suggestion(
                    id: "album-\(key)",
                    title: entry.album,
                    subtitle: "Recent album",
                    artworkRequest: SearchITunesArtworkRequest(kind: .album, title: entry.album, artist: entry.artist),
                    query: entry.album
                )
            }

        return Array(topArtists) + Array(recentAlbums)
    }

    var body: some View {
        let items = suggestions
        if !items.isEmpty {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: AppSpacing.sm) {
                        ForEach(items) { item in
                            Button {
                                Haptics.selection()
                                runSearch(item.query)
                            } label: {
                                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                                    SearchITunesArtwork(
                                        request: item.artworkRequest,
                                        size: 96,
                                        corner: AppRadius.md,
                                        circle: item.artworkRequest.kind == .artist
                                    )
                                    Text(item.title)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(AppTheme.primaryText)
                                        .lineLimit(1)
                                        .frame(width: 96, alignment: .leading)
                                    Text(item.subtitle)
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.subtle)
                                        .lineLimit(1)
                                        .frame(width: 96, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Search \(item.subtitle.lowercased()) \(item.title)")
                        }
                    }
                    .padding(.vertical, AppSpacing.xs)
                }
                .listRowInsets(EdgeInsets(top: AppSpacing.xs, leading: AppSpacing.md, bottom: AppSpacing.sm, trailing: AppSpacing.md))
                .listRowBackground(Color.clear)
            } header: {
                Text("Suggested for You")
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }
}

private struct SearchRecentsSection: View {
    @ObservedObject private var history = SearchHistoryStore.shared

    let session: SearchSession
    let runSearch: (String) -> Void

    var body: some View {
        if !history.entries.isEmpty {
            Section {
                ForEach(Array(history.entries.prefix(6))) { entry in
                    row(entry)
                        .swipeActions {
                            Button(role: .destructive) {
                                history.remove(entry)
                            } label: {
                                Label("Remove", systemImage: "xmark")
                            }
                        }
                        .listRowBackground(Color.clear)
                }
            } header: {
                HStack {
                    Text("Recent")
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Button("Clear", role: .destructive) {
                        SearchKit.shared.clearHistory()
                    }
                    .font(.caption)
                    .tint(AppTheme.destructive)
                    .accessibilityLabel("Clear recent searches")
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ entry: SearchHistoryEntry) -> some View {
        switch entry.content {
        case let .query(text):
            Button {
                Haptics.selection()
                runSearch(text)
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    Image(systemName: "clock")
                        .font(.title3)
                        .foregroundStyle(AppTheme.subtle)
                        .frame(width: 48, height: 48)
                        .accessibilityHidden(true)
                    Text(text)
                        .font(.body.weight(.medium))
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.left")
                        .font(.caption)
                        .foregroundStyle(AppTheme.tertiaryText)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Recent search: \(text)")
        case let .entity(entity):
            SearchCompactEntityRow(entity: entity, session: session)
                .equatable()
        }
    }
}

private struct SearchBrowseSection: View {
    @EnvironmentObject private var library: Library
    @AppStorage("discovery.personalizationEnabled") private var personalizationEnabled = true
    @ObservedObject private var rediscover = RediscoverStore.shared
    @ObservedObject private var musicBrainz = MusicBrainzRuntime.shared

    var body: some View {
        Section {
            NavigationLink(value: SearchBrowseDestination.moodStations) {
                SearchBrowseLabel(title: "Mood Stations", systemImage: "dial.medium")
            }
            if musicBrainz.isEnabled {
                NavigationLink(value: MusicBrainzDestination.explorer) {
                    SearchBrowseLabel(title: "Music Explorer", systemImage: "music.note.list")
                }
                NavigationLink(value: MusicBrainzDestination.upcomingReleases) {
                    SearchBrowseLabel(title: "Upcoming Releases", systemImage: "calendar")
                }
                NavigationLink(value: MusicBrainzDestination.releaseCalendar) {
                    SearchBrowseLabel(title: "Release Calendar", systemImage: "calendar.badge.clock")
                }
                NavigationLink(value: MusicBrainzDestination.savedReleases) {
                    SearchBrowseLabel(title: "Saved Releases", systemImage: "bookmark")
                }
            }
            if personalizationEnabled {
                if !library.intelligentMixes.isEmpty {
                    NavigationLink(value: SearchBrowseDestination.madeForYou) {
                        SearchBrowseLabel(title: "Made For You", systemImage: "sparkles.rectangle.stack")
                    }
                }
                if !rediscover.collections.isEmpty {
                    NavigationLink(value: SearchBrowseDestination.rediscover) {
                        SearchBrowseLabel(title: "Rediscover", systemImage: "clock.arrow.circlepath")
                    }
                }
                if !SearchBrowseDestination.visibleSmartCollections(in: library, rediscover: rediscover).isEmpty {
                    NavigationLink(value: SearchBrowseDestination.smartCollections) {
                        SearchBrowseLabel(title: "Smart Collections", systemImage: "square.stack.3d.up")
                    }
                }
            }
            NavigationLink(value: Route.radio) {
                SearchBrowseLabel(title: "Radio", systemImage: "dot.radiowaves.left.and.right")
            }
        } header: {
            Text("Browse")
                .accessibilityAddTraits(.isHeader)
        }
        .listRowBackground(Color.clear)
    }
}

private struct SearchBrowseLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label {
            Text(LocalizedStringKey(title))
                .font(.body.weight(.medium))
                .foregroundStyle(AppTheme.primaryText)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(AppTheme.textAccent)
        }
    }
}
