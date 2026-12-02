import OpenTuneCore
import SwiftUI

// MARK: - Browse

struct RadioBrowseView: View {
    @PlayerHandle private var player
    @Environment(\.openRoute) private var openRoute
    @ObservedObject private var radio = RadioPlaybackManager.shared

    @State private var snapshot: RadioDiscoverySnapshot?
    @State private var loading = false
    @State private var loadError: String?
    @State private var query = ""
    @State private var searching = false
    @State private var searchResults: [RadioStation] = []
    @State private var searchError: String?
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        List {
            if searching {
                searchSection
            } else {
                browseSections
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Radio")
        .searchable(
            text: $query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Stations, genres, countries"
        )
        .onSubmit(of: .search) { runSearch() }
        .onChange(of: query) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                searchTask?.cancel()
                searching = false
                searchResults = []
                searchError = nil
            }
        }
        .task { await load() }
        .refreshable { await load(force: true) }
    }

    // MARK: Sections

    @ViewBuilder
    private var browseSections: some View {
        if !radio.favorites.isEmpty {
            Section("Favorites") {
                ForEach(radio.favorites) { stationRow($0) }
            }
        }
        if !radio.recentlyPlayed.isEmpty {
            Section("Recently Played") {
                ForEach(radio.recentlyPlayed) { entry in
                    stationRow(entry.station)
                }
            }
        }
        if let loadError {
            Section {
                ContentUnavailableView {
                    Label("Radio unavailable", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(loadError)
                } actions: {
                    Button("Try again") {
                        Task { await load(force: true) }
                    }
                }
            }
            .listRowBackground(Color.clear)
        } else if let snapshot {
            if !snapshot.popular.isEmpty {
                Section("Popular") {
                    ForEach(snapshot.popular) { stationRow($0) }
                }
            }
            ForEach(snapshot.genres) { genre in
                Section(genre.title) {
                    ForEach(genre.stations) { stationRow($0) }
                }
            }
        } else if loading {
            Section {
                HStack {
                    Spacer()
                    ProgressView("Loading stations…")
                    Spacer()
                }
            }
        }
    }

    @ViewBuilder
    private var searchSection: some View {
        if let searchError {
            Section {
                ContentUnavailableView {
                    Label("Could not search stations", systemImage: "magnifyingglass")
                } description: {
                    Text(searchError)
                } actions: {
                    Button("Try again") { runSearch() }
                }
            }
            .listRowBackground(Color.clear)
        } else if searchResults.isEmpty {
            Section {
                ContentUnavailableView.search(text: query)
            }
            .listRowBackground(Color.clear)
        } else {
            Section("Stations") {
                ForEach(searchResults) { stationRow($0) }
            }
        }
    }

    private func stationRow(_ station: RadioStation) -> some View {
        HStack(spacing: AppSpacing.sm) {
            Button {
                open(station)
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    Artwork(url: station.faviconURL?.absoluteString)
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(station.name)
                                .font(.body.weight(.medium))
                                .foregroundStyle(AppTheme.primaryText)
                                .lineLimit(1)
                            if radio.station?.id == station.id, radio.isPlaying {
                                NowPlayingBars(playing: true)
                            }
                        }
                        Text(detail(for: station))
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(station.name + ", " + detail(for: station)))

            Button {
                Haptics.selection()
                Task { await radio.toggleFavorite(station) }
            } label: {
                Image(systemName: radio.isFavorite(station) ? "heart.fill" : "heart")
                    .font(.body)
                    .foregroundStyle(radio.isFavorite(station) ? AppTheme.textAccent : AppTheme.subtle)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(radio.isFavorite(station) ? "Remove from favorites" : "Add to favorites")
        }
    }

    private func detail(for station: RadioStation) -> String {
        var parts: [String] = []
        if !station.country.isEmpty { parts.append(station.country) }
        if let tag = station.tags.first, !tag.isEmpty { parts.append(tag) }
        if station.bitrate > 0 { parts.append(String(station.bitrate) + " kbps") }
        return parts.isEmpty ? "Live radio" : parts.joined(separator: " · ")
    }

    // MARK: Actions

    private func open(_ station: RadioStation) {
        Haptics.selection()
        if player.isPlaying { player.pause() }
        radio.play(station)
        openRoute?(.radioStation(station))
    }

    private func load(force: Bool = false) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        if snapshot == nil, let cached = await RadioService.shared.cachedSections() {
            snapshot = cached
        }
        do {
            snapshot = try await RadioService.shared.sections(forceRefresh: force)
            loadError = nil
        } catch {
            if snapshot == nil {
                loadError = (error as? LocalizedError)?.errorDescription
                    ?? "Could not reach the radio directory. Check your connection and try again."
            }
        }
        await radio.refreshUserData()
    }

    private func runSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searching = false
            searchResults = []
            searchError = nil
            return
        }
        searchTask?.cancel()
        searching = true
        searchError = nil
        searchTask = Task {
            do {
                let found = try await RadioService.shared.search(text: trimmed)
                guard !Task.isCancelled else { return }
                searchResults = found
            } catch {
                guard !Task.isCancelled else { return }
                searchResults = []
                searchError = (error as? LocalizedError)?.errorDescription
                    ?? "Could not reach the radio directory."
            }
        }
    }
}

