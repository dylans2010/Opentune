import OpenShare
import OpenShareApple
import OpenShareCore
import OpenTuneCore
import SwiftUI

struct MacSettingsView: View {
    private enum SettingsTab: String, CaseIterable, Identifiable {
        case general = "General"
        case playback = "Playback"
        case appearance = "Appearance"
        case deviceSync = "Device Sync"
        case openShare = "Open Share"

        var id: String { rawValue }
    }

    @EnvironmentObject private var library: MacLibrary
    @EnvironmentObject private var player: MacPlayer
    @EnvironmentObject private var settings: MacSettingsStore
    @EnvironmentObject private var syncManager: MacLocalSyncManager

    @State private var selectedTab: SettingsTab = .general

    var body: some View {
        TabView(selection: $selectedTab) {
            MacGeneralSettingsTab()
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }
                .tag(SettingsTab.general)

            MacPlaybackSettingsTab()
                .tabItem {
                    Label("Playback", systemImage: "play.circle")
                }
                .tag(SettingsTab.playback)

            MacAppearanceSettingsTab()
                .tabItem {
                    Label("Appearance", systemImage: "paintbrush")
                }
                .tag(SettingsTab.appearance)

            MacDeviceSyncSettingsTab()
                .tabItem {
                    Label("Device Sync", systemImage: "laptopcomputer.and.iphone")
                }
                .tag(SettingsTab.deviceSync)

            MacOpenShareSettingsTab()
                .tabItem {
                    Label("Open Share", systemImage: "arrow.left.arrow.right")
                }
                .tag(SettingsTab.openShare)
        }
        .frame(width: 620, height: 440)
        .tint(MacTheme.accent)
    }
}

// MARK: - General

private struct MacGeneralSettingsTab: View {
    @EnvironmentObject private var library: MacLibrary
    @EnvironmentObject private var syncManager: MacLocalSyncManager

