import OpenTuneCore
import SwiftUI

struct MusicExplorerView: View {
    @State private var query = ""
    @State private var selectedType: MusicBrainzEntityType?
    @State private var results: [MusicBrainzEntityMatch] = []
    @State private var loading = false
    @State private var searched = false

    private let types: [MusicBrainzEntityType?] = [nil, .artist, .recording, .release, .releaseGroup, .work, .label, .area, .place, .event, .instrument, .series, .tag, .url]

    var body: some View {
        List {
            Section {
                Picker("Type", selection: $selectedType) {
                    ForEach(types, id: \.self) { type in
                        Text(type?.title ?? "All").tag(type)
                    }
                }
                .pickerStyle(.menu)

                NavigationLink(value: MusicBrainzDestination.upcomingReleases) {
                    Label("Upcoming Releases", systemImage: "calendar")
                }
                NavigationLink(value: MusicBrainzDestination.releaseCalendar) {
                    Label("Release Calendar", systemImage: "calendar.badge.clock")
                }
                NavigationLink(value: MusicBrainzDestination.savedReleases) {
                    Label("Saved Releases", systemImage: "bookmark")
                }
            } header: {
                Text("Music Brain")
            }

            if loading {
                LoadingState(message: "Searching music metadata…")
                    .listRowBackground(Color.clear)
            } else if searched && results.isEmpty && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ContentUnavailableView(
                    "No Music Metadata Results",
                    systemImage: "music.note.list",
                    description: Text("No cataloged music entities match this search.")
                )
                .listRowBackground(Color.clear)
            } else if !results.isEmpty {
                Section {
                    ForEach(results) { match in
                        MusicBrainzEntityResultRow(match: match)
                    }
                } header: {
                    Text("Music Metadata Results")
                } footer: {
                    Text("Metadata results are informational and are not represented as playable songs.")
                }
            }
        }
        .navigationTitle("Music Explorer")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Artists, releases, recordings, labels")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onSubmit(of: .search) { Task { await search() } }
        .task(id: query) {
            guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                results = []
                searched = false
                loading = false
                return
            }
            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled else { return }
            await search()
        }
        .task(id: selectedType) {
            guard searched || !results.isEmpty else { return }
            await search()
        }
    }

    private func search() async {
        guard let engine = MusicBrainzRuntime.shared.engine else {
            results = []
            loading = false
            searched = true
            return
        }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        loading = true
        let loaded = await engine.search.combined(text, type: selectedType)
        guard !Task.isCancelled else { return }
        results = loaded
        loading = false
        searched = true
    }
}

struct MusicBrainzEntityResultRow: View {
    let match: MusicBrainzEntityMatch

    private var destination: MusicBrainzDestination? { match.destination }

    var body: some View {
        Group {
            if let destination {
                NavigationLink(value: destination) { content }
            } else {
                content
            }
        }
    }

    private var content: some View {
        HStack(spacing: AppSpacing.md) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(AppTheme.textAccent)
                .frame(width: 34, height: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(match.title)
                    .font(.headline)
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(2)
                Text(match.subtitle.isEmpty ? match.entityType.title : "\(match.entityType.title) · \(match.subtitle)")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    private var icon: String {
        switch match.entityType {
        case .artist: return "music.mic"
        case .recording: return "waveform"
        case .release, .releaseGroup: return "music.note.list"
        case .work: return "doc.text"
        case .label: return "building.2"
        case .area: return "map"
        case .place: return "mappin"
        case .event: return "calendar"
        case .instrument: return "pianokeys"
        case .series: return "books.vertical"
        case .tag: return "tag"
        case .url: return "link"
        }
    }
}

struct MusicBrainzSearchResultsSection: View {
    let query: String
    @State private var results: [MusicBrainzEntityMatch] = []
    @State private var loading = false

    var body: some View {
        if MusicBrainzRuntime.shared.isEnabled && (!results.isEmpty || loading) {
            Section {
                if loading && results.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity, alignment: .center)
                        .listRowBackground(Color.clear)
                }
                ForEach(results.prefix(5)) { match in
                    MusicBrainzEntityResultRow(match: match)
                        .listRowBackground(Color.clear)
                }
            } header: {
                Text("Music Metadata")
            } footer: {
                Text("Supplementary music entities are informational, not playable catalog results.")
            }
            .task(id: query) {
                await load()
            }
        } else {
            EmptyView()
                .task(id: query) {
                    await load()
                }
        }
    }

    private func load() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard MusicBrainzRuntime.shared.isEnabled, trimmed.count >= 3 else {
            results = []
            loading = false
            return
        }
        try? await Task.sleep(for: .milliseconds(650))
        guard !Task.isCancelled else { return }
        guard let engine = MusicBrainzRuntime.shared.engine else {
            results = []
            loading = false
            return
        }
        loading = true
        let loaded = await engine.search.combined(trimmed)
        guard !Task.isCancelled else { return }
        results = Array(loaded.prefix(8))
        loading = false
    }
}

struct MusicGenreExplorerView: View {
    let tag: String
    @State private var artists: [MusicBrainzArtist] = []
    @State private var releaseGroups: [MusicBrainzReleaseGroup] = []
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        List {
            if loading {
                LoadingState(message: "Exploring genre…")
                    .listRowBackground(Color.clear)
            } else if failed && artists.isEmpty && releaseGroups.isEmpty {
                ErrorState(message: "Genre metadata couldn't be loaded.") { Task { await load() } }
                    .listRowBackground(Color.clear)
            } else {
                if !artists.isEmpty {
                    Section("Artists Tagged \(tag)") {
                        ForEach(artists.prefix(25), id: \.id) { artist in
                            NavigationLink(value: MusicBrainzDestination.artistInformation(artistID: artist.id, name: artist.name)) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(artist.name)
                                    Text([artist.type, artist.disambiguation, artist.country].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                }
                            }
                        }
                    }
                }
                if !releaseGroups.isEmpty {
                    Section("Releases Tagged \(tag)") {
                        ForEach(releaseGroups.prefix(30)) { group in
                            NavigationLink(value: MusicBrainzDestination.releaseGroup(id: group.id, title: group.title)) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(group.title)
                                    Text([group.artistNames, group.classification, group.firstReleaseDate?.displayText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                }
                            }
                        }
                    }
                }
                if artists.isEmpty && releaseGroups.isEmpty {
                    ContentUnavailableView(
                        "No Cataloged Genre Results",
                        systemImage: "tag",
                        description: Text("The music catalog doesn't currently return artists or release groups for this tag.")
                    )
                    .listRowBackground(Color.clear)
                }
            }
        }
        .navigationTitle(tag.capitalized)
        .task { await load() }
    }

    private func load() async {
        guard let engine = MusicBrainzRuntime.shared.engine else {
            loading = false
            failed = true
            return
        }
        loading = true
        failed = false
        let query = "tag:\(MusicBrainzNormalization.luceneQuoted(tag))"
        do {
            async let artistResponse = engine.client.search(.artist, query: query, payload: MusicBrainzArtist.self, limit: 25, priority: .visibleContent)
            async let releaseResponse = engine.client.search(.releaseGroup, query: query, payload: MusicBrainzReleaseGroup.self, limit: 30, priority: .visibleContent)
            artists = try await artistResponse.results
            releaseGroups = try await releaseResponse.results
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }
}
