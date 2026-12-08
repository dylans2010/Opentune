import AppKit
import OpenAuthKit
import OpenShare
import OpenShareApple
import OpenShareCore
import OpenSocialKit
import OpenTuneCore
import SwiftUI
import UniformTypeIdentifiers

struct MacSettingsView: View {
    private enum SettingsTab: String, CaseIterable, Identifiable {
        case general = "General"
        case playback = "Playback"
        case smartShuffle = "Smart Shuffle"
        case appearance = "Appearance"
        case djVoice = "DJ Voice"
        case deviceSync = "Device Sync"
        case cloudSync = "Cloud Sync"
        case openShare = "Open Share"
        case social = "Social"

        var id: String { rawValue }
    }

    @EnvironmentObject private var library: MacLibrary
    @EnvironmentObject private var player: MacPlayer
    @EnvironmentObject private var settings: MacSettingsStore
    @EnvironmentObject private var syncManager: MacLocalSyncManager
    @EnvironmentObject private var socialCenter: MacSocialCenter
    @EnvironmentObject private var cloudServices: CloudAccountServices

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

            MacSmartShuffleSettingsTab()
                .tabItem {
                    Label("Smart Shuffle", systemImage: "shuffle")
                }
                .tag(SettingsTab.smartShuffle)

            MacAppearanceSettingsTab()
                .tabItem {
                    Label("Appearance", systemImage: "paintbrush")
                }
                .tag(SettingsTab.appearance)

            MacDJVoiceSettingsView()
                .tabItem {
                    Label("DJ Voice", systemImage: "waveform")
                }
                .tag(SettingsTab.djVoice)

            MacDeviceSyncSettingsTab()
                .tabItem {
                    Label("Device Sync", systemImage: "laptopcomputer.and.iphone")
                }
                .tag(SettingsTab.deviceSync)

            CloudAccountSettingsView(services: cloudServices)
                .tabItem {
                    Label("Cloud Sync", systemImage: "icloud")
                }
                .tag(SettingsTab.cloudSync)

            MacOpenShareSettingsTab()
                .tabItem {
                    Label("Open Share", systemImage: "arrow.left.arrow.right")
                }
                .tag(SettingsTab.openShare)

            MacSocialSettingsView()
                .tabItem {
                    Label("Social", systemImage: "person.2")
                }
                .tag(SettingsTab.social)
        }
        .frame(width: 700, height: 540)
        .tint(MacTheme.accent)
        .onAppear {
            if let destination = MacSettingsRouter.consumePendingDestination() {
                select(destination)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openTuneSettingsDestination)) { note in
            guard let raw = note.object as? String,
                  let destination = MacSettingsDestination(rawValue: raw) else { return }
            select(destination)
        }
    }

    private func select(_ destination: MacSettingsDestination) {
        switch destination {
        case .general: selectedTab = .general
        case .playback: selectedTab = .playback
        case .appearance: selectedTab = .appearance
        case .deviceSync: selectedTab = .deviceSync
        case .openShare: selectedTab = .openShare
        case .social: selectedTab = .social
        }
    }
}

// MARK: - General

private struct MacGeneralSettingsTab: View {
    @EnvironmentObject private var authManager: OpenAuthManager
    @EnvironmentObject private var library: MacLibrary
    @EnvironmentObject private var syncManager: MacLocalSyncManager

    @State private var showAccountBoard = false
    @State private var showFirebaseDebug = false

