import OpenTuneCore
import SwiftUI

/// Simple search sheet for adding any catalogue song to the queue. Songs do
/// not need to be in the library, and selecting one starts caching its audio
/// so it can play even if the connection drops.
struct AddToQueueSheet: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @ObservedObject private var cache = QueueAudioCache.shared
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var suggestions: [Song] = []
    @State private var results: [Song] = []
    @State private var loadingSuggestions = false
    @State private var searching = false
    @State private var searchError: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var addedIds: Set<String> = []

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            List {
                if trimmedQuery.isEmpty {
                    suggestionsList
                } else if searching && results.isEmpty {
                    Section {
                        HStack(spacing: AppSpacing.sm) {
                            ProgressView().controlSize(.small)
                            Text("Searching…")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let searchError {
                    Section {
                        VStack(alignment: .leading, spacing: AppSpacing.sm) {
                            Text(searchError)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Button("Try Again") { scheduleSearch(immediate: true) }
                                .buttonStyle(.bordered)
                        }
                    }
                } else if results.isEmpty {
                    Section {
                        Text("No songs found for “\(trimmedQuery)”.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section("Search Results") {
                        ForEach(results.indexed) { entry in
                            songRow(entry.song)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(
                text: $query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Search songs to add"
            )
            .navigationTitle("Add to Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await loadSuggestions() }
            .onChange(of: query) { _, _ in scheduleSearch() }
            .onDisappear { searchTask?.cancel() }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private var suggestionsList: some View {
        if loadingSuggestions && suggestions.isEmpty {
            Section("Suggested for You") {
                HStack(spacing: AppSpacing.sm) {
                    ProgressView().controlSize(.small)
                    Text("Finding songs you might like…")
                        .foregroundStyle(.secondary)
                }
            }
        } else if suggestions.isEmpty {
            Section("Suggested for You") {
                Text("Search for any song by title or artist to add it to your queue.")
                    .foregroundStyle(.secondary)
            }
        } else {
            Section {
                ForEach(suggestions.indexed) { entry in
                    songRow(entry.song)
                }
            } header: {
                Text("Suggested for You")
            } footer: {
                Text("Picks from your listening and what fits the current song. Tap a song to add it.")
            }
        }
    }

    @ViewBuilder
    private func cacheStatus(for song: Song) -> some View {
        switch cache.state(for: song) {
        case .caching:
            Label("Saving audio for offline play…", systemImage: "arrow.down.circle")
                .font(.caption2)
                .foregroundStyle(AppTheme.subtle)
        case .cached where !song.isLocalTrack:
            Label("Saved for offline play", systemImage: "checkmark.circle")
                .font(.caption2)
                .foregroundStyle(AppTheme.subtle)
        case .failed:
            Label("Could not save audio — plays while online", systemImage: "wifi.exclamationmark")
                .font(.caption2)
                .foregroundStyle(AppTheme.subtle)
        case .idle, .cached:
            EmptyView()
        }
    }

    private func songRow(_ song: Song) -> some View {
        let added = addedIds.contains(song.videoId)
        return Button {
            Haptics.selection()
            add(song)
        } label: {
            HStack(spacing: AppSpacing.sm) {
                Artwork(url: song.thumbnailUrl, size: Art.row, corner: 8)
                    .frame(width: 44, height: 44)
                    .clipShape(.rect(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(1)
                    Text(song.artistLine)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                    cacheStatus(for: song)
                }
                Spacer(minLength: AppSpacing.xs)
                if added {
                    Label("Added", systemImage: "checkmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .font(.title3)
                        .foregroundStyle(AppTheme.textAccent)
                        .accessibilityLabel("Added to queue")
                } else {
                    Image(systemName: "plus.circle")
                        .font(.title3)
                        .foregroundStyle(AppTheme.textAccent)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add \(song.title) by \(song.artist) to queue")
    }

    private func add(_ song: Song) {
        player.addToQueue(song)
        addedIds.insert(song.videoId)
        QueueAudioCache.shared.cache(song)
    }

    private func loadSuggestions() async {
        guard suggestions.isEmpty, !loadingSuggestions else { return }
        loadingSuggestions = true
        var picks: [Song] = []
        var seen = Set(player.queue.map(\.videoId))
        seen.formUnion(player.upNext.map(\.videoId))
        if let current = player.current { seen.insert(current.videoId) }
        func appendUnique(_ songs: [Song]) {
            for song in songs {
                guard picks.count < 12, !song.isLocalTrack, seen.insert(song.videoId).inserted else { continue }
                picks.append(song)
            }
        }
        appendUnique(library.recommendedSongs)
        appendUnique(library.personalizedFreshCandidates)
        if picks.count < 8 { appendUnique(library.liked) }
        if picks.count < 8 { appendUnique(library.intelligentMixes.flatMap(\.songs)) }
        if picks.count < 6, let current = player.current,
           let radio = try? await MusicRepository.radio(after: current) {
            appendUnique(radio)
        }
        if picks.isEmpty {
            appendUnique(library.liked)
            appendUnique(library.allLibrarySongs)
        }
        suggestions = picks
        loadingSuggestions = false
    }

    private func scheduleSearch(immediate: Bool = false) {
        searchTask?.cancel()
        let text = trimmedQuery
        guard !text.isEmpty else {
            results = []
            searchError = nil
            searching = false
            return
        }
        searchError = nil
        searchTask = Task { @MainActor in
            if !immediate {
                try? await Task.sleep(for: .milliseconds(350))
            }
            guard !Task.isCancelled else { return }
            searching = true
            do {
                let songs = try await MusicCatalogSearch.shared.songs(text)
                guard !Task.isCancelled, trimmedQuery == text else { return }
                results = songs
                searching = false
            } catch {
                guard !Task.isCancelled, trimmedQuery == text else { return }
                results = []
                searchError = "Couldn't search right now. Check your connection and try again."
                searching = false
            }
        }
    }
}