// MARK: - Now Playing

struct RadioNowPlayingView: View {
    @PlayerHandle private var player
    @ObservedObject private var radio = RadioPlaybackManager.shared

    let station: RadioStation
    @State private var similar: [RadioStation] = []
    @State private var loadingSimilar = false

    /// Follows the live station so switching through "More like this" keeps
    /// one screen instead of stacking identical players.
    private var current: RadioStation { radio.station ?? station }

    private var isCurrent: Bool { radio.station?.id == current.id }

    var body: some View {
        List {
            Section {
                VStack(spacing: AppSpacing.md) {
                    Artwork(url: current.faviconURL?.absoluteString, size: Art.header, corner: AppRadius.lg)
                        .frame(width: 220, height: 220)
                        .shadow(color: .black.opacity(0.2), radius: 18, y: 10)

                    VStack(spacing: 4) {
                        Text(current.name)
                            .font(.title2.weight(.bold))
                            .foregroundStyle(AppTheme.primaryText)
                            .multilineTextAlignment(.center)
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.subtle)
                            .multilineTextAlignment(.center)
                    }

                    HStack(spacing: AppSpacing.lg) {
                        Button {
                            Haptics.selection()
                            Task { await radio.toggleFavorite(current) }
                        } label: {
                            Image(systemName: radio.isFavorite(current) ? "heart.fill" : "heart")
                                .font(.title3)
                                .foregroundStyle(radio.isFavorite(current) ? AppTheme.textAccent : AppTheme.subtle)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(radio.isFavorite(current) ? "Remove from favorites" : "Add to favorites")

                        Button {
                            Haptics.selection()
                            if isCurrent {
                                radio.toggle()
                            } else {
                                if player.isPlaying { player.pause() }
                                radio.play(current)
                            }
                        } label: {
                            ZStack {
                                if isCurrent && radio.isBuffering {
                                    ProgressView()
                                        .controlSize(.large)
                                } else {
                                    Image(systemName: isCurrent && radio.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                        .font(.system(size: 58))
                                        .foregroundStyle(AppTheme.textAccent)
                                }
                            }
                            .frame(width: 72, height: 72)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isCurrent && radio.isPlaying ? "Pause radio" : "Play radio")

                        if let homepage = current.homepage {
                            Link(destination: homepage) {
                                Image(systemName: "safari")
                                    .font(.title3)
                                    .foregroundStyle(AppTheme.subtle)
                                    .frame(width: 44, height: 44)
                            }
                            .accessibilityLabel("Open station website")
                        } else {
                            Color.clear.frame(width: 44, height: 44)
                        }
                    }

                    if isCurrent, let error = radio.errorMessage {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                        Button("Try again") { radio.play(current) }
                            .font(.footnote.weight(.semibold))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, AppSpacing.sm)
                .listRowBackground(Color.clear)
            }

            Section {
                Label("Live radio — there is no seek bar or track list", systemImage: "dot.radiowaves.left.and.right")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            }

            if !similar.isEmpty {
                Section("More like this") {
                    ForEach(similar) { other in
                        Button {
                            Haptics.selection()
                            if player.isPlaying { player.pause() }
                            radio.play(other)
                        } label: {
                            HStack(spacing: AppSpacing.sm) {
                                Artwork(url: other.faviconURL?.absoluteString)
                                    .frame(width: 40, height: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(other.name)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(AppTheme.primaryText)
                                        .lineLimit(1)
                                    Text(other.country.isEmpty ? "Live radio" : other.country)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(current.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: station.id) { await loadSimilar() }
    }

    private var subtitle: String {
        var parts: [String] = []
        if !current.country.isEmpty { parts.append(current.country) }
        if !current.language.isEmpty { parts.append(current.language) }
        if !current.codec.isEmpty { parts.append(current.codec.uppercased()) }
        if current.bitrate > 0 { parts.append(String(current.bitrate) + " kbps") }
        if !current.tags.isEmpty { parts.append(current.tags.prefix(3).joined(separator: ", ")) }
        return parts.isEmpty ? "Live radio" : parts.joined(separator: " · ")
    }

    private func loadSimilar() async {
        guard !loadingSimilar, let tag = station.tags.first(where: { !$0.isEmpty }) else { return }
        loadingSimilar = true
        defer { loadingSimilar = false }
        let found = (try? await RadioService.shared.stations(tag: tag, limit: 14)) ?? []
        similar = found.filter { $0.id != station.id }
    }
}