    var body: some View {
        Form {
            Section("Library") {
                LabeledContent("Songs", value: "\(library.allLibrarySongs.count)")
                LabeledContent("Playlists", value: "\(library.playlists.count)")
                LabeledContent("Liked Songs", value: "\(library.liked.count)")
                LabeledContent("Downloads", value: "\(library.downloads.count)")
            }

            Section("Local Network") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Local Sync Service")
                        Text(syncManager.isRunning ? "Discoverable on your local network." : "Currently offline.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(syncManager.isRunning ? "Stop" : "Start") {
                        if syncManager.isRunning {
                            syncManager.stop()
                        } else {
                            syncManager.start()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Playback

private struct MacPlaybackSettingsTab: View {
    @EnvironmentObject private var player: MacPlayer
    @EnvironmentObject private var settings: MacSettingsStore

    private let speeds: [Double] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]

    var body: some View {
        Form {
            Section("Playback") {
                Picker("Default Speed", selection: $settings.playbackSpeed) {
                    ForEach(speeds, id: \.self) { speed in
                        Text(formatSpeed(speed)).tag(speed)
                    }
                }
                .onChange(of: settings.playbackSpeed) { _, newValue in
                    player.setPlaybackRate(Float(newValue))
                }

                Toggle("Autoplay Similar Songs", isOn: $settings.autoplay)
            }

            Section("Now Playing") {
                Toggle("Animated Artwork Backdrop", isOn: $settings.animatedBackground)
            }
        }
        .formStyle(.grouped)
    }

    private func formatSpeed(_ speed: Double) -> String {
        if speed == floor(speed) {
            return String(format: "%.1fx", speed)
        }
        return String(format: "%.2gx", speed)
    }
}

// MARK: - Appearance

private struct MacAppearanceSettingsTab: View {
    @EnvironmentObject private var settings: MacSettingsStore

    private let columns = [GridItem(.adaptive(minimum: 84), spacing: MacSpacing.sm)]

    var body: some View {
        Form {
            Section("Theme") {
                Picker("Appearance", selection: $settings.colorScheme) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
            }

            Section("Accent Color") {
                LazyVGrid(columns: columns, spacing: MacSpacing.sm) {
                    ForEach(MacTheme.AccentPreset.allCases) { preset in
                        let isSelected = MacAccentStore.shared.preset == preset
                        Button {
                            MacAccentStore.shared.select(preset)
                            settings.accent = preset.rawValue
                        } label: {
                            VStack(spacing: 6) {
                                Circle()
                                    .fill(preset.color)
                                    .frame(width: 26, height: 26)
                                    .overlay {
                                        if isSelected {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                Text(preset.displayName)
                                    .font(.caption)
                                    .foregroundStyle(isSelected ? MacTheme.primaryText : MacTheme.subtle)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: MacRadius.sm, style: .continuous)
                                    .fill(isSelected ? preset.color.opacity(0.14) : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Device Sync

private struct MacDeviceSyncSettingsTab: View {
    @EnvironmentObject private var settings: MacSettingsStore
    @EnvironmentObject private var syncManager: MacLocalSyncManager

    var body: some View {
        Form {
            Section("Preferences") {
                Toggle("Sync Settings", isOn: $settings.syncSettingsEnabled)
                Toggle("Share What's Playing on This Mac", isOn: $settings.sharePresence)
            }

            Section("Paired Devices (\(syncManager.pairedDevices.count))") {
                if syncManager.pairedDevices.isEmpty {
                    Text("No paired devices. Open Device Sync in the sidebar to pair with an iPhone, iPad, or Mac.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(syncManager.pairedDevices) { device in
                        HStack {
                            Image(systemName: device.platform == .iOS ? "iphone" : "laptopcomputer")
                                .foregroundStyle(MacTheme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(device.name)
                                if let synced = device.lastSyncedAt {
                                    Text("Last synced \(synced.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button("Unpair", role: .destructive) {
                                syncManager.unpair(deviceID: device.id)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Open Share

private struct MacOpenShareSettingsTab: View {
    private enum ActiveSheet: String, Identifiable {
        case transfer
        case export
        case sync
        case merge

        var id: String { rawValue }
    }

    @EnvironmentObject private var library: MacLibrary
    @State private var activeSheet: ActiveSheet?

    private var configuration: OpenShareConfiguration {
        OpenShareConfiguration(
            destination: MacOpenShareDestinationAdapter(library: library),
            providers: [SpotifyEmbedProvider(), AppleMusicPageProvider()],
            accent: MacTheme.accent
        )
    }

    var body: some View {
        Form {
            Section("Playlist Transfer") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Import Playlist from URL or File")
                        Text("Transfer playlists from Spotify, Apple Music, M3U, PLS, XSPF, or CSV.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Transfer…") {
                        activeSheet = .transfer
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(MacTheme.accent)
                }
            }

            Section("Library Tools") {
                HStack {
                    Text("Export Playlists")
                    Spacer()
                    Button("Export…") {
                        activeSheet = .export
                    }
                }

                HStack {
                    Text("Sync Linked Playlists")
                    Spacer()
                    Button("Sync…") {
                        activeSheet = .sync
                    }
                }

                HStack {
                    Text("Merge Playlists")
                    Spacer()
                    Button("Merge…") {
                        activeSheet = .merge
                    }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $activeSheet) { sheet in
            NavigationStack {
                Group {
                    switch sheet {
                    case .transfer:
                        OpenShareTransferView(configuration: configuration)
                    case .export:
                        OpenShareExportView(configuration: configuration)
                    case .sync:
                        OpenShareSyncView(configuration: configuration)
                    case .merge:
                        OpenShareMergeView(configuration: configuration)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") {
                            activeSheet = nil
                        }
                    }
                }
            }
            .frame(minWidth: 560, minHeight: 480)
        }
    }
}

// MARK: - macOS OpenShare Destination Adapter

private final class MacOpenShareDestinationAdapter: OpenShareDestination, @unchecked Sendable {
    let identity = OpenShareDestinationIdentity(id: "com.opentune.mac", displayName: "OpenTune")
    let capabilities: OpenShareDestinationCapabilities = .all

    private let library: MacLibrary
    private let search: MusicCatalogSearch

    init(library: MacLibrary, search: MusicCatalogSearch = .shared) {
        self.library = library
        self.search = search
    }

    func searchCatalog(_ query: OpenShareCatalogQuery) async throws -> [OpenShareCatalogTrack] {
        switch query.kind {
        case .isrc:
            return []
        case .text, .titleArtistAlbum:
            let (results, _) = try await search.page(query.text, params: MusicCatalogSearch.songsParams, retry: .none)
            let songs = MusicCatalogSearch.songs(from: results)
            return Array(songs.prefix(query.limit)).map { song in
                let duration = song.durationMs
                return OpenShareCatalogTrack(
                    id: song.videoId,
                    title: song.title,
                    artists: OpenShareTrackNormalizer.splitArtists(song.artist),
                    album: song.albumName,
                    durationMs: duration > 0 ? duration : nil,
                    artworkURL: song.thumbnailUrl.flatMap(URL.init(string:))
                )
            }
        }
    }

    func playlists() async throws -> [OpenShareDestinationPlaylist] {
        await MainActor.run {
            library.playlists.map { playlist in
                OpenShareDestinationPlaylist(
                    id: playlist.id,
                    name: playlist.name
                )
            }
        }
    }

    func createPlaylist(_ request: OpenSharePlaylistCreationRequest) async throws -> OpenShareDestinationPlaylist {
        await MainActor.run {
            let id = library.createPlaylist(request.name, description: request.description, songs: [])
            return OpenShareDestinationPlaylist(
                id: id,
                name: request.name
            )
        }
    }

    func insert(_ tracks: [OpenShareCatalogTrack], at index: Int, intoPlaylist playlistID: String) async throws {
        let songs = tracks.map { track in
            Song(
                videoId: track.id,
                title: track.title,
                artist: track.artists.joined(separator: ", "),
                thumbnailUrl: track.artworkURL?.absoluteString,
                albumName: track.album
            )
        }
        await MainActor.run {
            library.add(songs, to: playlistID)
        }
    }

    func trackIDs(inPlaylist playlistID: String) async throws -> [String] {
        await MainActor.run {
            library.playlists.first(where: { $0.id == playlistID })?.songs.map(\.videoId) ?? []
        }
    }

    func deletePlaylist(id: String) async throws {
        await MainActor.run {
            library.deletePlaylist(id)
        }
    }
}