    var body: some View {
        Form {
            Section("OpenTunes Account") {
                if let user = authManager.currentUser {
                    LabeledContent("Name", value: user.displayName)
                    if let email = user.email, !email.isEmpty {
                        LabeledContent("Email", value: email)
                    }
                    HStack {
                        Text("Signed in with OpenTunes Account.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Sign Out", role: .destructive) {
                            Task {
                                await authManager.signOut()
                            }
                        }
                    }
                } else {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Optional OpenTunes Account")
                            Text("Sign in or create an account to use social features. Local listening works without an account.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Sign In or Create Account") {
                            showAccountBoard = true
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(MacTheme.accent)
                    }
                }
            }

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

            if FeatureFlags.isEnabled(FeatureFlags.firebaseDiagnostics) {
                Section("Debug") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Firebase Connections")
                            Text("Runs a live, read-only check of Auth, Realtime Database and Firestore.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Check Firebase Connections") {
                            showFirebaseDebug = true
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showAccountBoard) {
            OpenTuneAccountBoard()
        }
        .sheet(isPresented: $showFirebaseDebug) {
            MacFirebaseDebugView()
        }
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

            Section {
                Toggle("Lossless audio", isOn: Binding(
                    get: { settings.losslessAudio },
                    set: { player.setLosslessAudio($0) }
                ))
                LabeledContent("Status", value: player.losslessStatus)

                Toggle("Dolby Atmos", isOn: Binding(
                    get: { settings.dolbyAtmos },
                    set: { player.setDolbyAtmos($0) }
                ))
                LabeledContent("Status", value: player.dolbyAtmosStatus)

                Toggle("Spatial Audio", isOn: Binding(
                    get: { settings.spatialAudio },
                    set: { player.setSpatialAudio($0) }
                ))
                LabeledContent("Status", value: player.spatialAudioStatus)

                Picker("Audio Level", selection: Binding(
                    get: { settings.audioLevel },
                    set: { player.setAudioLevel($0) }
                )) {
                    ForEach(AudioLevel.allCases) { level in
                        Text(level.title).tag(level)
                    }
                }
                LabeledContent("Status", value: player.audioLevelStatus)
                Text(settings.audioLevel.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Sound Quality")
            } footer: {
                Text("Lossless removes the stream bitrate cap. Dolby Atmos and Spatial Audio use the system renderer when the current route and source support it. Audio Level applies real gain with peak limiting to the current track.")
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

    @State private var syncingDeviceID: String?
    @State private var errorMessage: String?
    @State private var pendingForget: PairedDevice?
    @State private var copiedDiagnostics = false

    private var nearbyUnpaired: [DiscoveredSyncPeer] {
        let paired = Set(syncManager.pairedDevices.map(\.id))
        return syncManager.discoveredPeers.filter { !paired.contains($0.deviceID) }
    }

    var body: some View {
        Form {
            thisMacSection
            statusSection

            if let incoming = syncManager.incomingPairRequest, !incoming.state.isTerminal {
                Section("Pairing Request") {
                    requestRow(incoming)
                }
            }
            if let outgoing = syncManager.outgoingPairRequest, !outgoing.state.isTerminal {
                Section("Waiting for Approval") {
                    requestRow(outgoing)
                }
            }

            pairedDevicesSection
            nearbyDevicesSection
            preferencesSection
            troubleshootingSection
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "Forget \(pendingForget?.name ?? "this device")?",
            isPresented: Binding(
                get: { pendingForget != nil },
                set: { if !$0 { pendingForget = nil } }
            ),
            presenting: pendingForget
        ) { device in
            Button("Forget Device", role: .destructive) {
                syncManager.unpair(deviceID: device.id)
                pendingForget = nil
            }
            Button("Cancel", role: .cancel) { pendingForget = nil }
        } message: { _ in
            Text("Its trust and sync key are removed from this Mac. The other device keeps its own record until you forget this Mac there too.")
        }
        .alert(
            "Sync Failed",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: This Mac

    private var thisMacSection: some View {
        Section("This Mac") {
            LabeledContent("Name", value: syncManager.deviceNameForDisplay)
            LabeledContent("Platform", value: "macOS")
            LabeledContent("Device ID") {
                HStack(spacing: 6) {
                    Text(syncManager.localDeviceID.isEmpty ? "Starting…" : String(syncManager.localDeviceID.prefix(8)).uppercased())
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                    if !syncManager.localDeviceID.isEmpty {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(syncManager.localDeviceID, forType: .string)
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                        .help("Copy the full device ID")
                    }
                }
            }
            LabeledContent("Sync Service") {
                HStack(spacing: 6) {
                    Circle()
                        .fill(syncManager.isRunning ? Color.green : Color.secondary)
                        .frame(width: 7, height: 7)
                    Text(syncManager.isRunning ? "Discoverable on the local network" : "Offline")
                }
            }
        }
    }

    // MARK: Status

    private var statusSection: some View {
        Section("Status") {
            if let status = syncManager.lastSyncStatus, !status.isEmpty {
                Label(status, systemImage: "arrow.triangle.2.circlepath")
                    .foregroundStyle(.secondary)
            } else {
                Text("No sync has run yet on this Mac.")
                    .foregroundStyle(.secondary)
            }

            if syncManager.isSyncing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Syncing library and settings…")
                }
            }

            let active = syncManager.pairedDevices.filter { syncManager.isRecentlyActive($0.id) }
            if !active.isEmpty {
                ForEach(active) { device in
                    syncDeviceButton(device)
                }
            }
        }
    }

    private func requestRow(_ session: PairingSession) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: session.platform == .iOS ? "iphone" : "laptopcomputer")
                Text(session.peerName)
                    .font(.headline)
                Spacer()
                Text(session.state.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !session.verificationCode.isEmpty {
                Text("Verification code \(session.verificationCode)")
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
            }
            if let error = session.error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            Text("Review this request in the OpenTune pairing window.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    // MARK: Paired

    private var pairedDevicesSection: some View {
        Section("Paired Devices (\(syncManager.pairedDevices.count))") {
            if syncManager.pairedDevices.isEmpty {
                Text("No paired devices. Choose a nearby device below to start pairing.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(syncManager.pairedDevices) { device in
                    HStack(spacing: 10) {
                        Image(systemName: device.platform == .iOS ? "iphone" : "laptopcomputer")
                            .foregroundStyle(MacTheme.accent)
                            .frame(width: 20)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(device.name)
                                Circle()
                                    .fill(syncManager.isRecentlyActive(device.id) ? Color.green : Color.secondary)
                                    .frame(width: 6, height: 6)
                                Text(syncManager.isRecentlyActive(device.id) ? "Connected" : "Not nearby")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let synced = device.lastSyncedAt {
                                Text("Last synced \(synced.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Paired \(device.pairedAt.formatted(date: .abbreviated, time: .omitted)) · Never synced")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer()

                        syncDeviceButton(device)

                        Button("Forget", role: .destructive) {
                            pendingForget = device
                        }
                    }
                }
            }
        }
    }

    private func syncDeviceButton(_ device: PairedDevice) -> some View {
        Button {
            syncingDeviceID = device.id
            Task {
                do {
                    try await syncManager.syncNow(with: device.id)
                } catch {
                    errorMessage = SocialErrorMessage.localized(error)
                }
                syncingDeviceID = nil
            }
        } label: {
            if syncingDeviceID == device.id || syncManager.isSyncing {
                ProgressView().controlSize(.small)
            } else {
                Text("Sync Now")
            }
        }
        .disabled(syncingDeviceID != nil || syncManager.isSyncing)
    }

    // MARK: Nearby

    private var nearbyDevicesSection: some View {
        Section("Nearby Devices") {
            if nearbyUnpaired.isEmpty {
                HStack(spacing: 8) {
                    if syncManager.isRunning {
                        ProgressView().controlSize(.small)
                    }
                    Text(syncManager.isRunning ? "Looking for OpenTune devices…" : "Start the sync service to discover devices.")
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(nearbyUnpaired) { peer in
                    HStack(spacing: 10) {
                        Image(systemName: peer.platform == .iOS ? "iphone" : "laptopcomputer")
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(peer.name)
                            Text(peer.platform == .iOS ? "iPhone or iPad" : "Mac")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Pair") {
                            _ = syncManager.requestPair(with: peer)
                        }
                    }
                }
            }
        }
    }

    // MARK: Preferences

    private var preferencesSection: some View {
        Section("Preferences") {
            Toggle("Sync Settings", isOn: $settings.syncSettingsEnabled)
            Text("Include playback speed, autoplay, animated backdrop and appearance preferences.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle("Share What's Playing on This Mac", isOn: $settings.sharePresence)
            Text("Paired devices can see the current track and playback position.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Troubleshooting

    private var troubleshootingSection: some View {
        Section("Troubleshooting") {
            HStack {
                Button("Restart Sync Service") {
                    syncManager.restart()
                }
                Spacer()
                if copiedDiagnostics {
                    Label("Copied", systemImage: "checkmark")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("Copy Diagnostics") {
                    let diagnostics = """
                    OpenTune Device Sync
                    Device: \(syncManager.deviceNameForDisplay) (\(syncManager.localDeviceID))
                    Service running: \(syncManager.isRunning)
                    Paired devices: \(syncManager.pairedDevices.count)
                    Discovered peers: \(syncManager.discoveredPeers.count)
                    Active presences: \(syncManager.remotePresences.count)
                    Last status: \(syncManager.lastSyncStatus ?? "none")
                    """
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(diagnostics, forType: .string)
                    copiedDiagnostics = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copiedDiagnostics = false
                    }
                }
            }
            Text("Both devices must be on the same local network with OpenTune open and Local Network access allowed.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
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

// MARK: - Firebase Debug

/// macOS equivalent of the iOS Firebase debug report. Runs the same real, timeout-bounded
/// probes from `FirebaseConnectionCheck` so both apps can prove backend reachability.
private struct MacFirebaseDebugView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var results: [FirebaseCheckResult] = []
    @State private var isRunning = false
    @State private var hasRun = false
    @State private var isExporting = false
    @State private var exportDocument: FirebaseDebugReportDocument?
    @State private var exportError: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Firebase Debug")
                    .font(.headline)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding()

            Divider()

            List {
                Section {
                    if isRunning && results.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Contacting Firebase…")
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(results) { result in
                        resultRow(result)
                    }
                } header: {
                    Text("Firebase Connections")
                } footer: {
                    Text("Read-only probe of the services this app uses. Nothing is written to your account, and no keys or tokens are shown.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            HStack {
                Spacer()
                Button("Export…") {
                    Task { await prepareExport() }
                }
                .disabled(results.isEmpty || isRunning)
                Button(isRunning ? "Checking…" : "Run Check Again") {
                    Task { await runCheck() }
                }
                .disabled(isRunning)
            }
            .padding()
        }
        .frame(width: 520, height: 500)
        .fileExporter(
            isPresented: $isExporting,
            document: exportDocument,
            contentType: .json,
            defaultFilename: exportDocument == nil ? "OpenTune-Firebase-Debug" : nil
        ) { result in
            if case .failure(let error) = result {
                exportError = SocialErrorMessage.localized(error)
            }
            exportDocument = nil
        }
        .alert("Couldn't Export", isPresented: exportErrorBinding) {
            Button("OK", role: .cancel) { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
        .task {
            guard !hasRun else { return }
            await runCheck()
        }
    }

    private func resultRow(_ result: FirebaseCheckResult) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol(for: result.status))
                .foregroundStyle(color(for: result.status))
            VStack(alignment: .leading, spacing: 2) {
                Text(result.title)
                    .font(.subheadline.weight(.semibold))
                Text(result.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func runCheck() async {
        guard !isRunning else { return }
        isRunning = true
        defer {
            isRunning = false
            hasRun = true
        }
        results = await FirebaseConnectionCheck.run()
    }

    private func prepareExport() async {
        guard !results.isEmpty else { return }
        let snapshot = await SocialDiagnostics.shared.snapshot()
        let export = FirebaseDebugExport(results: results, diagnostics: snapshot)
        do {
            let data = try export.jsonData()
            exportDocument = FirebaseDebugReportDocument(data: data)
            isExporting = true
        } catch {
            exportError = SocialErrorMessage.localized(error)
        }
    }

    private var exportErrorBinding: Binding<Bool> {
        Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })
    }

    private func symbol(for status: FirebaseCheckStatus) -> String {
        switch status {
        case .passed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .skipped: return "minus.circle"
        }
    }

    private func color(for status: FirebaseCheckStatus) -> Color {
        switch status {
        case .passed: return .green
        case .failed: return .red
        case .skipped: return .secondary
        }
    }
}
