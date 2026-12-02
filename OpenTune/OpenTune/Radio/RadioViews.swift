import OpenTuneCore
import SwiftUI
import UIKit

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
        player.prepareForRadio()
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


    /// Follows the live station so switching through "More like this" keeps
    /// one screen instead of stacking identical players.
    private var current: RadioStation { radio.station ?? station }

    private var isCurrent: Bool { radio.station?.id == current.id }

    var body: some View {
        ScrollView {
            VStack(spacing: AppSpacing.lg) {
                artwork

                VStack(spacing: AppSpacing.xs) {
                    Text(current.name)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(AppTheme.primaryText)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                        .multilineTextAlignment(.center)
                    statusLine
                }

                controls

                if isCurrent, let error = radio.errorMessage {
                    VStack(spacing: AppSpacing.xs) {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                        Button("Try again") { start(current) }
                            .font(.footnote.weight(.semibold))
                    }
                    .padding(AppSpacing.sm)
                    .frame(maxWidth: .infinity)
                    .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
                }

                metadata

                if !similar.isEmpty {
                    VStack(alignment: .leading, spacing: AppSpacing.sm) {
                        Text("More like this")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(AppTheme.primaryText)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: AppSpacing.md) {
                                ForEach(similar) { other in
                                    Button {
                                        start(other)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            Artwork(url: other.faviconURL?.absoluteString, size: Art.row, corner: AppRadius.md)
                                                .frame(width: 132, height: 132)
                                            Text(other.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(AppTheme.primaryText)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                            Text(other.country.isEmpty ? "Live radio" : other.country)
                                                .font(.caption)
                                                .foregroundStyle(AppTheme.subtle)
                                                .lineLimit(1)
                                        }
                                        .frame(width: 132, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(Text(other.name + ", " + (other.country.isEmpty ? "Live radio" : other.country)))
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Label("Live stream \u{2014} there is no seek bar or track list", systemImage: "dot.radiowaves.left.and.right")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, AppSpacing.xs)
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, AppSpacing.lg)
            .padding(.vertical, AppSpacing.lg)
            .frame(maxWidth: .infinity)
        }
        .artworkBackdrop(current.faviconURL?.absoluteString)
        .navigationTitle(current.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: current.id) { await loadSimilar() }
    }

    private var artwork: some View {
        Artwork(url: current.faviconURL?.absoluteString, size: Art.player, corner: AppRadius.lg)
            .frame(width: 286, height: 286)
            .overlay(alignment: .topLeading) {
                if isCurrent && radio.isPlaying {
                    liveBadge.padding(12)
                }
            }
            .shadow(color: .black.opacity(0.24), radius: 24, y: 14)
            .accessibilityLabel(Text("Station artwork for \(current.name)"))
    }

    private var liveBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(Color.red)
                .frame(width: 6, height: 6)
            Text("LIVE")
                .font(.caption2.weight(.bold))
                .tracking(0.6)
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.black.opacity(0.58), in: Capsule())
    }

    private var statusLine: some View {
        HStack(spacing: 6) {
            if isCurrent && radio.isBuffering {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)
            }
            Text(statusText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(statusColor)
        }
        .padding(.top, 2)
        .accessibilityLabel(Text(statusText))
    }

    private var controls: some View {
        HStack(spacing: 34) {
            Button {
                Haptics.selection()
                Task { await radio.toggleFavorite(current) }
            } label: {
                Image(systemName: radio.isFavorite(current) ? "heart.fill" : "heart")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(radio.isFavorite(current) ? AppTheme.textAccent : AppTheme.primaryText.opacity(0.8))
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(radio.isFavorite(current) ? "Remove from favorites" : "Add to favorites")

            Button {
                Haptics.impact(.medium)
                if isCurrent {
                    radio.toggle()
                } else {
                    start(current)
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(AppTheme.accent)
                        .frame(width: 74, height: 74)
                        .shadow(color: AppTheme.accent.opacity(0.28), radius: 12, y: 6)
                    if isCurrent && radio.isBuffering {
                        ProgressView()
                            .tint(.white)
                            .controlSize(.large)
                    } else {
                        Image(systemName: isCurrent && radio.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(.white)
                            .offset(x: isCurrent && radio.isPlaying ? 0 : 2)
                    }
                }
                .frame(width: 80, height: 80)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isCurrent && radio.isPlaying ? "Pause radio" : "Play radio")
            .accessibilityValue(Text(statusText))

            AirPlayButton(activeTint: UIColor(AppTheme.accent))
                .frame(width: 48, height: 48)
                .accessibilityLabel("AirPlay")
                .accessibilityHint("Choose speakers, headphones, or AirPlay devices")
        }
    }

    private var metadata: some View {
        VStack(spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.xs) {
                if !current.codec.isEmpty {
                    chip(current.codec.uppercased())
                }
                if current.bitrate > 0 {
                    chip("\(current.bitrate) kbps")
                }
                if !current.country.isEmpty {
                    chip(current.country)
                }
            }
            if !current.tags.isEmpty {
                Text(current.tags.prefix(4).joined(separator: "  ·  "))
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .multilineTextAlignment(.center)
            }
            if let homepage = current.homepage {
                Link(destination: homepage) {
                    Label("Station website", systemImage: "safari")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(AppTheme.textAccent)
            }
        }
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(AppTheme.primaryText.opacity(0.82))
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.07), in: Capsule())
    }

    private var statusColor: Color {
        guard isCurrent else { return AppTheme.subtle }
        if radio.errorMessage != nil { return .red }
        if radio.isPlaying { return .green }
        return AppTheme.subtle
    }

    private var statusText: String {
        guard isCurrent else { return "Ready to play" }
        if radio.errorMessage != nil { return "Unavailable" }
        if radio.isBuffering { return "Connecting\u{2026}" }
        if radio.isPlaying { return "Live now" }
        return "Paused"
    }

    private func start(_ station: RadioStation) {
        Haptics.selection()
        player.prepareForRadio()
        radio.play(station)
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
        let stationID = current.id
        guard let tag = current.tags.first(where: { !$0.isEmpty }) else {
            similar = []
            return
        }
        let found = (try? await RadioService.shared.stations(tag: tag, limit: 14)) ?? []
        guard !Task.isCancelled, current.id == stationID else { return }
        var seen = Set<String>()
        similar = found.filter { $0.id != stationID && seen.insert($0.id).inserted }
    }
}
